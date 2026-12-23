//! The operation log: one JSON object per line, one line per apply.
//!
//! It is written by the daemon and read by whoever wants to know what was changed,
//! when, by which user and with what result - the person themselves, or a support
//! conversation months later. It is append-only JSON lines rather than a database
//! because a file survives a broken system and `grep` is a reader everyone has.
//!
//! Nothing secret goes in it: no passwords, no tokens, no file contents. A step is
//! recorded as the command that ran, which is already visible in the process list.

use serde::{Deserialize, Serialize};
use std::io::Write;
use std::path::Path;

use crate::{Plan, Risk};

/// What happened, as the log remembers it.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Record {
    /// Unix seconds, so the file sorts and needs no locale.
    pub at: i64,
    /// The account that asked, by name and uid.
    pub user: String,
    pub uid: u32,
    /// The polkit action that was checked, so the log says what was authorised.
    pub polkit_action: String,
    pub module: String,
    pub action: String,
    /// The request the module planned from, so an undo can plan it again.
    pub args: serde_json::Value,
    pub summary: String,
    pub risk: Risk,
    pub warning: Option<String>,
    /// The commands, in the order they ran.
    pub commands: Vec<String>,
    /// `ok`, or the sentence the module failed with.
    pub outcome: String,
    /// Set when this record is the undo of an earlier one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub undo_of: Option<u64>,
    /// The line this record got, which is what an undo names.
    pub id: u64,
}

impl Record {
    pub fn from_plan(
        plan: &Plan,
        args: &serde_json::Value,
        user: &str,
        uid: u32,
        polkit_action: &str,
        id: u64,
    ) -> Self {
        Record {
            at: now_seconds(),
            user: user.to_string(),
            uid,
            polkit_action: polkit_action.to_string(),
            module: plan.module.clone(),
            action: plan.action.clone(),
            args: args.clone(),
            summary: plan.summary.clone(),
            risk: plan.risk,
            warning: plan.warning.clone(),
            commands: plan.steps.iter().map(|s| s.command_line()).collect(),
            outcome: "ok".to_string(),
            undo_of: None,
            id,
        }
    }
}

fn now_seconds() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Append one record. The file is created if the directory exists, and the write is
/// a single line so a reader never sees half a record.
pub fn append(path: &Path, record: &Record) -> std::io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut line = serde_json::to_string(record)?;
    line.push('\n');
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)?;
    file.write_all(line.as_bytes())?;
    file.flush()
}

/// Every record, newest last. A malformed line is skipped rather than failing the
/// read: a log with one bad line is still worth reading.
pub fn read(path: &Path) -> std::io::Result<Vec<Record>> {
    let text = match std::fs::read_to_string(path) {
        Ok(t) => t,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    Ok(text
        .lines()
        .filter(|l| !l.trim().is_empty())
        .filter_map(|l| serde_json::from_str::<Record>(l).ok())
        .collect())
}

/// The next id: one more than the highest line already there.
pub fn next_id(path: &Path) -> u64 {
    read(path)
        .map(|records| records.iter().map(|r| r.id).max().unwrap_or(0) + 1)
        .unwrap_or(1)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Plan, Risk, Step};

    fn plan() -> Plan {
        Plan {
            module: "services".into(),
            action: "stop".into(),
            summary: "Stop cups.service".into(),
            risk: Risk::Medium,
            warning: Some("Printing stops until it is started again.".into()),
            steps: vec![Step::new("systemctl", &["stop", "cups.service"])],
            undo: vec![Step::new("systemctl", &["start", "cups.service"])],
        }
    }

    #[test]
    fn a_record_round_trips_through_the_file() {
        let dir = std::env::temp_dir().join(format!("moalgebry-log-test-{}", std::process::id()));
        let path = dir.join("operations.jsonl");
        let _ = std::fs::remove_dir_all(&dir);

        let args = serde_json::json!({ "unit": "cups.service" });
        let mut record = Record::from_plan(
            &plan(),
            &args,
            "mohamed",
            1000,
            "org.moalgebry.settings.services.stop",
            1,
        );
        append(&path, &record).unwrap();
        // The second apply gets the next number, the way the daemon numbers them.
        record.id = next_id(&path);
        record.outcome = "systemctl exited 1: no such unit".into();
        append(&path, &record).unwrap();

        let back = read(&path).unwrap();
        assert_eq!(back.len(), 2);
        assert_eq!(back[0].module, "services");
        assert_eq!(back[0].commands, vec!["systemctl stop cups.service".to_string()]);
        assert_eq!(back[0].args["unit"], "cups.service");
        assert_eq!(back[1].outcome, "systemctl exited 1: no such unit");
        assert_eq!(next_id(&path), 3);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_log_that_does_not_exist_yet_reads_as_empty() {
        let path = std::env::temp_dir().join("moalgebry-log-never-written.jsonl");
        let _ = std::fs::remove_file(&path);
        assert!(read(&path).unwrap().is_empty());
        assert_eq!(next_id(&path), 1);
    }
}
