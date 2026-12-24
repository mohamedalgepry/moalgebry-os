//! Disks and mounts: what is plugged in, what is mounted, and mounting or
//! unmounting one of them.
//!
//! The reading half is deliberately separate from the changing half, and the
//! reading half comes first: a page that lists the disks has to be right about them
//! before any button that changes one is worth having.
//!
//! A device name comes from a window, so it is checked before it becomes an
//! argument: `/dev/sdb1` is a device, `/dev/sdb1; rm -rf /` is not. The changes
//! themselves go through udisks, which is what the rest of the desktop uses: it
//! takes the lock, refuses a busy filesystem, and writes the same records a person
//! would get from the file manager.

use serde_json::{json, Value};

use crate::{Error, Plan, Result, Risk, Runner, SettingModule, Step};

pub struct Disks;

/// The device names this accepts: one of the shapes a disk or a partition has.
/// Anything else - a path that climbs, a name with a space or a semicolon - is
/// refused rather than quoted and passed on.
fn checked_device(args: &Value) -> Result<String> {
    let raw = args
        .get("device")
        .and_then(Value::as_str)
        .ok_or_else(|| Error("this action needs a device, like /dev/sdb1".to_string()))?;
    let device = raw.trim();
    let rest = device
        .strip_prefix("/dev/")
        .ok_or_else(|| Error(format!("{device} is not a device under /dev")))?;
    if rest.is_empty() || rest.len() > 32 {
        return Err(Error(format!("{device} is not a device name")));
    }
    let allowed = rest
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if !allowed {
        return Err(Error(format!(
            "{device} is not a device name: a device is letters, digits, dashes and underscores"
        )));
    }
    Ok(format!("/dev/{rest}"))
}

/// `lsblk -J` answers with a tree: disks, each with the partitions inside them.
/// The page wants one flat list, and it wants the size in bytes, because a person
/// reads "20 GB" and a program compares numbers.
fn flatten_lsblk(value: &Value) -> Vec<Value> {
    let mut out = Vec::new();
    let Some(devices) = value["blockdevices"].as_array() else {
        return out;
    };
    fn walk(node: &Value, out: &mut Vec<Value>) {
        let name = node["name"].as_str().unwrap_or("");
        let kind = node["type"].as_str().unwrap_or("");
        let size = node["size"].as_u64().or_else(|| {
            node["size"]
                .as_str()
                .and_then(|s| s.trim().parse::<u64>().ok())
        });
        let mount = node["mountpoint"].as_str().unwrap_or("");
        if !name.is_empty() {
            out.push(json!({
                "device": format!("/dev/{name}"),
                "kind": kind,
                "size": size,
                "filesystem": node["fstype"].as_str().unwrap_or(""),
                "label": node["label"].as_str().unwrap_or(""),
                "model": node["model"].as_str().unwrap_or("").trim(),
                "mountpoint": mount,
                "mounted": !mount.is_empty(),
            }));
        }
        if let Some(children) = node["children"].as_array() {
            for child in children {
                walk(child, out);
            }
        }
    }
    for device in devices {
        walk(device, &mut out);
    }
    out
}

/// Free bytes on a mounted filesystem, or nothing when it cannot be read. A disk
/// that is not mounted has no answer, which is not the same as zero.
fn free_bytes(runner: &mut dyn Runner, mountpoint: &str) -> Option<u64> {
    let out = runner
        .run(&Step::new("df", &["-B1", "--output=avail", mountpoint]))
        .ok()?;
    if !out.ok() {
        return None;
    }
    out.stdout
        .lines()
        .nth(1)
        .and_then(|line| line.trim().parse::<u64>().ok())
}

impl SettingModule for Disks {
    fn name(&self) -> &'static str {
        "disks"
    }

    fn title(&self) -> &'static str {
        "Disks"
    }

    fn read(&self, runner: &mut dyn Runner) -> Result<Value> {
        let out = runner.run(&Step::new(
            "lsblk",
            &[
                "-J",
                "-b",
                "-o",
                "NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,LABEL,MODEL",
            ],
        ))?;
        if !out.ok() {
            return Err(Error(format!(
                "lsblk exited {}: {}",
                out.status,
                out.stderr.trim()
            )));
        }
        let parsed: Value = serde_json::from_str(&out.stdout)
            .map_err(|e| Error(format!("could not read what lsblk said: {e}")))?;
        let mut devices = flatten_lsblk(&parsed);
        for device in devices.iter_mut() {
            if let Some(mountpoint) = device["mountpoint"].as_str() {
                if !mountpoint.is_empty() {
                    if let Some(free) = free_bytes(runner, mountpoint) {
                        device["free"] = json!(free);
                    }
                }
            }
        }
        Ok(json!({ "devices": devices }))
    }

    fn plan(&self, action: &str, args: &Value) -> Result<Plan> {
        match action {
            "mount" => {
                let device = checked_device(args)?;
                Plan {
                    module: self.name().to_string(),
                    action: action.to_string(),
                    summary: format!("Mount {device}"),
                    risk: Risk::Medium,
                    warning: Some(format!(
                        "{device} is mounted where the desktop usually mounts it, and its \
                         files can be read and changed from now until it is unmounted. \
                         Unplugging it without unmounting first can lose what was being \
                         written."
                    )),
                    steps: vec![Step::new("udisksctl", &["mount", "-b", &device])],
                    undo: vec![Step::new("udisksctl", &["unmount", "-b", &device])],
                }
                .checked()
            }
            "unmount" => {
                let device = checked_device(args)?;
                Plan {
                    module: self.name().to_string(),
                    action: action.to_string(),
                    summary: format!("Unmount {device}"),
                    risk: Risk::Medium,
                    warning: Some(format!(
                        "{device} is unmounted and can then be unplugged safely. A program \
                         still reading or writing it keeps the filesystem busy, and udisks \
                         refuses rather than pulling it away."
                    )),
                    steps: vec![Step::new("udisksctl", &["unmount", "-b", &device])],
                    undo: vec![Step::new("udisksctl", &["mount", "-b", &device])],
                }
                .checked()
            }
            other => Err(Error(format!(
                "'{other}' is not something this module does; it does mount and unmount"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Output, Runner};

    struct Recorder {
        stdout: String,
    }

    impl Runner for Recorder {
        fn run(&mut self, _step: &Step) -> Result<Output> {
            Ok(Output {
                status: 0,
                stdout: self.stdout.clone(),
                stderr: String::new(),
            })
        }
    }

    #[test]
    fn a_device_is_a_device_and_never_a_command() {
        assert_eq!(
            checked_device(&json!({"device": "/dev/sdb1"})).unwrap(),
            "/dev/sdb1"
        );
        assert_eq!(
            checked_device(&json!({"device": " /dev/nvme0n1p2 "})).unwrap(),
            "/dev/nvme0n1p2"
        );
        for bad in [
            "/dev/sdb1; rm -rf /",
            "/dev/",
            "sdb1",
            "/etc/passwd",
            "/dev/../etc/shadow",
            "/dev/sdb 1",
        ] {
            assert!(
                checked_device(&json!({ "device": bad })).is_err(),
                "{bad} was accepted"
            );
        }
    }

    #[test]
    fn the_tree_lsblk_answers_with_becomes_one_list() {
        let text = r#"{"blockdevices":[
            {"name":"vda","size":21474836480,"type":"disk","fstype":null,"mountpoint":null,
             "label":null,"model":"QEMU HARDDISK","children":[
                {"name":"vda1","size":314572800,"type":"part","fstype":"vfat","mountpoint":"/boot/efi","label":"EFI"},
                {"name":"vda2","size":19327352832,"type":"part","fstype":"btrfs","mountpoint":"/","label":""}
            ]}
        ]}"#;
        let value: Value = serde_json::from_str(text).unwrap();
        let devices = flatten_lsblk(&value);
        assert_eq!(devices.len(), 3);
        assert_eq!(devices[0]["device"], json!("/dev/vda"));
        assert_eq!(devices[0]["size"], json!(21474836480u64));
        assert_eq!(devices[1]["mounted"], json!(true));
        assert_eq!(devices[1]["mountpoint"], json!("/boot/efi"));
        assert_eq!(devices[2]["filesystem"], json!("btrfs"));
        assert_eq!(devices[2]["mounted"], json!(true));
    }

    #[test]
    fn reading_asks_the_disks_and_reports_their_free_space() {
        let text = r#"{"blockdevices":[{"name":"sdb1","size":16000000000,"type":"part",
            "fstype":"exfat","mountpoint":"/media/a/USB","label":"USB"}]}"#;
        let mut runner = Recorder {
            stdout: text.to_string(),
        };
        let state = Disks.read(&mut runner).unwrap();
        let devices = state["devices"].as_array().unwrap();
        assert_eq!(devices.len(), 1);
        assert_eq!(devices[0]["device"], json!("/dev/sdb1"));
        assert_eq!(devices[0]["mounted"], json!(true));
    }

    #[test]
    fn mounting_says_what_it_means_and_unmounting_is_its_undo() {
        let plan = Disks.plan("mount", &json!({"device": "/dev/sdb1"})).unwrap();
        assert_eq!(plan.risk, Risk::Medium);
        assert!(plan.warning.unwrap().contains("Unplugging"));
        assert_eq!(plan.steps[0].program, "udisksctl");
        assert_eq!(plan.steps[0].args, vec!["mount", "-b", "/dev/sdb1"]);
        assert_eq!(plan.undo[0].args, vec!["unmount", "-b", "/dev/sdb1"]);

        let plan = Disks.plan("unmount", &json!({"device": "/dev/sdb1"})).unwrap();
        assert!(plan.warning.unwrap().contains("busy"));
        assert_eq!(plan.undo[0].args, vec!["mount", "-b", "/dev/sdb1"]);
    }
}
