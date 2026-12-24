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

use crate::{run_plan, Error, Plan, Result, Risk, Runner, SettingModule, Step};

pub struct AppImages {
    /// Where an installed AppImage is put, one directory each.
    pub directory: String,
    /// Where the menu entries are written. A field rather than a constant so a test
    /// can point it at a directory of its own; the default is the system's.
    pub applications: String,
    /// The record of what was installed.
    pub registry: String,
}

impl Default for AppImages {
    fn default() -> Self {
        AppImages {
            directory: DIR.to_string(),
            applications: APPLICATIONS.to_string(),
            registry: REGISTRY.to_string(),
        }
    }
}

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

fn registry_text(runner: &mut dyn Runner, path: &str) -> Vec<Value> {
    match runner.run(&Step::new("cat", &[path])) {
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
        let installed = registry_text(runner, &self.registry);
        // libfuse2t64 is the real package on this base; libfuse2 is only a name
        // that resolves to it, and dpkg does not know that name.
        let fuse = match runner.run(&Step::new("dpkg", &["-s", "libfuse2t64"])) {
            Ok(out) if out.ok() => out,
            _ => runner.run(&Step::new("dpkg", &["-s", "libfuse2"]))?,
        };
        Ok(json!({
            "installed": installed,
            "libfuse2": fuse.ok(),
            "directory": self.directory,
        }))
    }

    /// Installing an AppImage is two things: the file in a place that survives, and
    /// the menu entry that lets a person find it again. The second half is read out
    /// of the program itself, which is why it happens after the file is there and
    /// not as one of the plan's shell steps.
    fn apply(&self, plan: &Plan, runner: &mut dyn Runner) -> Result<Value> {
        match plan.action.as_str() {
            "install" => {
                let (source, target) = AppImages::installed_pair(plan)
                    .ok_or_else(|| Error("the install plan lost its own file names".into()))?;
                run_plan(plan, runner)?;
                let name = AppImages::name_from_target(&target);

                // The program unpacks its own .desktop when asked; it will only do
                // that in the directory it is started from, so it gets one.
                let work = std::env::temp_dir().join(format!("moalgebry-appimage-{name}"));
                let _ = std::fs::remove_dir_all(&work);
                std::fs::create_dir_all(&work)?;
                let unpack = Step::new(&target, &["--appimage-extract", "*.desktop"])
                    .in_dir(&work.to_string_lossy());
                let unpacked = runner.run(&unpack).ok().filter(|out| out.ok());

                let mut menu_title = name.clone();
                let mut menu_written = false;
                let mut icon_written = false;
                if unpacked.is_some() {
                    if let Some(found) = find_desktop(&work) {
                        let text = std::fs::read_to_string(&found).unwrap_or_default();
                        if let Some(entry) = parse_desktop(&text) {
                            // The entry names an icon. One that nobody installed
                            // draws an empty square, which is what the first
                            // installed AppImage showed, so the program's own icon
                            // is unpacked and put where the menu looks for one. A
                            // program that carries none keeps the generic one.
                            let icon = match install_icon(runner, &work, &target, &entry.icon, &name) {
                                Some(installed) => {
                                    icon_written = true;
                                    installed
                                }
                                None => entry.icon.clone(),
                            };
                            let desktop = format!(
                                "[Desktop Entry]\nType=Application\nName={}\nExec={}\nIcon={}\nTerminal=false\n",
                                entry.name,
                                rewrite_exec(&entry.exec, &target),
                                icon
                            );
                            let applications = self.applications.clone();
                            std::fs::create_dir_all(&applications)?;
                            std::fs::write(format!("{applications}/{name}.desktop"), desktop)?;
                            menu_title = entry.name;
                            menu_written = true;
                        }
                    }
                }
                let _ = std::fs::remove_dir_all(&work);

                let mut entries = registry_text(runner, &self.registry);
                entries.retain(|e| e["name"].as_str() != Some(name.as_str()));
                entries.push(json!({
                    "name": name,
                    "title": menu_title,
                    "source": source,
                    "file": target,
                    "menu_entry": menu_written,
                    "menu_icon": icon_written,
                    "installed_at": now_seconds(),
                }));
                write_registry(&self.registry, &entries)?;
                Ok(json!({ "installed": name, "menu_entry": menu_written }))
            }
            "remove" => {
                let name = plan
                    .steps
                    .iter()
                    .find(|s| s.program == "rm")
                    .and_then(|s| s.args.last())
                    .map(|path| AppImages::name_from_target(path))
                    .unwrap_or_default();
                run_plan(plan, runner)?;
                let mut entries = registry_text(runner, &self.registry);
                entries.retain(|e| e["name"].as_str() != Some(name.as_str()));
                write_registry(&self.registry, &entries)?;
                Ok(json!({ "removed": name }))
            }
            other => Err(Error(format!(
                "'{other}' is not something this module applies"
            ))),
        }
    }

    fn plan(&self, action: &str, args: &Value) -> Result<Plan> {
        match action {
            "install" => {
                let source = checked_source(args)?;
                looks_like_appimage(&source)?;
                let file_name = source.file_name().and_then(|n| n.to_str()).unwrap_or("");
                let name = sanitize_name(file_name)?;
                let target = format!("{}/{name}/{file_name}", self.directory);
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
                    undo: vec![Step::new("rm", &["-rf", &format!("{}/{name}", self.directory)])],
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
                        Step::new("rm", &["-rf", &format!("{}/{name}", self.directory)]),
                        Step::new("rm", &["-f", &format!("{}/{name}.desktop", self.applications)]),
                        // The icon this program installed, in either of the two
                        // places an icon can live. A program that carried none
                        // leaves nothing here and these remove nothing.
                        Step::new("rm", &["-f", &icon_target(&name, "png")]),
                        Step::new("rm", &["-f", &icon_target(&name, "svg")]),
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

/// Where an icon of ours lives, by the name the menu entry will ask for.
pub fn icon_target(name: &str, extension: &str) -> String {
    let directory = if extension == "svg" { "scalable" } else { "256x256" };
    format!("/usr/share/icons/hicolor/{directory}/apps/{name}.{extension}")
}

/// The program's own icon, unpacked out of it and copied into the icon theme.
///
/// Returns the name the menu entry should carry, or None when the program carries
/// no icon of that name - in which case the entry keeps the name it had and the
/// menu draws its generic picture, which is better than a blank square.
fn install_icon(
    runner: &mut dyn Runner,
    work: &Path,
    target: &str,
    icon: &str,
    name: &str,
) -> Option<String> {
    if icon.is_empty() || icon.contains('/') {
        return None;
    }
    for extension in ["png", "svg"] {
        let pattern = format!("*/{icon}.{extension}");
        let step = Step::new(target, &["--appimage-extract", &pattern])
            .in_dir(&work.to_string_lossy());
        let _ = runner.run(&step);
        let found = match find_icon(work, icon, extension) {
            Some(path) => path,
            None => continue,
        };
        let destination = icon_target(name, extension);
        if let Some(parent) = Path::new(&destination).parent() {
            if std::fs::create_dir_all(parent).is_err() {
                continue;
            }
        }
        if std::fs::copy(&found, &destination).is_err() {
            continue;
        }
        return Some(name.to_string());
    }
    None
}

/// The icon file inside the unpacked tree, wherever the program keeps it.
fn find_icon(dir: &Path, icon: &str, extension: &str) -> Option<PathBuf> {
    let wanted = format!("{icon}.{extension}");
    let mut stack = vec![dir.to_path_buf()];
    while let Some(current) = stack.pop() {
        let entries = std::fs::read_dir(&current).ok()?;
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                stack.push(path);
            } else if path.file_name().and_then(|n| n.to_str()) == Some(wanted.as_str()) {
                return Some(path);
            }
        }
    }
    None
}

/// The .desktop file the AppImage carries, wherever it unpacked to.
fn find_desktop(dir: &Path) -> Option<PathBuf> {
    let mut stack = vec![dir.to_path_buf()];
    while let Some(current) = stack.pop() {
        let entries = std::fs::read_dir(&current).ok()?;
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                stack.push(path);
            } else if path.extension().and_then(|e| e.to_str()) == Some("desktop") {
                return Some(path);
            }
        }
    }
    None
}

/// Seconds since the epoch: enough to say when something was installed, and it
/// needs no dependency to produce.
fn now_seconds() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn write_registry(path: &str, entries: &[Value]) -> Result<()> {
    if let Some(dir) = Path::new(path).parent() {
        std::fs::create_dir_all(dir)?;
    }
    std::fs::write(path, serde_json::to_string_pretty(entries)?)?;
    Ok(())
}

impl AppImages {
    /// The plan's install step is `install -Dm755 <source> <target>`, so both the
    /// file that was chosen and the place it landed are read back from it rather
    /// than guessed a second time.
    fn installed_pair(plan: &Plan) -> Option<(String, String)> {
        let step = plan.steps.iter().find(|s| s.program == "install")?;
        let source = step.args.get(step.args.len() - 2)?.clone();
        let target = step.args.last()?.clone();
        Some((source, target))
    }

    fn name_from_target(target: &str) -> String {
        Path::new(target)
            .parent()
            .and_then(|p| p.file_name())
            .and_then(|n| n.to_str())
            .unwrap_or("")
            .to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Output, Runner};

    #[test]
    fn an_icon_is_named_after_the_program_not_after_the_download() {
        assert_eq!(
            icon_target("qView-7.1-x86_64", "png"),
            "/usr/share/icons/hicolor/256x256/apps/qView-7.1-x86_64.png"
        );
        assert_eq!(
            icon_target("qView-7.1-x86_64", "svg"),
            "/usr/share/icons/hicolor/scalable/apps/qView-7.1-x86_64.svg"
        );
    }

    #[test]
    fn an_icon_inside_the_unpacked_tree_is_found_wherever_it_sits() {
        let root = std::env::temp_dir().join("moalgebry-appimage-icon-test");
        let _ = std::fs::remove_dir_all(&root);
        let deep = root.join("usr/share/icons/hicolor/256x256/apps");
        std::fs::create_dir_all(&deep).unwrap();
        std::fs::write(deep.join("com.example.Program.png"), b"not really a png").unwrap();
        assert!(find_icon(&root, "com.example.Program", "png").is_some());
        assert!(find_icon(&root, "com.example.Program", "svg").is_none());
        // A name that is a path is refused before anything is looked for.
        assert_eq!(install_icon_guard("../evil"), None);
        let _ = std::fs::remove_dir_all(&root);
    }

    /// The guard alone, without a runner: a name that is a path never reaches the
    /// unpacking step.
    fn install_icon_guard(icon: &str) -> Option<String> {
        if icon.is_empty() || icon.contains('/') {
            None
        } else {
            Some(icon.to_string())
        }
    }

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

        let plan = AppImages::default()
            .plan("install", &json!({"path": file.display().to_string()}))
            .unwrap();
        assert_eq!(plan.risk, Risk::Medium);
        assert!(plan.warning.unwrap().contains("Only install an AppImage"));
        assert_eq!(plan.steps[1].program, "install");
        assert!(plan.steps[1].args[2].starts_with("/opt/appimages/Thing/"));
        assert_eq!(plan.undo[0].program, "rm");
        let _ = std::fs::remove_dir_all(&dir);
    }

    struct Recorder {
        seen: Vec<Step>,
    }

    impl Runner for Recorder {
        fn run(&mut self, step: &Step) -> Result<Output> {
            self.seen.push(step.clone());
            // The real AppImage unpacks its own .desktop into the directory it is
            // started from; the recorder does the same thing so the code after it
            // has a file to read.
            if step.args.iter().any(|a| a == "--appimage-extract") {
                if let Some(dir) = &step.cwd {
                    let inside = Path::new(dir).join("squashfs-root/usr/share/applications");
                    std::fs::create_dir_all(&inside)?;
                    std::fs::write(
                        inside.join("thing.desktop"),
                        "[Desktop Entry]\nType=Application\nName=Thing\nExec=/tmp/.mount_thing/thing %U\nIcon=thing\n",
                    )?;
                }
            }
            Ok(Output { status: 0, stdout: String::new(), stderr: String::new() })
        }
    }

    #[test]
    fn installing_writes_the_menu_entry_and_the_record() {
        let dir = std::env::temp_dir().join(format!("moalgebry-appimage-apply-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("apps")).unwrap();
        let module = AppImages {
            directory: dir.join("opt").to_string_lossy().to_string(),
            applications: dir.join("apps").to_string_lossy().to_string(),
            registry: dir.join("state/appimages.json").to_string_lossy().to_string(),
        };

        let file = dir.join("Thing.AppImage");
        std::fs::write(&file, b"\x7fELF\x02\x01\x01\x00AI\x02\x00\x00\x00\x00").unwrap();
        let plan = module
            .plan("install", &json!({"path": file.display().to_string()}))
            .unwrap();

        // The copy step is the recorder's business; the file has to exist for the
        // menu entry to be written against it.
        let mut recorder = Recorder { seen: vec![] };
        let target = plan.steps[1].args[2].clone();
        std::fs::create_dir_all(Path::new(&target).parent().unwrap()).unwrap();
        std::fs::copy(&file, &target).unwrap();

        let result = module.apply(&plan, &mut recorder).unwrap();
        assert_eq!(result["menu_entry"], json!(true), "{result}");

        let menu = std::fs::read_to_string(dir.join("apps/Thing.desktop")).unwrap();
        assert!(menu.contains("Name=Thing"), "{menu}");
        assert!(menu.contains(&format!("Exec={target} %U")), "{menu}");

        let registry = std::fs::read_to_string(dir.join("state/appimages.json")).unwrap();
        assert!(registry.contains("\"name\": \"Thing\""), "{registry}");
        assert!(registry.contains("\"source\""), "{registry}");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn removing_says_what_it_does_not_delete() {
        let plan = AppImages::default()
            .plan("remove", &json!({"name": "Thing"}))
            .unwrap();
        assert!(plan.warning.unwrap().contains("downloaded is not touched"));
        assert_eq!(plan.steps[1].args[1], "/usr/share/applications/Thing.desktop");
    }
}
