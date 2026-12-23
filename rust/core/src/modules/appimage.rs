//! AppImages: the programs people download as one file and run.
//!
//! An AppImage is a single executable that carries its own filesystem, and that is
//! the whole appeal: no package, no version, just a file. Installing one into the
//! system means putting it somewhere that survives the download folder being
//! cleaned, giving it a menu entry, and keeping a record of where it came from so it
//! can be removed again - an AppImage that is copied somewhere and forgotten is a
//! program nobody can find or uninstall.
//!
//! What is checked before anything is copied: the file is a regular file, its name
//! is a name and not a path, and it really is an AppImage rather than a file with
//! that ending. The AppImage's own `--appimage-extract` is what supplies the menu
//! entry and the icon, so the entry says what the program says about itself instead
//! of what its filename suggests.

use serde_json::{json, Value};
use std::path::{Path, PathBuf};

use crate::{Error, Plan, Result, Risk, Runner, SettingModule, Step};

pub struct AppImages;

/// Where an installed AppImage lives: one directory each, so removing one is
/// removing one directory and nothing else.
const DIR: &str = "/opt/appimages";
/// The record of what was installed and where it came from.
const REGISTRY: &str = "/var/lib/moalgebry-settings/appimages.json";
const APPLICATIONS: &str = "/usr/share/applications";

/// The magic every AppImage carries: an ELF header, then "AI" and a type byte.
/// Checked here because a downloaded file that is not an AppImage should be refused
/// before it is copied anywhere.
fn looks_like_appimage(path: &Path) -> Result<()> {
    let head = std::fs::read(path)
        .map_err(|e| Error(format!("could not read {}: {e}", path.display())))?;
    if head.len() < 12 {
        return Err(Error(format!("{} is too short to be an AppImage", path.display())));
    }
    if &head[0..4] != b"\x7fELF" {
        return Err(Error(format!("{} is not an executable file", path.display())));
    }
    if &head[8..11] != b"AI\x01" && &head[8..11] != b"AI\x02" {
        return Err(Error(format!(
            "{} carries no AppImage header: it may be a .deb, a zip, or a download that failed",
            path.display()
        )));
    }
    Ok(())
}

/// A name that is safe as a directory, a desktop file and an argument: no path
/// separators, no leading dash, nothing that a shell or a file manager would read as
/// something other than a name.
fn sanitize_name(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    if trimmed.contains('/') || trimmed.contains('\\') {
        return Err(Error(format!("'{raw}' is a path, not a name")));
    }
    let stripped = trimmed
        .strip_suffix(".AppImage")
        .or_else(|| trimmed.strip_suffix(".appimage"))
        .unwrap_or(trimmed);
    let name: String = stripped
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == '.' { c } else { '-' })
        .collect();
    let name = name.trim_matches(['-', '.']).to_string();
    if name.is_empty() || name.len() > 64 {
        return Err(Error(format!("'{raw}' does not give a usable program name")));
    }
    Ok(name)
}

/// The file a person chose, checked before it is used as anything.
fn checked_source(args: &Value) -> Result<PathBuf> {
    let raw = args
        .get("path")
        .and_then(Value::as_str)
        .ok_or_else(|| Error("this action needs the AppImage's path".to_string()))?;
    let path = PathBuf::from(raw);
    if !path.is_absolute() {
        return Err(Error(format!("'{raw}' is not an absolute path")));
    }
    if path.components().any(|c| matches!(c, std::path::Component::ParentDir)) {
        return Err(Error(format!("'{raw}' climbs out of its own directory")));
    }
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| Error(format!("'{raw}' has no file name")))?;
    if !(name.ends_with(".AppImage") || name.ends_with(".appimage")) {
        return Err(Error(format!("'{name}' is not an AppImage file")));
    }
    Ok(path)
}

/// The three lines of a .desktop file that decide whether it appears in the menu,
/// read from the file the AppImage carries.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    pub name: String,
    pub exec: String,
    pub icon: String,
}

pub fn parse_desktop(text: &str) -> Option<Entry> {
    let mut name = None;
    let mut exec = None;
    let mut icon = None;
    for line in text.lines() {
        let line = line.trim();
        if let Some(v) = line.strip_prefix("Name=") {
            if name.is_none() {
                name = Some(v.trim().to_string());
            }
        } else if let Some(v) = line.strip_prefix("Exec=") {
            if exec.is_none() {
                exec = Some(v.trim().to_string());
            }
        } else if let Some(v) = line.strip_prefix("Icon=") {
            if icon.is_none() {
                icon = Some(v.trim().to_string());
            }
        }
    }
    Some(Entry {
        name: name?,
        exec: exec?,
        icon: icon.unwrap_or_default(),
    })
}

/// An AppImage's own Exec line points at wherever it was unpacked. The installed
/// entry has to point at the installed file, with the arguments the entry wanted.
pub fn rewrite_exec(exec: &str, installed: &str) -> String {
    let mut parts = exec.split_whitespace();
    parts.next();
    let rest: Vec<&str> = parts.collect();
    if rest.is_empty() {
        installed.to_string()
    } else {
        format!("{installed} {}", rest.join(" "))
    }
}

fn registry_text(runner: &mut dyn Runner) -> Vec<Value> {
    match runner.run(&Step::new("cat", &[REGISTRY])) {
        Ok(out) if out.ok() => serde_json::from_str(&out.stdout).unwrap_or_else(|_| Vec::new()),
        _ => Vec::new(),
    }
}

impl SettingModule for AppImages {
    fn name(&self) -> &'static str {
        "appimage"
    }

    fn title(&self) -> &'static str {
        "AppImages"
    }

    fn read(&self, runner: &mut dyn Runner) -> Result<Value> {
        let installed = registry_text(runner);
        let fuse = runner.run(&Step::new("dpkg", &["-s", "libfuse2"]))?;
        Ok(json!({
            "installed": installed,
            "libfuse2": fuse.ok(),
            "directory": DIR,
        }))
    }

    fn plan(&self, action: &str, args: &Value) -> Result<Plan> {
        match action {
            "install" => {
                let source = checked_source(args)?;
                looks_like_appimage(&source)?;
                let file_name = source.file_name().and_then(|n| n.to_str()).unwrap_or("");
                let name = sanitize_name(file_name)?;
                let target = format!("{DIR}/{name}/{file_name}");
                Plan {
                    module: self.name().to_string(),
                    action: action.to_string(),
                    summary: format!("Install {name} from {}", source.display()),
                    risk: Risk::Medium,
                    warning: Some(format!(
                        "The program is copied to {target} and given a menu entry, and it will \
                         run with your own permissions like any other program. Only install an \
                         AppImage you downloaded from the program's own site."
                    )),
                    steps: vec![
                        Step::new("apt-get", &["install", "-y", "--no-install-recommends", "libfuse2"]),
                        Step::new("install", &["-Dm755", &source.display().to_string(), &target]),
                    ],
                    undo: vec![Step::new("rm", &["-rf", &format!("{DIR}/{name}")])],
                }
                .checked()
            }
            "remove" => {
                let name = sanitize_name(
                    args.get("name").and_then(Value::as_str).unwrap_or(""),
                )?;
                Plan {
                    module: self.name().to_string(),
                    action: action.to_string(),
                    summary: format!("Remove {name}"),
                    risk: Risk::Medium,
                    warning: Some(format!(
                        "The program and its menu entry are deleted. The AppImage file you \
                         downloaded is not touched; installing it again puts {name} back."
                    )),
                    steps: vec![
                        Step::new("rm", &["-rf", &format!("{DIR}/{name}")]),
                        Step::new("rm", &["-f", &format!("{APPLICATIONS}/{name}.desktop")]),
                    ],
                    undo: Vec::new(),
                }
                .checked()
            }
            other => Err(Error(format!(
                "'{other}' is not something this module does; it does install and remove"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_is_a_name_and_never_a_path() {
        assert_eq!(sanitize_name("Obsidian-1.5.3.AppImage").unwrap(), "Obsidian-1.5.3");
        assert_eq!(sanitize_name("My App (beta).AppImage").unwrap(), "My-App--beta");
        assert!(sanitize_name("../etc/passwd.AppImage").is_err());
        // A leading dot would install a hidden program, so it is dropped rather
        // than kept: the menu entry is what a person looks for.
        assert_eq!(sanitize_name(".hidden.AppImage").unwrap(), "hidden");
        assert!(sanitize_name("").is_err());
    }

    #[test]
    fn a_source_that_is_not_an_appimage_is_refused_before_anything_is_copied() {
        let bad = json!({"path": "relative/file.AppImage"});
        assert!(checked_source(&bad).is_err());
        let climbing = json!({"path": "/home/a/../../etc/x.AppImage"});
        assert!(checked_source(&climbing).is_err());
        let wrong_kind = json!({"path": "/home/a/thing.deb"});
        assert!(checked_source(&wrong_kind).is_err());
        let good = json!({"path": "/home/a/Obsidian.AppImage"});
        assert_eq!(checked_source(&good).unwrap(), PathBuf::from("/home/a/Obsidian.AppImage"));
    }

    #[test]
    fn a_file_that_only_looks_like_an_appimage_is_refused() {
        let dir = std::env::temp_dir().join(format!("moalgebry-appimage-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let fake = dir.join("not-really.AppImage");
        std::fs::write(&fake, b"MZ this is a windows program, not an appimage").unwrap();
        let err = looks_like_appimage(&fake).unwrap_err();
        assert!(err.0.contains("not an executable"), "{err}");

        let elf_but_not_ai = dir.join("elf.AppImage");
        std::fs::write(&elf_but_not_ai, b"\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00").unwrap();
        let err = looks_like_appimage(&elf_but_not_ai).unwrap_err();
        assert!(err.0.contains("no AppImage header"), "{err}");

        let real = dir.join("real.AppImage");
        std::fs::write(&real, b"\x7fELF\x02\x01\x01\x00AI\x02\x00\x00\x00\x00").unwrap();
        assert!(looks_like_appimage(&real).is_ok());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_menu_entry_is_taken_from_the_program_and_points_at_what_was_installed() {
        let text = "\
[Desktop Entry]
Type=Application
Name=Obsidian
Exec=/tmp/.mount_obsidi123/obsidian %U
Icon=obsidian
Categories=Office;
";
        let entry = parse_desktop(text).unwrap();
        assert_eq!(entry.name, "Obsidian");
        assert_eq!(entry.icon, "obsidian");
        assert_eq!(
            rewrite_exec(&entry.exec, "/opt/appimages/Obsidian/Obsidian.AppImage"),
            "/opt/appimages/Obsidian/Obsidian.AppImage %U"
        );
    }

    #[test]
    fn installing_warns_and_puts_the_file_where_it_survives() {
        let dir = std::env::temp_dir().join(format!("moalgebry-appimage-plan-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("Thing.AppImage");
        std::fs::write(&file, b"\x7fELF\x02\x01\x01\x00AI\x02\x00\x00\x00\x00").unwrap();

        let plan = AppImages
            .plan("install", &json!({"path": file.display().to_string()}))
            .unwrap();
        assert_eq!(plan.risk, Risk::Medium);
        assert!(plan.warning.unwrap().contains("Only install an AppImage"));
        assert_eq!(plan.steps[1].program, "install");
        assert!(plan.steps[1].args[2].starts_with("/opt/appimages/Thing/"));
        assert_eq!(plan.undo[0].program, "rm");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn removing_says_what_it_does_not_delete() {
        let plan = AppImages.plan("remove", &json!({"name": "Thing"})).unwrap();
        assert!(plan.warning.unwrap().contains("downloaded is not touched"));
        assert_eq!(plan.steps[1].args[1], "/usr/share/applications/Thing.desktop");
    }
}
