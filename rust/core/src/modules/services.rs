//! Services: the background programs the system runs, and turning them on and off.
//!
//! This is the first module on the new shape, and it is the one that proves the
//! shape works: it reads the list without privileges, it plans a change with its
//! risk already decided, and it runs nothing itself.
//!
//! The care here is in two places. A unit name comes from a window, so it is
//! checked against a fixed pattern before it becomes an argument: a name is a name,
//! never a second command. And some units are load-bearing - stopping them leaves a
//! machine that looks broken to the person who did it - so those carry a High risk
//! and a warning that names the consequence, not just the action.

use serde_json::{json, Value};

use crate::{Error, Output, Plan, Result, Risk, Runner, SettingModule, Step};

pub struct Services;

/// Units whose absence is felt immediately: no network, no login screen, no
/// printing, no sound. Stopping one of these is allowed, but it is not an ordinary
/// toggle and the warning says so.
const LOAD_BEARING: &[&str] = &[
    "NetworkManager.service",
    "systemd-logind.service",
    "dbus.service",
    "gdm.service",
    "sshd.service",
    "polkit.service",
    "systemd-resolved.service",
    "cups.service",
];

/// A unit name is `name@instance.service` in the characters systemd allows. Nothing
/// that could be read as an option or as a second word survives this.
fn checked_unit(args: &Value) -> Result<String> {
    let unit = args
        .get("unit")
        .and_then(Value::as_str)
        .ok_or_else(|| Error("this action needs a unit name".to_string()))?;
    let name = unit.trim();
    if name.is_empty() || name.len() > 256 {
        return Err(Error("the unit name is empty or too long".to_string()));
    }
    if !name.ends_with(".service") {
        return Err(Error(format!("'{name}' is not a .service unit")));
    }
    let shaped = name
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '@' | '.' | '_' | ':' | '-'));
    if !shaped || name.starts_with('-') || name.contains("..") {
        return Err(Error(format!("'{name}' is not a unit name")));
    }
    Ok(name.to_string())
}

fn load_bearing(unit: &str) -> bool {
    LOAD_BEARING.contains(&unit)
}

/// `systemctl list-units` writes one row per unit: UNIT LOAD ACTIVE SUB DESCRIPTION.
fn parse_units(text: &str) -> Vec<Value> {
    let mut units = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with("UNIT") || line.starts_with("Legend:") {
            continue;
        }
        let mut fields = line.split_whitespace();
        let (Some(unit), Some(load), Some(active), Some(sub)) =
            (fields.next(), fields.next(), fields.next(), fields.next())
        else {
            continue;
        };
        let description = fields.collect::<Vec<_>>().join(" ");
        units.push(json!({
            "unit": unit,
            "load": load,
            "active": active,
            "sub": sub,
            "description": description,
            "load_bearing": load_bearing(unit),
        }));
    }
    units
}

impl SettingModule for Services {
    fn name(&self) -> &'static str {
        "services"
    }

    fn title(&self) -> &'static str {
        "Services"
    }

    fn read(&self, runner: &mut dyn Runner) -> Result<Value> {
        let out: Output = runner.run(&Step::new(
            "systemctl",
            &[
                "list-units",
                "--type=service",
                "--all",
                "--no-legend",
                "--plain",
                "--no-pager",
            ],
        ))?;
        if !out.ok() {
            return Err(Error(format!(
                "systemctl list-units exited {}: {}",
                out.status,
                out.stderr.trim()
            )));
        }
        Ok(json!({ "units": parse_units(&out.stdout) }))
    }

    fn plan(&self, action: &str, args: &Value) -> Result<Plan> {
        let unit = checked_unit(args)?;
        let (summary, risk, warning, step, undo) = match action {
            "start" => (
                format!("Start {unit}"),
                Risk::Low,
                None,
                Step::new("systemctl", &["start", &unit]),
                Step::new("systemctl", &["stop", &unit]),
            ),
            "stop" => {
                let warning = if load_bearing(&unit) {
                    Some(format!(
                        "Stopping {unit} takes away something the desktop uses: the machine can \
                         lose its network, its login screen or its sound until it is started again. \
                         The change survives until the next boot."
                    ))
                } else {
                    Some(format!(
                        "Stopping {unit} turns it off now. Programs that use it will fail until it \
                         is started again."
                    ))
                };
                (
                    format!("Stop {unit}"),
                    if load_bearing(&unit) { Risk::High } else { Risk::Medium },
                    warning,
                    Step::new("systemctl", &["stop", &unit]),
                    Step::new("systemctl", &["start", &unit]),
                )
            }
            "enable" => (
                format!("Start {unit} at every boot"),
                Risk::Low,
                None,
                Step::new("systemctl", &["enable", &unit]),
                Step::new("systemctl", &["disable", &unit]),
            ),
            "disable" => {
                let warning = if load_bearing(&unit) {
                    Some(format!(
                        "Turning off {unit} at boot leaves it off after a restart: the machine can \
                         come back without its network, its login screen or its sound."
                    ))
                } else {
                    Some(format!("{unit} will not start by itself after a restart."))
                };
                (
                    format!("Do not start {unit} at boot"),
                    if load_bearing(&unit) { Risk::High } else { Risk::Medium },
                    warning,
                    Step::new("systemctl", &["disable", &unit]),
                    Step::new("systemctl", &["enable", &unit]),
                )
            }
            other => {
                return Err(Error(format!(
                    "'{other}' is not something this module does; it does start, stop, enable and disable"
                )))
            }
        };

        Plan {
            module: self.name().to_string(),
            action: action.to_string(),
            summary,
            risk,
            warning,
            steps: vec![step],
            undo: vec![undo],
        }
        .checked()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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

    #[test]
    fn a_unit_name_cannot_become_a_second_command() {
        for bad in [
            json!({"unit": "cups.service; rm -rf /"}),
            json!({"unit": "--now"}),
            json!({"unit": "cups"}),
            json!({"unit": ""}),
            json!({"unit": "../../etc/passwd.service"}),
            json!({}),
        ] {
            assert!(checked_unit(&bad).is_err(), "{bad} was accepted as a unit");
        }
        assert_eq!(checked_unit(&json!({"unit": "cups.service"})).unwrap(), "cups.service");
        assert_eq!(
            checked_unit(&json!({"unit": "getty@tty1.service"})).unwrap(),
            "getty@tty1.service"
        );
    }

    #[test]
    fn stopping_a_load_bearing_unit_is_high_risk_and_says_why() {
        let plan = Services.plan("stop", &json!({"unit": "NetworkManager.service"})).unwrap();
        assert_eq!(plan.risk, Risk::High);
        assert!(plan.warning.unwrap().contains("network"));
    }

    #[test]
    fn stopping_an_ordinary_unit_is_medium_risk() {
        let plan = Services.plan("stop", &json!({"unit": "cups-browsed.service"})).unwrap();
        assert_eq!(plan.risk, Risk::Medium);
        assert!(plan.warning.is_some());
        assert_eq!(plan.undo[0], Step::new("systemctl", &["start", "cups-browsed.service"]));
    }

    #[test]
    fn planning_runs_nothing() {
        let mut recorder = Recorder { replies: vec![], seen: vec![] };
        Services.plan("stop", &json!({"unit": "cups.service"})).unwrap();
        assert!(recorder.seen.is_empty());
        // And reading is the only thing that touches the machine.
        let mut recorder = Recorder { replies: vec![], seen: vec![] };
        let _ = Services.read(&mut recorder);
        assert_eq!(recorder.seen.len(), 1);
        assert_eq!(recorder.seen[0].program, "systemctl");
    }

    #[test]
    fn a_failed_step_puts_back_what_ran() {
        let plan = Services.plan("stop", &json!({"unit": "cups.service"})).unwrap();
        let mut recorder = Recorder {
            replies: vec![Output { status: 1, stdout: String::new(), stderr: "no such unit".into() }],
            seen: vec![],
        };
        let err = crate::run_plan(&plan, &mut recorder).unwrap_err();
        assert!(err.0.contains("no such unit"));
        // The stop was tried, then the undo.
        assert_eq!(recorder.seen.len(), 2);
        assert_eq!(recorder.seen[1], Step::new("systemctl", &["start", "cups.service"]));
    }

    #[test]
    fn the_unit_list_is_read_from_systemctls_own_columns() {
        let text = "\
cups.service    loaded active running CUPS Scheduler
sshd.service    loaded active running OpenBSD Secure Shell server
foo.service     loaded inactive dead  A service with a long description here
";
        let units = parse_units(text);
        assert_eq!(units.len(), 3);
        assert_eq!(units[0]["unit"], "cups.service");
        assert_eq!(units[0]["sub"], "running");
        assert_eq!(units[0]["description"], "CUPS Scheduler");
        assert_eq!(units[1]["load_bearing"], true);
        assert_eq!(units[2]["description"], "A service with a long description here");
    }
}
