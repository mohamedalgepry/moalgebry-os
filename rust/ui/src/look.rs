//! What a look is, and how one is applied.
//!
//! Every setting here is a per-user setting, so applying a look changes the
//! person's session and leaves the image's own defaults alone. Applying a look
//! is one operation, not four: icon theme, colour scheme, and which shell
//! extensions draw the desktop all move together, because a look that changed
//! only the icons would leave a Windows-shaped icon set on a desktop that does
//! not match it.

use std::fs;
use std::path::Path;

use gtk::gio;
use gtk::gio::prelude::*;

pub const SHELL_SCHEMA: &str = "org.gnome.shell";
pub const INTERFACE_SCHEMA: &str = "org.gnome.desktop.interface";
pub const DOCK_SCHEMA: &str = "org.gnome.shell.extensions.dash-to-dock";
pub const DASH_TO_PANEL_SCHEMA: &str = "org.gnome.shell.extensions.dash-to-panel";
pub const ARCMENU_SCHEMA: &str = "org.gnome.shell.extensions.arcmenu";

pub const DASH_TO_PANEL: &str = "dash-to-panel@jderose9.github.com";
pub const ARCMENU: &str = "arcmenu@arcmenu.com";
pub const DOCK: &str = "ubuntu-dock@ubuntu.com";
pub const DASH_TO_DOCK: &str = "dash-to-dock@micxgx.gmail.com";
pub const USER_THEME: &str = "user-theme@gnome-shell-extensions.gcampax.github.com";
pub const USER_THEME_SCHEMA: &str = "org.gnome.shell.extensions.user-theme";

/// The Windows-shaped panel, with its taskbar centred.
///
/// The outer object is not decoration: dash-to-panel keeps one entry per monitor and
/// looks the list up by monitor id (`settings[monitorId]` in its own panelSettings.js).
/// A bare array parses, and then `["0"]` answers with its first element - the hidden
/// show-apps button - instead of a list of positions, so the panel draws an empty bar
/// and never recovers. This is the same string the image ships in
/// mods/95-startmenu/install.sh, and the one a person's own session starts with.
pub const PANEL_CENTRED: &str = concat!(
    r#"{"0":["#,
    r#"{"element":"showAppsButton","visible":false,"position":"stackedTL"},"#,
    r#"{"element":"activitiesButton","visible":false,"position":"stackedTL"},"#,
    r#"{"element":"leftBox","visible":true,"position":"stackedTL"},"#,
    r#"{"element":"centerBox","visible":true,"position":"centerMonitor"},"#,
    r#"{"element":"taskbar","visible":true,"position":"centerMonitor"},"#,
    r#"{"element":"rightBox","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"dateMenu","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"systemMenu","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"desktopButton","visible":true,"position":"stackedBR"}]}"#
);

/// The same panel with everything on the left, as the older idiom has it.
pub const PANEL_LEFT: &str = concat!(
    r#"{"0":["#,
    r#"{"element":"showAppsButton","visible":false,"position":"stackedTL"},"#,
    r#"{"element":"activitiesButton","visible":false,"position":"stackedTL"},"#,
    r#"{"element":"leftBox","visible":true,"position":"stackedTL"},"#,
    r#"{"element":"centerBox","visible":true,"position":"stackedTL"},"#,
    r#"{"element":"taskbar","visible":true,"position":"stackedTL"},"#,
    r#"{"element":"rightBox","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"dateMenu","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"systemMenu","visible":true,"position":"stackedBR"},"#,
    r#"{"element":"desktopButton","visible":true,"position":"stackedBR"}]}"#
);

pub struct Look {
    pub id: &'static str,
    pub name_en: &'static str,
    pub name_ar: &'static str,
    pub icons: &'static str,
    /// The GTK theme that shapes windows and buttons.
    pub gtk: &'static str,
    /// The GNOME Shell theme, empty when the shell keeps its own.
    pub shell_theme: &'static str,
    pub panel: &'static str,
    pub menu_position: &'static str,
    pub menu_layout: &'static str,
    /// Whether the Start menu keeps our palette, or the look's theme draws it.
    pub menu_style: &'static str,
    pub scheme: &'static str,
    pub shell: &'static str,
}

pub const LOOKS: &[Look] = &[
    Look {
        id: "ours",
        // The same name in both languages, and the same name the icon set and
        // the GTK theme carry, so the list reads as one product next to the
        // looks that are named after someone else's desktop.
        name_en: "Moalgebry",
        name_ar: "Moalgebry",
        icons: "Moalgebry-Clear",
        gtk: "Moalgebry",
        shell_theme: "",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "moalgebry",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "panel",
    },
    Look {
        id: "win11",
        name_en: "Windows 11 style",
        name_ar: "نمط ويندوز 11",
        icons: "Moalgebry-Win11",
        gtk: "Moalgebry",
        shell_theme: "",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "moalgebry",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "panel",
    },
    Look {
        id: "win10",
        name_en: "Windows 10 style",
        name_ar: "نمط ويندوز 10",
        icons: "Moalgebry-Win10",
        gtk: "Moalgebry",
        shell_theme: "",
        panel: PANEL_LEFT,
        menu_position: "Left",
        menu_style: "moalgebry",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "panel",
    },
    Look {
        id: "mac",
        name_en: "Mac",
        name_ar: "الماك",
        // Our own rounded set, drawn by ci/build-icon-themes.py: a squircle tile
        // with our glyphs, nothing taken from Apple.
        icons: "Moalgebry-Mac",
        // WhiteSur shapes the windows, the buttons and the shell. It is MIT
        // licensed and its licence travels in the package.
        gtk: "WhiteSur-Dark",
        shell_theme: "WhiteSur-Dark",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "theme",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "dock",
    },
    Look {
        id: "win11-theme",
        name_en: "Windows 11 with its theme",
        name_ar: "ويندوز ١١ بثيمه",
        // The Win11 GTK theme shapes the windows; the icons stay ours. This is an
        // addition to the look above, not a replacement: that one is our own
        // drawing of the same desktop.
        icons: "Moalgebry-Win11",
        // The packages install the theme under its variant names: there is no
        // plain "Win11" directory, so asking for one left the windows unstyled.
        gtk: "Win11-Dark",
        shell_theme: "Win11-Dark",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "theme",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "panel",
    },
    Look {
        id: "fluent",
        name_en: "Fluent",
        name_ar: "فلونت",
        icons: "Moalgebry-Win11",
        gtk: "Fluent-Dark",
        shell_theme: "Fluent-Dark",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "theme",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "panel",
    },
    Look {
        id: "mac-simple",
        name_en: "Mac-like, plain GNOME",
        name_ar: "شبيه الماك، جنوم عادي",
        // GNOME as it comes, with a dock that holds what is running. This is the
        // look that only changes the desktop's shape, not its theme.
        icons: "Adwaita",
        gtk: "Adwaita",
        shell_theme: "",
        panel: PANEL_CENTRED,
        menu_position: "Center",
        menu_style: "theme",
        menu_layout: "redmond",
        scheme: "prefer-dark",
        shell: "dock",
    },
];

pub fn by_id(id: &str) -> Option<&'static Look> {
    LOOKS.iter().find(|look| look.id == id)
}

/// The looks whose icon set is installed. A row can never appear with nothing
/// behind it.
pub fn available() -> Vec<&'static Look> {
    LOOKS
        .iter()
        .filter(|look| Path::new("/usr/share/icons").join(look.icons).is_dir())
        .collect()
}

/// Where the shell keeps its extensions, each with its own schema directory.
const EXTENSION_DIRS: [&str; 2] = [
    "/usr/share/gnome-shell/extensions",
    "/usr/local/share/gnome-shell/extensions",
];

/// A schema that ships inside a shell extension's own directory.
///
/// A shell extension carries its schema next to its JavaScript and compiles it there,
/// which is not a place Gio looks: dash-to-panel's package installs its schema under
/// the extension and never into /usr/share/glib-2.0/schemas. So a plain lookup
/// answers "not installed" while the extension itself has been reading that same
/// schema all along - which is what made every panel setting here fail, silently, on
/// every machine: the bar never followed the finish.
fn extension_schema(schema: &str) -> Option<gio::SettingsSchema> {
    for base in EXTENSION_DIRS {
        let entries = match fs::read_dir(base) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let schemas = entry.path().join("schemas");
            if !schemas.is_dir() {
                continue;
            }
            let source = match gio::SettingsSchemaSource::from_directory(&schemas, None, true) {
                Ok(source) => source,
                Err(_) => continue,
            };
            if let Some(found) = source.lookup(schema, true) {
                return Some(found);
            }
        }
    }
    None
}

fn settings(schema: &str) -> Result<gio::Settings, String> {
    let source = gio::SettingsSchemaSource::default()
        .ok_or_else(|| "no settings schemas on this system".to_string())?;
    let schema = source
        .lookup(schema, true)
        .or_else(|| extension_schema(schema))
        .ok_or_else(|| format!("{schema} is not installed"))?;
    Ok(gio::Settings::new_full(&schema, None::<&gio::SettingsBackend>, None))
}

/// Flush what was written to the backend.
///
/// A settings write is queued and handed to the backend when the main loop runs. The
/// window has a main loop, so its writes land. A program that sets a value and exits at
/// once - the command line here - would otherwise drop them, and every reader outside
/// that process would still see the old value: which is exactly what the theme run
/// caught, the program reporting the bar glass while the bar on screen never moved.
pub fn flush(_schemas: &[&str]) {
    // The queued write is dispatched by a source on the default main context, so the
    // context is run until nothing is left to do. Twice, with a pause between: the
    // backend takes the value on the first pass and the file is written behind it.
    let context = gtk::glib::MainContext::default();
    for round in 0..2 {
        for _ in 0..500 {
            if !context.pending() {
                break;
            }
            context.iteration(false);
        }
        if round == 0 {
            std::thread::sleep(std::time::Duration::from_millis(150));
        }
    }
}

fn set(schema: &str, key: &str, value: &str) -> Result<(), String> {
    let settings = settings(schema)?;
    settings
        .set_string(key, value)
        .map_err(|error| format!("{schema} {key}: {error}"))
}

fn set_strv(schema: &str, key: &str, value: &[&str]) -> Result<(), String> {
    let settings = settings(schema)?;
    settings
        .set_strv(key, value)
        .map_err(|error| format!("{schema} {key}: {error}"))
}

/// Turn extensions on and off, leaving every other one exactly as it was.
fn set_extensions(enable: &[&str], disable: &[&str]) -> Result<(), String> {
    let settings = settings(SHELL_SCHEMA)?;
    let mut names: Vec<String> = settings
        .strv("enabled-extensions")
        .iter()
        .map(|name| name.to_string())
        .filter(|name| !disable.contains(&name.as_str()))
        .collect();
    for name in enable {
        if !names.iter().any(|existing| existing == name) {
            names.push((*name).to_string());
        }
    }
    let borrowed: Vec<&str> = names.iter().map(String::as_str).collect();
    set_strv(SHELL_SCHEMA, "enabled-extensions", &borrowed)
}

fn favourites_file() -> std::path::PathBuf {
    gtk::glib::user_config_dir().join("moalgebry-favourites")
}

/// Keep the pinned applications before the dock look empties them, so the panel
/// looks can put them back. A file rather than a schema: this is a note to
/// ourselves, not a setting.
fn remember_favourites() -> Result<(), String> {
    let path = favourites_file();
    if path.exists() {
        return Ok(());
    }
    let settings = settings(SHELL_SCHEMA)?;
    let text = settings
        .strv("favorite-apps")
        .iter()
        .map(|item| item.to_string())
        .collect::<Vec<String>>()
        .join("\n");
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|error| error.to_string())?;
    }
    fs::write(&path, text).map_err(|error| error.to_string())
}

fn restore_favourites() -> Result<(), String> {
    let path = favourites_file();
    if !path.exists() {
        return Ok(());
    }
    let text = fs::read_to_string(&path).map_err(|error| error.to_string())?;
    let favourites: Vec<&str> = text.lines().filter(|line| !line.is_empty()).collect();
    set_strv(SHELL_SCHEMA, "favorite-apps", &favourites)?;
    let _ = fs::remove_file(&path);
    Ok(())
}


/// Which desktop shape the session is running: "dock" when GNOME's own dock draws it,
/// "panel" when the Windows-shaped panel does. Read from the extension list, because
/// that is what decides it.
fn shell_shape() -> &'static str {
    let Ok(settings) = settings(SHELL_SCHEMA) else {
        return "panel";
    };
    let names = settings.strv("enabled-extensions");
    let enabled = |name: &str| names.iter().any(|item| item == name);
    if enabled(DASH_TO_DOCK) && !enabled(DASH_TO_PANEL) {
        "dock"
    } else {
        "panel"
    }
}

/// Point libadwaita at the look's own gtk-4.0, in the variant the colour scheme asks for.
///
/// Files and the settings app are libadwaita applications: they do not read the GTK
/// theme name, they read ~/.config/gtk-4.0. A look that set only the name left every
/// libadwaita window in Adwaita, so a Fluent desktop had Fluent windows everywhere
/// except the ones a person opens first.
///
/// The file is linked, not the directory. GTK4 reads one file from the user's own
/// directory - gtk.css - and gtk-dark.css is a theme-directory convention it does not
/// follow there, so linking the whole directory meant a person picked dark and every
/// libadwaita window stayed light: the colour scheme said dark and the windows did not.
/// The variant file is what gets linked now, and it is re-linked whenever the scheme
/// changes. Only a link this made is replaced; a file or directory that belongs to the
/// person is left alone.
fn link_libadwaita(gtk_theme: &str, dark: bool) -> Result<(), String> {
    let source_dir = Path::new("/usr/share/themes").join(gtk_theme).join("gtk-4.0");
    let source = source_dir.join(if dark { "gtk-dark.css" } else { "gtk.css" });
    let dir = gtk::glib::user_config_dir().join("gtk-4.0");
    let target = dir.join("gtk.css");
    // An older version linked the whole directory; that link is ours to remove.
    if let Ok(metadata) = fs::symlink_metadata(&dir) {
        if metadata.file_type().is_symlink() {
            fs::remove_file(&dir).map_err(|error| error.to_string())?;
        }
    }
    if !source.is_file() {
        return Ok(());
    }
    fs::create_dir_all(&dir).map_err(|error| error.to_string())?;
    match fs::symlink_metadata(&target) {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            fs::remove_file(&target).map_err(|error| error.to_string())?;
        }
        Ok(_) => return Ok(()),
        Err(_) => {}
    }
    std::os::unix::fs::symlink(&source, &target).map_err(|error| error.to_string())
}

/// Where a look chosen in the window waits for the next login.
///
/// A look is applied to the running session now. It used to be written here for the next
/// login, because a look applied to a running session emptied the bar of its applications
/// - and that turned out to be one wrong value, not a race: panel-element-positions was
/// written as a bare array where dash-to-panel reads an object keyed by monitor, so the
/// bar lost its elements and kept them lost (run 52673599756 shows the same call keeping a
/// full bar once the value was right). The window applies a look and falls back to this
/// file only when applying it fails, and then it says so.
pub fn pending_path() -> std::path::PathBuf {
    gtk::glib::user_config_dir()
        .join("moalgebry")
        .join("pending-look")
}

/// What a person is told when they choose a look, and it changed in front of them. One
/// pair of strings for the window and for the command line, so a look set from a terminal
/// says exactly what the row says.
pub const LOOK_CHANGED_EN: &str = "The look changes straight away, without logging out.";
pub const LOOK_CHANGED_AR: &str = "الشكل بيتغيّر على طول، من غير ما تسجّل خروج.";

/// What a person is told when the look could not be applied now and is waiting for the
/// next login. Only ever said when that is true.
pub const LOOK_PENDING_EN: &str =
    "The look could not be changed now, so it will be applied after you log out and back in.";
pub const LOOK_PENDING_AR: &str =
    "الشكل مش اتغيّر دلوقتي — هيتطبّق لما تسجّل خروج وتدخل تاني.";

/// Remember a look for the next login, changing nothing now.
pub fn write_pending(id: &str) -> Result<(), String> {
    if by_id(id).is_none() {
        return Err(format!("there is no look called {id}"));
    }
    let path = pending_path();
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|error| error.to_string())?;
    }
    // Written beside the file and renamed over it: a login that reads while this is being
    // written gets one whole name or the old one, never half of a name.
    let temporary = path.with_extension("writing");
    fs::write(&temporary, format!("{id}\n")).map_err(|error| error.to_string())?;
    fs::rename(&temporary, &path).map_err(|error| error.to_string())
}

/// The look waiting for this login, if one is waiting. Nothing is removed here.
pub fn pending() -> Option<String> {
    let text = fs::read_to_string(pending_path()).ok()?;
    let id = text.trim().to_string();
    if id.is_empty() { None } else { Some(id) }
}

/// Take the look waiting for this login. The file goes before the look is applied, so a
/// choice made today cannot come back over a later one, and a look that fails to apply is
/// reported once rather than retried on every login.
pub fn take_pending() -> Option<String> {
    let id = pending()?;
    let _ = fs::remove_file(pending_path());
    Some(id)
}

/// The look the session is showing, judged by the icon theme it uses.
pub fn current() -> Option<&'static Look> {
    let settings = settings(INTERFACE_SCHEMA).ok()?;
    let icons = settings.string("icon-theme");
    LOOKS.iter().find(|look| look.icons == icons)
}


/// The icon sets installed on this machine, in the order a person should see them:
/// our own first, then the plain ones.
pub fn icon_sets() -> Vec<(&'static str, &'static str)> {
    const KNOWN: &[(&str, &str)] = &[
        ("Moalgebry-Clear", "Moalgebry Clear"),
        ("Moalgebry-Fluent", "Moalgebry Fluent"),
        ("Moalgebry-Win11", "Moalgebry Windows 11"),
        ("Moalgebry-Win10", "Moalgebry Windows 10"),
        ("Moalgebry-Mac", "Moalgebry Mac"),
        // Installed since the 1.1.0 packages and never offered: the list is what the
        // appearance page shows, so a set that is on disk and not in this list is a
        // set nobody can pick.
        ("Moalgebry-Flat", "Moalgebry Flat"),
        ("Adwaita", "Adwaita"),
    ];
    KNOWN
        .iter()
        .copied()
        .filter(|(name, _)| Path::new("/usr/share/icons").join(name).is_dir())
        .collect()
}

pub fn icons() -> String {
    settings(INTERFACE_SCHEMA)
        .map(|settings| settings.string("icon-theme").to_string())
        .unwrap_or_default()
}

/// Set the icon theme alone, which the appearance page offers separately from the
/// look: a person may want one look's panel with another look's icons.
pub fn set_icons(name: &str) -> Result<(), String> {
    let known = icon_sets();
    if !known.iter().any(|(theme, _)| *theme == name) {
        return Err(format!("the icon set {name} is not installed"));
    }
    set(INTERFACE_SCHEMA, "icon-theme", name)
}

/// Where the panel sits, when a panel look is the one running.
pub fn panel_position() -> String {
    settings(DASH_TO_PANEL_SCHEMA)
        .map(|settings| settings.string("panel-position").to_string())
        .unwrap_or_else(|_| "BOTTOM".to_string())
}

pub fn set_panel_position(position: &str) -> Result<(), String> {
    match position {
        "TOP" | "BOTTOM" | "LEFT" | "RIGHT" => {
            set(DASH_TO_PANEL_SCHEMA, "panel-position", position)
        }
        other => Err(format!("there is no panel position called {other}")),
    }
}

/// The colour scheme on its own, which the appearance page offers next to the
/// look: a person may want the Windows-shaped panel in the light scheme.
pub fn scheme() -> String {
    settings(INTERFACE_SCHEMA)
        .map(|settings| settings.string("color-scheme").to_string())
        .unwrap_or_else(|_| "default".to_string())
}

pub fn set_scheme(scheme: &str) -> Result<(), String> {
    match scheme {
        "prefer-dark" | "prefer-light" | "default" => set(INTERFACE_SCHEMA, "color-scheme", scheme),
        other => Err(format!("there is no colour scheme called {other}")),
    }
}

/// The four finishes the theme package ships, as (id, English, Arabic).
///
/// The finish is not a look: it is the same desktop drawn on solid or translucent
/// surfaces, in the dark or the light scheme. The theme package carries a GTK3 and
/// GTK4 theme for each - Moalgebry and Moalgebry-Glass - so the finish is the theme
/// name plus the colour scheme, and nothing else has to be installed to offer it.
pub const FINISHES: &[(&str, &str, &str)] = &[
    ("solid-dark", "Solid, dark", "صلب غامق"),
    ("solid-light", "Solid, light", "صلب فاتح"),
    ("glass-dark", "Glass, dark", "زجاجي غامق"),
    ("glass-light", "Glass, light", "زجاجي فاتح"),
];

const GLASS_THEME: &str = "Moalgebry-Glass";
const SOLID_THEME: &str = "Moalgebry";

/// Which of the four finishes the session is showing, judged by the theme name and
/// the colour scheme, because those are what a finish actually is.
pub fn finish() -> String {
    let settings = match settings(INTERFACE_SCHEMA) {
        Ok(settings) => settings,
        Err(_) => return "solid-dark".to_string(),
    };
    let glass = settings.string("gtk-theme").contains("Glass");
    let light = settings.string("color-scheme") == "prefer-light";
    match (glass, light) {
        (true, true) => "glass-light",
        (true, false) => "glass-dark",
        (false, true) => "solid-light",
        (false, false) => "solid-dark",
    }
    .to_string()
}

/// Set one of the four finishes: the theme name for GTK3, the colour scheme, and
/// the libadwaita link, which is what makes Files and this window follow too.
pub fn set_finish(id: &str) -> Result<(), String> {
    let (glass, light) = match id {
        "solid-dark" => (false, false),
        "solid-light" => (false, true),
        "glass-dark" => (true, false),
        "glass-light" => (true, true),
        other => return Err(format!("there is no finish called {other}")),
    };
    let theme = if glass { GLASS_THEME } else { SOLID_THEME };
    if !Path::new("/usr/share/themes").join(theme).is_dir() {
        return Err(format!("the {theme} theme is not installed"));
    }
    set(INTERFACE_SCHEMA, "gtk-theme", theme)?;
    set(
        INTERFACE_SCHEMA,
        "color-scheme",
        if light { "prefer-light" } else { "prefer-dark" },
    )?;
    link_libadwaita(theme, !light)?;
    // The panel follows the same choice, and it is not the Shell stylesheet that
    // draws its surface: that file only rounds the taskbar's corners, and the bar's
    // colour is painted by dash-to-panel from its own opacity setting. So glass
    // means a translucent bar and solid means the bar the image shipped, set here
    // rather than by shipping a second stylesheet that would differ in nothing.
    if let Ok(panel) = settings(DASH_TO_PANEL_SCHEMA) {
        if let Err(error) = panel.set_boolean("trans-use-custom-opacity", glass) {
            eprintln!("{DASH_TO_PANEL_SCHEMA} trans-use-custom-opacity: {error}");
        }
        if glass {
            if let Err(error) = panel.set_double("trans-panel-opacity", 0.55) {
                eprintln!("{DASH_TO_PANEL_SCHEMA} trans-panel-opacity: {error}");
            }
        }
    }
    Ok(())
}

/// Whether the bar is actually translucent right now, asked of the same schema the
/// finish writes. A finish that set a key nobody can read back is not a finish, and
/// the theme run prints this next to every frame so a bar that never followed says so.
pub fn panel_glass() -> bool {
    settings(DASH_TO_PANEL_SCHEMA)
        .map(|settings| settings.boolean("trans-use-custom-opacity"))
        .unwrap_or(false)
}

/// Set the whole look. Returns the reason it failed, in words a person can act
/// on, rather than a silent no-op.
pub fn apply(id: &str) -> Result<&'static Look, String> {
    let look = by_id(id).ok_or_else(|| format!("there is no look called {id}"))?;
    // A look that brings its own theme (the Mac and the Fluent ones) keeps it. Our
    // own looks are drawn by the Moalgebry theme, and whether that theme is the
    // solid or the glass cut is the person's own choice on the same page: a look
    // that reset it to solid would undo the finish every time the look changed.
    let gtk = if look.gtk == SOLID_THEME && finish().starts_with("glass") {
        GLASS_THEME
    } else {
        look.gtk
    };
    set(INTERFACE_SCHEMA, "gtk-theme", gtk)?;
    link_libadwaita(gtk, finish().ends_with("dark"))?;
    // The colour scheme is the person's own choice, with its own control on the
    // same page. A look that wrote it would undo a light desktop every time the
    // look changed.
    // The shell's own theme, when the look brings one. The user-theme extension
    // has to be running for the shell to read the name.
    if !look.shell_theme.is_empty() {
        set_extensions(&[USER_THEME], &[])?;
        set(USER_THEME_SCHEMA, "name", look.shell_theme)?;
    }
    if look.shell == "dock" {
        // GNOME's own desktop: its top bar and its own application grid, with a
        // dock at the bottom carrying the applications that are running. The two
        // extensions that draw the Windows-shaped desktop are turned off, because
        // a look that left the other one's panel running would be two desktops at
        // once.
        //
        // Only when the desktop is not already a dock. Writing the extension list
        // again reloads the extensions, and a reloaded dash-to-panel came back with
        // an empty bar: run 52316791379 measured the panel at 0.05 of bright pixels
        // before the first look change and 0.005 after it, for the rest of the run.
        if shell_shape() != "dock" {
            set_extensions(&[DASH_TO_DOCK], &[DOCK, DASH_TO_PANEL, ARCMENU])?;
        }
        set(DOCK_SCHEMA, "dock-position", "BOTTOM")?;
        // Hidden until the pointer comes near it, which is the whole reason this
        // look carries the extension rather than the image's own dock.
        let dock = settings(DOCK_SCHEMA)?;
        dock.set_boolean("autohide", true)
            .map_err(|error| format!("{DOCK_SCHEMA} autohide: {error}"))?;
        dock.set_boolean("autohide-in-fullscreen", true)
            .map_err(|error| format!("{DOCK_SCHEMA} autohide-in-fullscreen: {error}"))?;
        // Running applications only: the pinned list belongs to the panel looks,
        // where it is drawn in the panel. It is remembered first and put back on
        // the way out.
        remember_favourites()?;
        set_strv(SHELL_SCHEMA, "favorite-apps", &[])?;
    } else {
        // Back to the Windows-shaped desktop, in the other direction: the dock goes
        // and the panel and menu come back, so switching either way leaves exactly
        // one desktop behind. As above, only when the shape actually changes: five of
        // the seven looks are this same panel, and reloading it between them emptied
        // the bar every time.
        // The pinned applications go back before anything is started, and on every panel
        // look rather than only when the shape changes: the dock look empties them, and a
        // restore that only ran on a shape change left them empty for every look after it
        // (run 52348452124 logged favourites=@as [] from the dock look onwards). The
        // restore does nothing when there is nothing to restore.
        restore_favourites()?;
        if shell_shape() != "panel" {
            set_extensions(&[DASH_TO_PANEL, ARCMENU], &[DOCK, DASH_TO_DOCK])?;
        }
        set(DASH_TO_PANEL_SCHEMA, "panel-position", "BOTTOM")?;
        set(DASH_TO_PANEL_SCHEMA, "panel-element-positions", look.panel)?;
        set(ARCMENU_SCHEMA, "position-in-panel", look.menu_position)?;
        set(ARCMENU_SCHEMA, "menu-layout", look.menu_layout)?;
        // The menu's colours follow the look, the same way the panel's do: our own
        // shapes keep our palette and a look that brings a theme lets that theme
        // draw the menu.
        let arcmenu = settings(ARCMENU_SCHEMA)?;
        arcmenu
            .set_boolean("override-menu-theme", look.menu_style == "moalgebry")
            .map_err(|error| format!("{ARCMENU_SCHEMA} override-menu-theme: {error}"))?;
        // The palette itself is the image's default and stays as it shipped; what
        // changes with the look is only whether the menu uses it.
    }
    // The icon theme goes last, and on its own.
    //
    // Written first, as it used to be, it reached the shell in the same burst as the
    // panel's own keys: dash-to-panel rebuilt the bar for those keys while the shell was
    // reloading the icon theme, and the bar came back with its applications unpainted.
    // The taskbar kept its place, the clock and the start button still drew, and
    // everything the shell takes from an icon theme stopped being painted - the
    // applications and the system indicator with them - until the session ended. Each of
    // the two writes is harmless alone: the icon theme on its own is what the icon-set
    // row writes on every change, and the panel keys on their own were written one at a
    // time on a measured-full bar. What was never harmless was the two together in one
    // burst. Run 52444613503 says so from both firmwares: the look that changed the icon
    // theme emptied the bar, and the look that left the icon theme alone kept it full.
    //
    // So the panel's writes are delivered and given a moment to settle before the icon
    // theme is written, and the icon theme is flushed on its own.
    flush(&[
        INTERFACE_SCHEMA,
        SHELL_SCHEMA,
        DASH_TO_PANEL_SCHEMA,
        ARCMENU_SCHEMA,
        DOCK_SCHEMA,
    ]);
    std::thread::sleep(std::time::Duration::from_millis(1500));
    set(INTERFACE_SCHEMA, "icon-theme", look.icons)?;
    flush(&[INTERFACE_SCHEMA]);
    Ok(look)
}
