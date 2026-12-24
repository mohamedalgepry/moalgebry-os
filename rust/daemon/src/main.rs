//! The privileged half of the settings app.
//!
//! It owns the system bus name `org.moalgebry.Settings1`, and every call to it is
//! answered in the same order: who is asking, may they, what is the plan, run it,
//! write it down. The window has no privileges at all; this program is the only
//! thing that runs as root, and it runs only the commands a plan in `core` names.
//!
//! Two rules are enforced here rather than in the window:
//!
//!   * polkit is asked for the action being performed, one action per verb, with
//!     the person's own session in front of them. A refusal stops the call before
//!     anything runs.
//!   * every apply is appended to the operation log with the commands it ran, so a
//!     change can be traced and undone months later.
//!
//! `--selftest` exists for the build: it proves the binary starts, finds its
//! modules and can plan a change, without a system bus and without running anything.

use std::io::Write;
use std::path::PathBuf;
use std::process::Command;
use std::sync::Mutex;

use moalgebry_core::{log, modules, Output, Plan, Result, Risk, Runner, Step};
use serde_json::Value;

const BUS_NAME: &str = "org.moalgebry.Settings1";
const OBJECT_PATH: &str = "/org/moalgebry/Settings1";
const LOG_PATH: &str = "/var/log/moalgebry-settings/operations.jsonl";

/// Runs a command as the daemon, which is root, with no shell in between.
struct RootRunner;

impl Runner for RootRunner {
    fn run(&mut self, step: &Step) -> Result<Output> {
        let mut command = Command::new(&step.program);
        command.args(&step.args);
        if let Some(dir) = &step.cwd {
            command.current_dir(dir);
        }
        let out = command.output()?;
        Ok(Output {
            status: out.status.code().unwrap_or(-1),
            stdout: String::from_utf8_lossy(&out.stdout).to_string(),
            stderr: String::from_utf8_lossy(&out.stderr).to_string(),
        })
    }
}

struct Settings {
    log_path: PathBuf,
    /// One call at a time: two applies at once on the same machine is how a rollback
    /// undoes the wrong change.
    busy: Mutex<()>,
}

fn json_error(message: impl Into<String>) -> zbus::fdo::Error {
    zbus::fdo::Error::Failed(message.into())
}

/// One number out of the bus, asked with `busctl` so that the daemon does not carry
/// a second D-Bus client for two questions.
fn bus_number(method: &str, sender: &str) -> std::result::Result<u32, String> {
    let out = Command::new("busctl")
        .args([
            "call",
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            method,
            "s",
            sender,
        ])
        .output()
        .map_err(|e| format!("could not run busctl: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "{method} failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ));
    }
    // busctl prints the signature and then the value: "u 1234".
    String::from_utf8_lossy(&out.stdout)
        .split_whitespace()
        .nth(1)
        .and_then(|v| v.parse::<u32>().ok())
        .ok_or_else(|| format!("{method} answered something unreadable"))
}

/// The pid and uid behind a bus connection.
fn caller(sender: &str) -> std::result::Result<(u32, u32), String> {
    let pid = bus_number("GetConnectionUnixProcessID", sender)?;
    let uid = bus_number("GetConnectionUnixUser", sender)?;
    Ok((pid, uid))
}

/// The user name behind a uid, for the log.
fn user_name(uid: u32) -> String {
    std::fs::read_to_string("/etc/passwd")
        .ok()
        .and_then(|text| {
            text.lines()
                .find(|l| l.split(':').nth(2).and_then(|f| f.parse::<u32>().ok()) == Some(uid))
                .and_then(|l| l.split(':').next().map(str::to_string))
        })
        .unwrap_or_else(|| uid.to_string())
}

/// Ask polkit about one action for one process, with the person's session in front
/// of them. `pkcheck` is polkit's own client: it does the marshalling and the
/// session lookup, and its exit status is the answer.
fn authorised(pid: u32, action: &str) -> bool {
    Command::new("pkcheck")
        .arg("--action-id")
        .arg(action)
        .arg("--process")
        .arg(pid.to_string())
        .arg("--allow-user-interaction")
        .output()
        .map(|out| out.status.success())
        .unwrap_or(false)
}

/// The polkit action for a verb, so the policy can grant one without the others.
fn polkit_action(module: &str, action: &str) -> String {
    format!("org.moalgebry.settings.{module}.{action}")
}

fn parse_args(text: &str) -> Value {
    if text.trim().is_empty() {
        return Value::Object(Default::default());
    }
    serde_json::from_str(text).unwrap_or(Value::Null)
}

#[zbus::interface(name = "org.moalgebry.Settings1")]
impl Settings {
    /// What the window can show, without asking for anything privileged.
    fn list_modules(&self) -> String {
        modules::catalogue().to_string()
    }

    fn read(&self, module: String) -> zbus::fdo::Result<String> {
        let module = modules::by_name(&module).ok_or_else(|| json_error("no such module"))?;
        module
            .read(&mut RootRunner)
            .map(|v| v.to_string())
            .map_err(|e| json_error(e.0))
    }

    /// What a change would do. Runs nothing, needs no permission: it is a question.
    fn plan(&self, module: String, action: String, args: String) -> zbus::fdo::Result<String> {
        let module = modules::by_name(&module).ok_or_else(|| json_error("no such module"))?;
        module
            .plan(&action, &parse_args(&args))
            .map(|p| serde_json::to_string(&p).unwrap_or_default())
            .map_err(|e| json_error(e.0))
    }

    fn apply(
        &self,
        #[zbus(header)] header: zbus::message::Header<'_>,
        module: String,
        action: String,
        args: String,
    ) -> zbus::fdo::Result<String> {
        let _guard = self.busy.lock().map_err(|_| json_error("busy"))?;

        let found = modules::by_name(&module).ok_or_else(|| json_error("no such module"))?;
        let args = parse_args(&args);
        let plan = found.plan(&action, &args).map_err(|e| json_error(e.0))?;

        let sender = header
            .sender()
            .map(|s| s.to_string())
            .ok_or_else(|| json_error("this call has no sender"))?;
        let (pid, uid) = caller(&sender).map_err(json_error)?;

        let action_id = polkit_action(&module, &action);
        if !authorised(pid, &action_id) {
            return Err(json_error(format!(
                "not allowed: {action_id} was refused for this user"
            )));
        }

        let id = log::next_id(&self.log_path);
        let mut record = log::Record::from_plan(&plan, &args, &user_name(uid), uid, &action_id, id);

        let result = found.apply(&plan, &mut RootRunner);
        let answer = match &result {
            Ok(value) => value.to_string(),
            Err(e) => {
                record.outcome = e.0.clone();
                let _ = log::append(&self.log_path, &record);
                return Err(json_error(e.0.clone()));
            }
        };
        if let Err(e) = log::append(&self.log_path, &record) {
            // The change happened; a log that cannot be written must not turn that
            // into a failure the person would retry.
            eprintln!("moalgebry-settingsd: could not write the operation log: {e}");
        }
        Ok(serde_json::json!({ "id": id, "risk": plan.risk, "result": answer }).to_string())
    }

    /// Put back a change that was applied earlier, named by its log line.
    fn rollback(
        &self,
        #[zbus(header)] header: zbus::message::Header<'_>,
        id: u64,
    ) -> zbus::fdo::Result<String> {
        let _guard = self.busy.lock().map_err(|_| json_error("busy"))?;

        let records = log::read(&self.log_path).map_err(|e| json_error(e.to_string()))?;
        let record = records
            .iter()
            .find(|r| r.id == id)
            .ok_or_else(|| json_error(format!("no operation numbered {id}")))?
            .clone();
        if record.undo_of.is_some() {
            return Err(json_error("that line is itself an undo"));
        }

        let found = modules::by_name(&record.module).ok_or_else(|| json_error("no such module"))?;
        // Planned again from the request that was logged, so the module decides what
        // putting it back means rather than the log guessing.
        let plan: Plan = found
            .plan(&record.action, &record.args)
            .map_err(|e| json_error(e.0))?;

        let sender = header
            .sender()
            .map(|s| s.to_string())
            .ok_or_else(|| json_error("this call has no sender"))?;
        let (pid, uid) = caller(&sender).map_err(json_error)?;
        let action_id = polkit_action(&record.module, &record.action);
        if !authorised(pid, &action_id) {
            return Err(json_error(format!(
                "not allowed: {action_id} was refused for this user"
            )));
        }

        found.rollback(&plan, &mut RootRunner).map_err(|e| json_error(e.0))?;

        let next = log::next_id(&self.log_path);
        let mut undo =
            log::Record::from_plan(&plan, &record.args, &user_name(uid), uid, &action_id, next);
        undo.summary = format!("Undo of operation {id}: {}", record.summary);
        undo.commands = plan.undo.iter().map(|s| s.command_line()).collect();
        undo.undo_of = Some(id);
        let _ = log::append(&self.log_path, &undo);
        Ok(serde_json::json!({ "id": next, "undone": id }).to_string())
    }

    /// The log, newest last, so the window can show what this program has changed.
    fn operations(&self, limit: u32) -> String {
        let mut records = log::read(&self.log_path).unwrap_or_default();
        let limit = if limit == 0 { 50 } else { limit as usize };
        if records.len() > limit {
            records = records.split_off(records.len() - limit);
        }
        serde_json::to_string(&records).unwrap_or_else(|_| "[]".to_string())
    }
}

/// Proof that the binary starts and that the modules answer, with nothing run.
fn selftest() -> i32 {
    let catalogue = modules::catalogue();
    println!("modules: {catalogue}");

    let services = match modules::by_name("services") {
        Some(m) => m,
        None => {
            eprintln!("FAIL: the services module is not registered");
            return 1;
        }
    };
    let plan = match services.plan("stop", &serde_json::json!({ "unit": "cups.service" })) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("FAIL: could not plan: {e}");
            return 1;
        }
    };
    println!("plan: {}", serde_json::to_string(&plan).unwrap_or_default());
    if plan.risk < Risk::Medium || plan.warning.is_none() {
        eprintln!("FAIL: a stop came back without a warning");
        return 1;
    }
    let refused = services.plan("stop", &serde_json::json!({ "unit": "cups.service; id" }));
    if refused.is_ok() {
        eprintln!("FAIL: a unit name carrying a second command was accepted");
        return 1;
    }
    println!("polkit action for that plan: {}", polkit_action("services", "stop"));
    println!("selftest: ok");
    0
}

fn main() {
    if std::env::args().any(|a| a == "--selftest") {
        std::process::exit(selftest());
    }
    if std::env::args().any(|a| a == "--version") {
        println!("moalgebry-settingsd {}", env!("CARGO_PKG_VERSION"));
        return;
    }

    let settings = Settings {
        log_path: PathBuf::from(LOG_PATH),
        busy: Mutex::new(()),
    };

    let conn = match zbus::blocking::Connection::system() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("moalgebry-settingsd: no system bus: {e}");
            std::process::exit(1);
        }
    };
    if let Err(e) = conn.request_name(BUS_NAME) {
        eprintln!("moalgebry-settingsd: could not take {BUS_NAME}: {e}");
        std::process::exit(1);
    }
    if let Err(e) = conn.object_server().at(OBJECT_PATH, settings) {
        eprintln!("moalgebry-settingsd: could not serve {OBJECT_PATH}: {e}");
        std::process::exit(1);
    }
    // The connection owns the threads; the process stays alive on it.
    let _ = std::io::stdout().flush();
    loop {
        std::thread::park();
    }
}
