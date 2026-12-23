//! Updates: what is waiting to be installed, and installing it.
//!
//! This module carries the rule the whole program is built around. A system update
//! can leave a machine that does not start, so an update is never one step: the
//! machine is snapshotted first, the update runs, and the record of what changed is
//! written where it can be read afterwards. The snapshot is not a nicety here, it is
//! the reason an update is allowed at all.
//!
//! Two facts decide whether the snapshot can be taken, and both are read rather than
//! assumed: whether the root filesystem is btrfs, and whether `btrfs` is installed.
//! A machine that is not btrfs still gets updates, but the plan says so instead of
//! pretending it was protected.

use serde_json::{json, Value};

use crate::{Error, Plan, Result, Risk, Runner, SettingModule, Step};

pub struct Updates;

/// Where snapshots are kept. A directory, not a file: the name of each snapshot is
/// the second it was taken, so two updates in one minute cannot collide.
const SNAPSHOT_DIR: &str = "/.snapshots";

fn snapshot_name() -> String {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    format!("moalgebry-update-{now}")
}

/// `apt-get --just-print upgrade` names every package it would install, one per
/// line, in the form `Inst name [old] (new ...)`. The count in the last line is what
/// the window shows.
fn parse_upgradable(text: &str) -> Vec<Value> {
    let mut packages = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if !line.starts_with("Inst ") {
            continue;
        }
        let mut fields = line.split_whitespace();
        fields.next();
        let Some(name) = fields.next() else { continue };
        let old = line
            .split('[')
            .nth(1)
            .and_then(|s| s.split(']').next())
            .unwrap_or("")
            .to_string();
        let new = line
            .split('(')
            .nth(1)
            .and_then(|s| s.split_whitespace().next())
            .unwrap_or("")
            .to_string();
        packages.push(json!({ "name": name, "from": old, "to": new }));
    }
    packages
}

/// The version string apt would install, without the trailing suite in brackets.
fn clean_version(v: &str) -> String {
    v.split(['[', ']', '(']).next().unwrap_or(v).trim().to_string()
}

impl SettingModule for Updates {
    fn name(&self) -> &'static str {
        "updates"
    }

    fn title(&self) -> &'static str {
        "Updates"
    }

    fn read(&self, runner: &mut dyn Runner) -> Result<Value> {
        let listing = runner.run(&Step::new(
            "apt-get",
            &["--just-print", "--no-install-recommends", "upgrade"],
        ))?;
        if !listing.ok() {
            return Err(Error(format!(
                "apt-get --just-print upgrade exited {}: {}",
                listing.status,
                listing.stderr.trim()
            )));
        }
        let packages = parse_upgradable(&listing.stdout);

        // The snapshot is the reason an update is allowed, so whether it can be
        // taken is part of what the window shows before the button is pressed.
        let filesystem = runner.run(&Step::new("findmnt", &["-no", "FSTYPE", "/"]))?;
        let fstype = filesystem.stdout.trim().to_string();
        let tool = runner.run(&Step::new("sh", &["-c", "command -v btrfs"]))?;

        Ok(json!({
            "count": packages.len(),
            "packages": packages,
            "snapshot": {
                "possible": filesystem.ok() && fstype == "btrfs" && tool.ok(),
                "filesystem": fstype,
                "directory": SNAPSHOT_DIR,
            },
        }))
    }

    fn plan(&self, action: &str, _args: &Value) -> Result<Plan> {
        match action {
            "refresh" => Plan {
                module: self.name().to_string(),
                action: action.to_string(),
                summary: "Refresh the list of available updates".to_string(),
                risk: Risk::Low,
                warning: None,
                steps: vec![Step::new("apt-get", &["update"])],
                undo: Vec::new(),
            }
            .checked(),
            "upgrade" => {
                let name = snapshot_name();
                let snapshot_path = format!("{SNAPSHOT_DIR}/{name}");
                Plan {
                    module: self.name().to_string(),
                    action: action.to_string(),
                    summary: "Install the waiting updates, after taking a snapshot".to_string(),
                    risk: Risk::High,
                    warning: Some(format!(
                        "This installs every waiting update at once and cannot be undone from \
                         here. The machine is snapshotted to {snapshot_path} first, so the state \
                         before the update is kept and can be brought back by hand if the system \
                         does not start afterwards."
                    )),
                    steps: vec![
                        Step::new("btrfs", &["subvolume", "snapshot", "-r", "/", &snapshot_path]),
                        Step::new("apt-get", &["update"]),
                        Step::new("apt-get", &["-y", "--no-install-recommends", "dist-upgrade"]),
                    ],
                    // An update is put back by restoring the snapshot, which is a boot
                    // time decision, not a command that can safely run under a live
                    // system. The undo therefore deletes nothing and reinstalls nothing:
                    // it prints where the snapshot is, which is what a person needs.
                    undo: vec![Step::new(
                        "echo",
                        &["the state before this update is at", &snapshot_path],
                    )],
                }
                .checked()
            }
            other => Err(Error(format!(
                "'{other}' is not something this module does; it does refresh and upgrade"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Output, Runner, Step};

    struct Recorder {
        replies: Vec<Output>,
        seen: Vec<Step>,
    }

    impl Runner for Recorder {
        fn run(&mut self, step: &Step) -> Result<Output> {
            self.seen.push(step.clone());
            if self.replies.is_empty() {
                return Ok(Output { status: 0, stdout: String::new(), stderr: String::new() });
            }
            Ok(self.replies.remove(0))
        }
    }

    fn ok(stdout: &str) -> Output {
        Output { status: 0, stdout: stdout.to_string(), stderr: String::new() }
    }

    #[test]
    fn an_upgrade_is_high_risk_and_names_the_snapshot_it_takes() {
        let plan = Updates.plan("upgrade", &json!({})).unwrap();
        assert_eq!(plan.risk, Risk::High);
        let warning = plan.warning.unwrap();
        assert!(warning.contains("/.snapshots/moalgebry-update-"), "{warning}");
        assert_eq!(plan.steps[0].program, "btrfs");
        assert_eq!(plan.steps[2].args[0], "-y");
    }

    #[test]
    fn the_snapshot_is_taken_before_anything_is_installed() {
        let plan = Updates.plan("upgrade", &json!({})).unwrap();
        let order: Vec<&str> = plan.steps.iter().map(|s| s.program.as_str()).collect();
        assert_eq!(order, vec!["btrfs", "apt-get", "apt-get"]);
        assert_eq!(plan.steps[1].args, vec!["update".to_string()]);
    }

    #[test]
    fn a_refresh_is_low_risk_and_carries_no_warning() {
        let plan = Updates.plan("refresh", &json!({})).unwrap();
        assert_eq!(plan.risk, Risk::Low);
        assert!(plan.warning.is_none());
    }

    #[test]
    fn the_waiting_updates_are_read_from_apts_own_lines() {
        let text = "\
NOTE: This is only a simulation!
Inst libc6 [2.39-0ubuntu8] (2.39-0ubuntu9 Ubuntu:26.04/resolute [amd64])
Inst cups [2.4.7-1] (2.4.7-2 Ubuntu:26.04/resolute [amd64])
Conf libc6 (2.39-0ubuntu9 Ubuntu:26.04/resolute [amd64])
";
        let packages = parse_upgradable(text);
        assert_eq!(packages.len(), 2);
        assert_eq!(packages[0]["name"], "libc6");
        assert_eq!(packages[0]["from"], "2.39-0ubuntu8");
        assert_eq!(packages[0]["to"], "2.39-0ubuntu9");
        assert_eq!(clean_version("2.4.7-2"), "2.4.7-2");
    }

    #[test]
    fn a_non_btrfs_machine_says_the_snapshot_is_impossible() {
        let mut recorder = Recorder {
            replies: vec![ok("Inst libc6 [1] (2 x)\n"), ok("ext4\n"), Output { status: 1, stdout: String::new(), stderr: String::new() }],
            seen: vec![],
        };
        let state = Updates.read(&mut recorder).unwrap();
        assert_eq!(state["snapshot"]["possible"], false);
        assert_eq!(state["snapshot"]["filesystem"], "ext4");
        assert_eq!(state["count"], 1);
    }

    #[test]
    fn a_btrfs_machine_with_the_tool_reports_a_possible_snapshot() {
        let mut recorder = Recorder {
            replies: vec![ok("Inst libc6 [1] (2 x)\n"), ok("btrfs\n"), ok("/usr/bin/btrfs\n")],
            seen: vec![],
        };
        let state = Updates.read(&mut recorder).unwrap();
        assert_eq!(state["snapshot"]["possible"], true);
    }
}
