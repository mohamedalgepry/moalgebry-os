//! The decisions of the settings app, and nothing that can change the machine.
//!
//! A module does four things: it reads the current state, it turns a request into
//! a plan, it says how dangerous that plan is *before* anything runs, and it can
//! undo what it did. Running the plan belongs to the daemon, which holds the
//! privileges and writes the log. Nothing here starts a process on its own: every
//! command goes through a [`Runner`], which the daemon implements with root and the
//! tests implement with a recorder.
//!
//! The split is what makes "no dangerous change without a warning" a property of
//! the code rather than of a page: the warning is a field of the [`Plan`], so a
//! caller that wants to apply a plan has to hold one, and a plan that carries a
//! warning says so.

pub mod log;
pub mod modules;

use serde::{Deserialize, Serialize};

/// What went wrong, in words a person can act on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error(pub String);

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Error(e.to_string())
    }
}

impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self {
        Error(e.to_string())
    }
}

pub type Result<T> = std::result::Result<T, Error>;

/// How much a plan can cost the person who asked for it.
///
/// It is ordered, so a caller can ask "is this at least Medium" without matching
/// every value, and it is written to the log as a word, not a number.
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "lowercase")]
pub enum Risk {
    /// Changes nothing outside the person's own session, or only reads.
    Low,
    /// Changes the machine but is undone by the opposite action.
    Medium,
    /// Can leave the machine without a working service, or lose data.
    High,
}

/// One command, named and listed separately, never a shell string.
///
/// There is no shell here on purpose: a unit name that carries a semicolon is a
/// unit name, not a second command.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Step {
    pub program: String,
    pub args: Vec<String>,
    /// Where the program runs, when it matters. An AppImage only unpacks into the
    /// directory it is started from, so that directory has to be part of the step
    /// rather than a shell string wrapped around it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
}

impl Step {
    pub fn new(program: &str, args: &[&str]) -> Self {
        Step {
            program: program.to_string(),
            args: args.iter().map(|a| a.to_string()).collect(),
            cwd: None,
        }
    }

    /// The same step, run from `dir`.
    pub fn in_dir(self, dir: &str) -> Self {
        Step {
            cwd: Some(dir.to_string()),
            ..self
        }
    }

    /// What the operation log records, and what a person reads in it.
    pub fn command_line(&self) -> String {
        if self.args.is_empty() {
            self.program.clone()
        } else {
            format!("{} {}", self.program, self.args.join(" "))
        }
    }
}

/// What a command returned.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Output {
    pub status: i32,
    pub stdout: String,
    pub stderr: String,
}

impl Output {
    pub fn ok(&self) -> bool {
        self.status == 0
    }
}

/// Everything that touches the machine goes through this.
///
/// The daemon runs it as root; the tests record it. A module cannot reach the
/// system any other way, which is what keeps `core` free of privileges.
pub trait Runner {
    fn run(&mut self, step: &Step) -> Result<Output>;
}

/// What a module intends to do, and how dangerous it is.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Plan {
    pub module: String,
    pub action: String,
    /// One line the window can show as the button's consequence.
    pub summary: String,
    pub risk: Risk,
    /// The sentence a person must read before this runs. A plan of Medium or High
    /// risk that carries no warning is a bug, and [`Plan::checked`] refuses it.
    pub warning: Option<String>,
    pub steps: Vec<Step>,
    /// The steps that put the machine back. Empty when nothing needs undoing.
    pub undo: Vec<Step>,
}

impl Plan {
    pub fn needs_warning(&self) -> bool {
        self.risk >= Risk::Medium
    }

    /// A plan is only handed to a runner if it is honest about its risk.
    pub fn checked(self) -> Result<Plan> {
        if self.needs_warning() && self.warning.as_deref().unwrap_or("").trim().is_empty() {
            return Err(Error(format!(
                "{} {} is a {:?}-risk change with no warning to show",
                self.module, self.action, self.risk
            )));
        }
        Ok(self)
    }
}

/// Run a plan, and put back what ran if a later step fails.
///
/// The failure is reported with the command that failed and what it said, because
/// "it did not work" is not something a person can act on.
pub fn run_plan(plan: &Plan, runner: &mut dyn Runner) -> Result<Vec<Output>> {
    let mut done: Vec<Output> = Vec::new();
    for step in &plan.steps {
        let out = runner.run(step)?;
        if !out.ok() {
            let failure = format!(
                "{} exited {}: {}",
                step.command_line(),
                out.status,
                out.stderr.trim()
            );
            for undo in &plan.undo {
                // Undoing is best effort: the machine is already in a bad state and
                // the first failure is the one worth reporting.
                let _ = runner.run(undo);
            }
            return Err(Error(failure));
        }
        done.push(out);
    }
    Ok(done)
}

/// One thing a person can change.
pub trait SettingModule: Send + Sync {
    /// The name the window and the daemon use, stable across versions.
    fn name(&self) -> &'static str;
    /// The name a person reads.
    fn title(&self) -> &'static str;

    /// The current state, read without privileges.
    fn read(&self, runner: &mut dyn Runner) -> Result<serde_json::Value>;

    /// What the request would do. Pure: it runs nothing.
    fn plan(&self, action: &str, args: &serde_json::Value) -> Result<Plan>;

    /// Run a plan. The default runs its steps and undoes them on failure; a module
    /// overrides it only when the result needs reading back afterwards.
    fn apply(&self, plan: &Plan, runner: &mut dyn Runner) -> Result<serde_json::Value> {
        run_plan(plan, runner)?;
        Ok(serde_json::json!({ "done": plan.summary }))
    }

    /// Put back what a plan did.
    fn rollback(&self, plan: &Plan, runner: &mut dyn Runner) -> Result<()> {
        for step in &plan.undo {
            let out = runner.run(step)?;
            if !out.ok() {
                return Err(Error(format!(
                    "{} exited {}: {}",
                    step.command_line(),
                    out.status,
                    out.stderr.trim()
                )));
            }
        }
        Ok(())
    }
}
