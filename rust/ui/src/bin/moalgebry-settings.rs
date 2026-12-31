//! Settings for Moalgebry OS.
//!
//! A window in the shape GNOME's own settings have, so a person who has used that
//! one knows where to look. Every page changes the person's own session; nothing
//! here needs root except the few jobs that are handed to the privileged helper.

use std::process::ExitCode;

use libadwaita as adw;
use adw::prelude::*;

use moalgebry_settings::look;

const APP_ID: &str = "org.moalgebry.Settings";
/// When this process started. Set once at the top of main and read where the
/// window is presented, which is a different function: a run times the window from
/// this, so the number covers the import, the pages and the drawing.
static STARTED: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
/// Where the time before the window goes, filled in as the program reaches each
/// stage and printed once when the window is presented. Behind MOALGEBRY_DEBUG_TIMING
/// like the total, so a person's journal never carries it.
static STAGE_ENV: std::sync::OnceLock<f64> = std::sync::OnceLock::new();
static STAGE_GTK: std::sync::OnceLock<f64> = std::sync::OnceLock::new();
static STAGE_BUILT: std::sync::OnceLock<f64> = std::sync::OnceLock::new();
/// The page the window was asked to open on, from `--page N`. Taken out of the
/// arguments before the application parses them, and read where the window is built.
static OPEN_PAGE: std::sync::OnceLock<Option<usize>> = std::sync::OnceLock::new();

/// The timing lines are for a run, not for a person's journal.
fn timing() -> bool {
    std::env::var("MOALGEBRY_DEBUG_TIMING").as_deref() == Ok("1")
}

/// Seconds since this process started, at the moment this is first called.
fn mark(slot: &'static std::sync::OnceLock<f64>) -> f64 {
    *slot.get_or_init(|| {
        STARTED
            .get_or_init(std::time::Instant::now)
            .elapsed()
            .as_secs_f64()
    })
}
/// The privileged half, run through pkexec. Named here so a failure says which
/// program did not answer.
const HELPER: &str = "/usr/libexec/moalgebry-settings-helper";

/// Arabic when the session is in Arabic, English otherwise. The window follows
/// the session's direction on its own; this only picks the words.
fn arabic() -> bool {
    std::env::var("LANG")
        .or_else(|_| std::env::var("LC_ALL"))
        .map(|value| value.starts_with("ar"))
        .unwrap_or(false)
}

fn tr<'a>(english: &'a str, arabic_text: &'a str) -> &'a str {
    if arabic() {
        arabic_text
    } else {
        english
    }
}

/// A run of Latin text, or a number with a Latin unit, kept together so the
/// Arabic around it cannot push it out of place. Arabic reads right to left, and
/// a bare "1.0 GB" in the middle of a sentence is exactly what the bidi
/// algorithm reorders; the isolate marks say "this piece reads left to right".
fn ltr(text: &str) -> String {
    format!("\u{2066}{text}\u{2069}")
}

/// "3 updates waiting" in English, and the number a person would say in Arabic.
/// Arabic counts do not take one suffix for every number: one is singular, two
/// has its own word, three to ten take the plural, and eleven and up go back to
/// the singular.
fn updates_waiting(count: usize) -> String {
    if arabic() {
        match count {
            1 => "تحديث واحد مستني".to_string(),
            2 => "تحديثين مستنيين".to_string(),
            3..=10 => format!("{count} تحديثات مستنية"),
            _ => format!("{count} تحديث مستني"),
        }
    } else {
        format!("{count} update{} waiting", if count == 1 { "" } else { "s" })
    }
}

/// What a person reads when something fails.
///
/// The reason a page receives comes from the layer under it - the daemon, the
/// privileged helper, the bus - and those speak in the words of the system:
/// "Call failed: Connection timed out" is a sentence for a log, not for a window
/// in Arabic. The raw reason still goes to the log by the caller; what the page
/// shows is the plain sentence below.
fn said_plainly(reason: &str) -> String {
    if !arabic() {
        return reason.to_string();
    }
    let lower = reason.to_lowercase();
    if lower.contains("timed out") || lower.contains("timeout") || lower.contains("no route") {
        return "معرفناش نتصل بسيرفر التحديثات. اتأكد من النت وجرّب تاني.".to_string();
    }
    if lower.contains("connection") || lower.contains("network") || lower.contains("resolve") {
        return "الجهاز مش قادر يوصل بالسيرفر. اتأكد من النت وجرّب تاني.".to_string();
    }
    if lower.contains("not authorized") || lower.contains("permission") || lower.contains("polkit")
        || lower.contains("access denied")
    {
        return "محتاج صلاحية عشان يعمل ده.".to_string();
    }
    if lower.contains("not found") || lower.contains("no such") {
        return "الحاجة اللي بيدوّر عليها مش موجودة على الجهاز ده.".to_string();
    }
    if lower.contains("busy") || lower.contains("in use") {
        return "الحاجة مشغولة دلوقتي. جرّب تاني بعد شوية.".to_string();
    }
    "حصلت مشكلة ومقدرناش نكمّل. جرّب تاني.".to_string()
}

fn look_name(look: &look::Look) -> &'static str {
    if arabic() {
        look.name_ar
    } else {
        look.name_en
    }
}

fn appearance_page() -> adw::PreferencesPage {
    let page = adw::PreferencesPage::builder()
        .title(tr("Appearance", "المظهر"))
        .icon_name("preferences-desktop-theme-symbolic")
        .build();

    let group = adw::PreferencesGroup::builder()
        .title(tr("Desktop", "سطح المكتب"))
        .description(tr(
            "The whole desktop changes together: icons, panel and colour scheme.",
            "سطح المكتب كله بيتغيّر مع بعض: الأيقونات والبار ونظام الألوان.",
        ))
        .build();

    let looks = look::available();
    let names: Vec<&str> = looks.iter().map(|look| look_name(look)).collect();
    let ids: Vec<&'static str> = looks.iter().map(|look| look.id).collect();

    let row = adw::ComboRow::builder()
        .title(tr("Look", "الشكل"))
        .model(&gtk::StringList::new(&names))
        .build();
    if let Some(current) = look::current() {
        if let Some(index) = ids.iter().position(|id| *id == current.id) {
            row.set_selected(index as u32);
        }
    }
    let row_for_signal = row.clone();
    row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(id) = ids.get(index) {
            // The look changes now. It was written for the next login while a live apply
            // emptied the bar, and that fault was one wrong value in the panel's element
            // positions rather than the write itself: run 52673599756 kept a full bar
            // through the same call once the value was the shape dash-to-panel reads. So
            // the window applies it, and only a failure falls back to the login path -
            // and says so, rather than looking as if nothing happened.
            match look::apply(id) {
                Ok(_) => {
                    look::flush(&[
                        look::INTERFACE_SCHEMA,
                        look::USER_THEME_SCHEMA,
                        look::DASH_TO_PANEL_SCHEMA,
                        look::ARCMENU_SCHEMA,
                        look::DOCK_SCHEMA,
                        look::SHELL_SCHEMA,
                    ]);
                    row_for_signal.set_subtitle(tr(
                        look::LOOK_CHANGED_EN,
                        look::LOOK_CHANGED_AR,
                    ));
                }
                Err(reason) => {
                    eprintln!("moalgebry-settings: {reason}");
                    match look::write_pending(id) {
                        Ok(()) => row_for_signal.set_subtitle(tr(
                            look::LOOK_PENDING_EN,
                            look::LOOK_PENDING_AR,
                        )),
                        Err(second) => {
                            eprintln!("moalgebry-settings: {second}");
                            row_for_signal.set_subtitle(&said_plainly(&second));
                        }
                    }
                }
            }
        }
    });
    group.add(&row);

    let schemes = ["prefer-dark", "prefer-light", "default"];
    let scheme_names = [
        tr("Dark", "غامق"),
        tr("Light", "فاتح"),
        tr("Follow the system", "زي النظام"),
    ];
    let scheme_row = adw::ComboRow::builder()
        .title(tr("Colour scheme", "نظام الألوان"))
        .model(&gtk::StringList::new(&scheme_names))
        .build();
    if let Some(index) = schemes
        .iter()
        .position(|scheme| *scheme == look::scheme())
    {
        scheme_row.set_selected(index as u32);
    }
    let scheme_row_for_signal = scheme_row.clone();
    scheme_row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(scheme) = schemes.get(index) {
            if let Err(reason) = look::set_scheme(scheme) {
                eprintln!("moalgebry-settings: {reason}");
                scheme_row_for_signal.set_subtitle(&said_plainly(&reason));
            }
        }
    });
    group.add(&scheme_row);

    // The finish: the same desktop on solid or glass surfaces, dark or light. It is
    // the theme name plus the colour scheme - the theme package carries a Moalgebry
    // and a Moalgebry-Glass theme for GTK3 and for libadwaita - so this row writes
    // both, and the scheme row above stays as the quick way to change only the mode.
    let finish_ids: Vec<&'static str> = look::FINISHES.iter().map(|(id, _, _)| *id).collect();
    let finish_names: Vec<&str> = look::FINISHES
        .iter()
        .map(|(_, english, arabic)| tr(english, arabic))
        .collect();
    let finish_row = adw::ComboRow::builder()
        .title(tr("Finish", "نوع الشكل"))
        .model(&gtk::StringList::new(&finish_names))
        .build();
    if let Some(index) = finish_ids.iter().position(|id| *id == look::finish()) {
        finish_row.set_selected(index as u32);
    }
    let finish_row_for_signal = finish_row.clone();
    finish_row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(id) = finish_ids.get(index) {
            if let Err(reason) = look::set_finish(id) {
                eprintln!("moalgebry-settings: {reason}");
                finish_row_for_signal.set_subtitle(&said_plainly(&reason));
            } else {
                finish_row_for_signal.set_subtitle("");
            }
        }
    });
    group.add(&finish_row);

    let icons = look::icon_sets();
    let icon_names: Vec<&str> = icons.iter().map(|(_, label)| *label).collect();
    let icon_ids: Vec<&str> = icons.iter().map(|(name, _)| *name).collect();
    let icons_row = adw::ComboRow::builder()
        .title(tr("Icons", "الأيقونات"))
        .model(&gtk::StringList::new(&icon_names))
        .build();
    let current_icons = look::icons();
    if let Some(index) = icon_ids.iter().position(|name| *name == current_icons) {
        icons_row.set_selected(index as u32);
    }
    let icons_row_for_signal = icons_row.clone();
    icons_row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(name) = icon_ids.get(index) {
            if let Err(reason) = look::set_icons(name) {
                eprintln!("moalgebry-settings: {reason}");
                icons_row_for_signal.set_subtitle(&said_plainly(&reason));
            } else {
                icons_row_for_signal.set_subtitle("");
            }
        }
    });
    group.add(&icons_row);

    // Where the panel sits. It only means anything while a panel look is running,
    // and it is written to the panel's own setting so the two cannot drift.
    let positions = ["BOTTOM", "TOP", "LEFT", "RIGHT"];
    let position_names = [
        tr("Bottom", "تحت"),
        tr("Top", "فوق"),
        tr("Left", "شمال"),
        tr("Right", "يمين"),
    ];
    let position_row = adw::ComboRow::builder()
        .title(tr("Panel position", "موضع البار"))
        .model(&gtk::StringList::new(&position_names))
        .build();
    if let Some(index) = positions
        .iter()
        .position(|position| *position == look::panel_position())
    {
        position_row.set_selected(index as u32);
    }
    let position_row_for_signal = position_row.clone();
    position_row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(position) = positions.get(index) {
            if let Err(reason) = look::set_panel_position(position) {
                eprintln!("moalgebry-settings: {reason}");
                position_row_for_signal.set_subtitle(&said_plainly(&reason));
            } else {
                position_row_for_signal.set_subtitle("");
            }
        }
    });
    group.add(&position_row);

    page.add(&group);
    page
}

/// What the machine says about its compressed swap, read the way a person could
/// read it: is the service running, and how much of memory is it allowed to use.
fn zram_state() -> (bool, u32) {
    let running = std::process::Command::new("systemctl")
        .args(["is-active", "--quiet", "zramswap.service"])
        .status()
        .map(|status| status.success())
        .unwrap_or(false);
    let percent = std::fs::read_to_string("/etc/default/zramswap")
        .ok()
        .and_then(|text| {
            text.lines()
                .find(|line| line.starts_with("PERCENT="))
                .and_then(|line| line.trim_start_matches("PERCENT=").trim().parse::<u32>().ok())
        })
        .unwrap_or(50);
    (running, percent)
}

fn run_helper(arguments: &[&str]) -> Result<String, String> {
    let output = std::process::Command::new("pkexec")
        .arg(HELPER)
        .args(arguments)
        .output()
        .map_err(|error| format!("could not start the helper: {error}"))?;
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if output.status.success() {
        Ok(text)
    } else {
        let reason = String::from_utf8_lossy(&output.stderr).trim().to_string();
        Err(if reason.is_empty() {
            format!("the helper failed with {}", output.status)
        } else {
            reason
        })
    }
}

/// A page whose content is built the first time it is shown.
///
/// All seven pages used to be built before the window appeared, and the five that
/// read from the machine - disks, updates, memory, services and the space page -
/// were most of the wait: run 52945701894 measured 31.5 s of a 73 s cold start
/// inside the window being built. The tab strip is complete from the first frame
/// because the page itself exists with its title and icon; the body keeps a fixed
/// height so the window does not resize under the pointer when the content
/// arrives; and what a person sees until then is a spinner and a sentence, not a
/// frozen window.
fn lazy_page(
    title: &str,
    icon: &str,
    fill: fn(&adw::PreferencesPage),
) -> adw::PreferencesPage {
    let page = adw::PreferencesPage::builder()
        .title(title)
        .icon_name(icon)
        .build();
    let placeholder = adw::PreferencesGroup::builder().build();
    let row = adw::ActionRow::builder()
        .title(tr("Loading…", "بيتحمّل…"))
        .subtitle(tr(
            "Reading this from the machine takes a moment.",
            "قراءة الحاجة دي من الجهاز محتاجة لحظة.",
        ))
        .build();
    let spinner = gtk::Spinner::new();
    spinner.start();
    spinner.set_valign(gtk::Align::Center);
    row.add_prefix(&spinner);
    placeholder.add(&row);
    placeholder.set_size_request(-1, 420);
    page.add(&placeholder);

    let done = std::rc::Rc::new(std::cell::Cell::new(false));
    let page_for_map = page.clone();
    page.connect_map(move |_| {
        if done.replace(true) {
            return;
        }
        let page = page_for_map.clone();
        let placeholder = placeholder.clone();
        // Idle, not here: the map handler runs while the window is being drawn, and
        // building a page inside it is a window that appears with nothing on it.
        gtk::glib::idle_add_local_once(move || {
            fill(&page);
            // Taken away only after the content is in, so the page is never empty.
            page.remove(&placeholder);
        });
    });
    page
}

fn memory_page() -> adw::PreferencesPage {
    lazy_page(
        tr("Memory", "الذاكرة"),
        "utilities-system-monitor-symbolic",
        fill_memory,
    )
}

fn fill_memory(page: &adw::PreferencesPage) {
    let group = adw::PreferencesGroup::builder()
        .title(tr("Compressed swap in memory", "ذاكرة مضغوطة في الرام"))
        .description(tr(
            "Part of memory is kept compressed and used as swap, which keeps the machine out of the disk when it runs short.",
            "جزء من الرام بيتخزّن مضغوط وبيتستخدم كذاكرة إضافية، فالجهاز مابيلجأش للقرص لما الرام تقل.",
        ))
        .build();

    let (running, percent) = zram_state();

    // A switch in a row of its own. AdwSwitchRow is gone from this version of the
    // toolkit, so the row carries a plain switch, which is what it drew anyway.
    let switch = gtk::Switch::builder()
        .valign(gtk::Align::Center)
        .active(running)
        .build();
    let switch_row = adw::ActionRow::builder()
        .title(tr("On", "مفعّلة"))
        .build();
    switch_row.add_suffix(&switch);
    switch_row.set_activatable_widget(Some(&switch));
    let percent_for_switch = std::rc::Rc::new(std::cell::Cell::new(percent));
    let percent_for_size = std::rc::Rc::clone(&percent_for_switch);
    let switch_for_signal = switch.clone();
    let row_for_signal = switch_row.clone();
    switch.connect_active_notify(move |switch| {
        let size = percent_for_switch.get().to_string();
        let mode = if switch.is_active() { "on" } else { "off" };
        if let Err(reason) = run_helper(&["zram", mode, &size]) {
            eprintln!("moalgebry-settings: {reason}");
            row_for_signal.set_subtitle(&said_plainly(&reason));
            // The switch goes back to what the machine is actually doing, so the
            // window never shows a state the machine is not in.
            let (running, _) = zram_state();
            switch_for_signal.set_active(running);
        } else {
            row_for_signal.set_subtitle("");
        }
    });
    group.add(&switch_row);

    let sizes = [25u32, 50, 75, 100];
    let size_names: Vec<String> = sizes
        .iter()
        .map(|value| {
            if arabic() {
                format!("{value}% من الرام")
            } else {
                format!("{value}% of memory")
            }
        })
        .collect();
    let size_names: Vec<&str> = size_names.iter().map(String::as_str).collect();
    let size_row = adw::ComboRow::builder()
        .title(tr("Size", "الحجم"))
        .model(&gtk::StringList::new(&size_names))
        .build();
    if let Some(index) = sizes.iter().position(|value| *value == percent) {
        size_row.set_selected(index as u32);
    }
    let size_row_for_signal = size_row.clone();
    size_row.connect_selected_notify(move |row| {
        let index = row.selected() as usize;
        if let Some(value) = sizes.get(index) {
            percent_for_size.set(*value);
            if zram_state().0 {
                if let Err(reason) = run_helper(&["zram", "on", &value.to_string()]) {
                    eprintln!("moalgebry-settings: {reason}");
                    size_row_for_signal.set_subtitle(&said_plainly(&reason));
                } else {
                    size_row_for_signal.set_subtitle("");
                }
            }
        }
    });
    group.add(&size_row);

    page.add(&group);
}

/// What the battery says about itself, read from the kernel's own files.
///
/// Nothing here is asked of a helper: these are readable files, and a page that
/// shows a number has to read the number rather than carry a copy of it.
struct Battery {
    percent: Option<u32>,
    status: String,
    cycles: Option<u32>,
    /// Energy the battery holds when full, in microwatt-hours.
    full: Option<u64>,
    /// What it held when it was new, from the same units.
    design: Option<u64>,
}

fn read_number(path: &str) -> Option<u64> {
    std::fs::read_to_string(path).ok()?.trim().parse::<u64>().ok()
}

fn battery() -> Option<Battery> {
    let base = std::path::Path::new("/sys/class/power_supply/BAT0");
    if !base.is_dir() {
        return None;
    }
    let status = std::fs::read_to_string(base.join("status"))
        .map(|text| text.trim().to_string())
        .unwrap_or_default();
    Some(Battery {
        percent: read_number("/sys/class/power_supply/BAT0/capacity").map(|value| value as u32),
        status,
        cycles: read_number("/sys/class/power_supply/BAT0/cycle_count").map(|value| value as u32),
        full: read_number("/sys/class/power_supply/BAT0/energy_full"),
        design: read_number("/sys/class/power_supply/BAT0/energy_full_design"),
    })
}

fn battery_status_word(status: &str) -> &'static str {
    match status {
        "Charging" => tr("Charging", "بتتشحن"),
        "Discharging" => tr("On battery", "على البطارية"),
        "Full" => tr("Full", "مشحونة بالكامل"),
        "Not charging" => tr("Plugged in, not charging", "موصولة، مش بتتشحن"),
        _ => tr("Unknown", "غير معروف"),
    }
}

/// The battery page, or nothing at all: a machine with no battery gets no page
/// about a battery. That is the same rule the welcome window follows for its
/// fingerprint and face rows.
fn battery_page() -> Option<adw::PreferencesPage> {
    let battery = battery()?;
    let page = adw::PreferencesPage::builder()
        .title(tr("Battery", "البطارية"))
        .icon_name("battery-good-symbolic")
        .build();
    let group = adw::PreferencesGroup::builder()
        .title(tr("Right now", "دلوقتي"))
        .build();

    let charge = match battery.percent {
        Some(percent) => format!("{percent}%"),
        None => tr("not reported", "مش معروفة").to_string(),
    };
    let charge_text = format!("{charge} · {}", battery_status_word(&battery.status));
    let charge_row = adw::ActionRow::builder()
        .title(tr("Charge", "الشحن"))
        .subtitle(&charge_text)
        .build();
    group.add(&charge_row);

    let wear_row = adw::ActionRow::builder()
        .title(tr("Wear", "الاستهلاك"))
        .build();
    match (battery.full, battery.design) {
        // Wear is what the battery has lost, not what it has left: 80% of the
        // original capacity is 20% wear, and calling that "80% health" in one
        // place and "20%" in another is how a person stops trusting the number.
        (Some(full), Some(design)) if design > 0 => {
            let wear = 100u64.saturating_sub(full.saturating_mul(100) / design);
            let left = 100u64.saturating_sub(wear);
            // Built as a plain string first: a value that is read twice is worth
            // naming once.
            let wear_text = if arabic() {
                format!(
                    "ضاع {} من السعة · فاضل {} من الأصل",
                    ltr(&format!("{wear}%")),
                    ltr(&format!("{left}%"))
                )
            } else {
                format!("{wear}% lost · {left}% of the original capacity left")
            };
            wear_row.set_subtitle(&wear_text);
        }
        _ => wear_row.set_subtitle(tr(
            "this battery does not report its original capacity",
            "البطارية دي مش بتقول سعتها الأصلية",
        )),
    }
    group.add(&wear_row);

    let cycles_text = match battery.cycles {
        Some(count) => count.to_string(),
        None => tr("not reported", "مش معروفة").to_string(),
    };
    let cycles_row = adw::ActionRow::builder()
        .title(tr("Charge cycles", "دورات الشحن"))
        .subtitle(&cycles_text)
        .build();
    group.add(&cycles_row);

    let note = adw::ActionRow::builder()
        .title(tr("Where this comes from", "الأرقام دي منين"))
        .subtitle(tr(
            "Read from the battery itself, through the kernel, every time this page opens.",
            "بتتقري من البطارية نفسها عن طريق الكيرنل، كل مرة الصفحة دي تتفتح.",
        ))
        .build();
    note.set_activatable(false);
    group.add(&note);

    page.add(&group);
    Some(page)
}

/// The background services a person may want to turn off, in the words they are
/// called by outside the machine: nobody looks for "avahi-daemon" in a settings
/// window.
const SERVICES: &[(&str, &str, &str, &str, &str)] = &[
    (
        "bluetooth.service",
        "Bluetooth",
        "البلوتوث",
        "Headphones, mice, keyboards, file transfer to a phone.",
        "سماعات وماوس وكيبورد ونقل ملفات من الموبايل.",
    ),
    (
        "cups.service",
        "Printing",
        "الطباعة",
        "Runs when a printer is plugged in or added over the network.",
        "بتشتغل لما توصّل طابعة أو تضيفها على الشبكة.",
    ),
    (
        "avahi-daemon.service",
        "Finding devices on the network",
        "اكتشاف الأجهزة على الشبكة",
        "Makes printers and shared folders on the same network visible.",
        "بتخلي الطابعات والمجلدات المشتركة على نفس الشبكة ظاهرة.",
    ),
    (
        "ssh.service",
        "Remote login",
        "الدخول من جهاز تاني",
        "Lets another computer open a terminal on this one. Off unless you asked for it.",
        "بتخلي جهاز تاني يفتح تيرمنال على الجهاز ده. مقفولة إلا لو إنت اللي شغّلتها.",
    ),
    (
        "unattended-upgrades.service",
        "Security updates in the background",
        "تحديثات الأمان في الخلفية",
        "Installs security updates without asking. Turning it off leaves them to you.",
        "بتثبّت تحديثات الأمان من غير ما تسأل. لو قفلتها تبقى مسؤوليتك.",
    ),
];

/// Whether a service is set to start with the machine. Read without root: asking
/// for a password to display a switch would make a settings page a chore.
fn service_enabled(unit: &str) -> bool {
    std::process::Command::new("systemctl")
        .args(["is-enabled", "--quiet", unit])
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

fn services_page() -> adw::PreferencesPage {
    lazy_page(
        tr("Services", "الخدمات"),
        "applications-system-symbolic",
        fill_services,
    )
}

fn fill_services(page: &adw::PreferencesPage) {
    let group = adw::PreferencesGroup::builder()
        .title(tr("Running in the background", "شغالة في الخلفية"))
        .description(tr(
            "Turning one of these off frees the memory and the time it takes at start-up. Each one is off until you turn it on, or on until you turn it off: nothing here is decided for you after this.",
            "قفل أي واحدة من دول بيوفّر الرام والوقت اللي بتاخده وقت الإقلاع. وكل واحدة بتفضل زي ما تسيبها: قفلتها تفضل مقفولة، وشغّلتها تفضل شغالة.",
        ))
        .build();

    for &(unit, title_en, title_ar, body_en, body_ar) in SERVICES {
        let switch = gtk::Switch::builder()
            .valign(gtk::Align::Center)
            .active(service_enabled(unit))
            .build();
        let row = adw::ActionRow::builder()
            .title(tr(title_en, title_ar))
            .subtitle(tr(body_en, body_ar))
            .build();
        row.add_suffix(&switch);
        row.set_activatable_widget(Some(&switch));
        let row_for_signal = row.clone();
        let switch_for_signal = switch.clone();
        switch.connect_active_notify(move |switch| {
            let mode = if switch.is_active() { "on" } else { "off" };
            if let Err(reason) = run_helper(&["service", unit, mode]) {
                eprintln!("moalgebry-settings: {reason}");
                row_for_signal.set_subtitle(&said_plainly(&reason));
                // The switch goes back to what the machine is doing, so the window
                // never shows a state the machine is not in.
                switch_for_signal.set_active(service_enabled(unit));
            }
        });
        group.add(&row);
    }

    page.add(&group);
}

/// How much is on the disk, and how much of it is something we can hand back.
///
/// Sizes are counted here rather than asked of a helper: a settings page that asks
/// for a password before it will tell you how full the disk is has its priorities
/// wrong. Anything this cannot read says so instead of showing a zero.
fn path_size(path: &str) -> Option<u64> {
    let mut total = 0u64;
    let mut stack = vec![std::path::PathBuf::from(path)];
    while let Some(current) = stack.pop() {
        let entries = std::fs::read_dir(&current).ok()?;
        for entry in entries.flatten() {
            let metadata = match entry.metadata() {
                Ok(metadata) => metadata,
                Err(_) => continue,
            };
            if metadata.is_dir() {
                stack.push(entry.path());
            } else {
                total += metadata.len();
            }
        }
    }
    Some(total)
}

fn human_size(bytes: u64) -> String {
    const UNITS: [&str; 4] = ["B", "KB", "MB", "GB"];
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1024.0 && unit + 1 < UNITS.len() {
        value /= 1024.0;
        unit += 1;
    }
    if unit == 0 {
        format!("{} {}", bytes, UNITS[unit])
    } else {
        format!("{value:.1} {}", UNITS[unit])
    }
}

/// Free and total space on the disk the system lives on, in bytes.
fn disk_space() -> Option<(u64, u64)> {
    let output = std::process::Command::new("df")
        .args(["-B1", "--output=size,avail", "/"])
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&output.stdout);
    let line = text.lines().nth(1)?;
    let mut parts = line.split_whitespace();
    let total = parts.next()?.parse::<u64>().ok()?;
    let free = parts.next()?.parse::<u64>().ok()?;
    Some((free, total))
}

/// The three places space goes and nobody looks: the packages apt has already
/// installed, the system's own logs, and crash reports.
const CLEANABLE: &[(&str, &str, &str, &str)] = &[
    (
        "apt",
        "Downloaded packages",
        "حزم اتنزلت",
        "/var/cache/apt/archives",
    ),
    (
        "journal",
        "System logs",
        "سجلات النظام",
        "/var/log/journal",
    ),
    (
        "crash",
        "Crash reports",
        "تقارير الأعطال",
        "/var/crash",
    ),
];

fn space_page() -> adw::PreferencesPage {
    lazy_page(
        tr("Freeing space", "تفريغ المساحة"),
        "drive-harddisk-symbolic",
        fill_space,
    )
}

fn fill_space(page: &adw::PreferencesPage) {

    let disk_group = adw::PreferencesGroup::builder()
        .title(tr("This disk", "القرص ده"))
        .build();
    let disk_row = adw::ActionRow::builder()
        .title(tr("Space left", "المساحة الحرة"))
        .build();
    match disk_space() {
        Some((free, total)) if total > 0 => {
            let used = total.saturating_sub(free);
            let percent = used.saturating_mul(100) / total;
            // The Arabic sentence is built word first, then number, so it reads
            // the way a person says it and there is nothing for bidi to reorder.
            disk_row.set_subtitle(&if arabic() {
                format!(
                    "فاضل {} من {} · مستخدم {}",
                    ltr(&human_size(free)),
                    ltr(&human_size(total)),
                    ltr(&format!("{percent}%"))
                )
            } else {
                format!("{} free of {} · {percent}% in use", human_size(free), human_size(total))
            });
        }
        _ => disk_row.set_subtitle(tr("not readable", "مش مقروء")),
    }
    disk_group.add(&disk_row);
    page.add(&disk_group);

    let group = adw::PreferencesGroup::builder()
        .title(tr("Can be cleared", "ممكن يتفضّى"))
        .description(tr(
            "Clearing these frees space and removes nothing you can open. The next update downloads what it needs again.",
            "تفضية دول بتوفّر مساحة ومابتشيلش أي حاجة تقدر تفتحها. التحديث الجاي بينزّل اللي محتاجه تاني.",
        ))
        .build();

    for &(kind, title_en, title_ar, path) in CLEANABLE {
        let row = adw::ActionRow::builder()
            .title(tr(title_en, title_ar))
            .build();
        let size_text = match path_size(path) {
            Some(bytes) => human_size(bytes),
            None => tr("needs permission to measure", "محتاج صلاحية عشان نقيسه").to_string(),
        };
        row.set_subtitle(&size_text);

        let button = gtk::Button::builder()
            .label(tr("Clear", "فضّى"))
            .valign(gtk::Align::Center)
            .build();
        button.add_css_class("flat");
        row.add_suffix(&button);
        row.set_activatable_widget(Some(&button));

        let row_for_signal = row.clone();
        let button_for_signal = button.clone();
        button.connect_clicked(move |_| {
            match run_helper(&["space", kind]) {
                Ok(_) => {
                    // Say what is there now, not what was there before the click.
                    let after = match path_size(path) {
                        Some(bytes) => human_size(bytes),
                        None => tr("needs permission to measure", "محتاج صلاحية عشان نقيسه").to_string(),
                    };
                    row_for_signal.set_subtitle(&after);
                    button_for_signal.set_sensitive(false);
                    button_for_signal.set_label(tr("Cleared", "اتفضّت"));
                }
                Err(reason) => {
                    eprintln!("moalgebry-settings: {reason}");
                    row_for_signal.set_subtitle(&said_plainly(&reason));
                }
            }
        });
        group.add(&row);
    }

    page.add(&group);
}

/// Ask the settings daemon something, and give back what it answered.
///
/// The window has no privileges, so it does not run any of this itself: it asks
/// `moalgebry-settingsd` on the system bus, which checks polkit for the exact action
/// before it does anything. `busctl` is used rather than a second D-Bus client in
/// this program because the calls are few and their shape is fixed.
fn daemon(method: &str, args: &[&str]) -> Result<String, String> {
    let signature: String = "s".repeat(args.len());
    let mut command = std::process::Command::new("busctl");
    command.args([
        "call",
        "org.moalgebry.Settings1",
        "/org/moalgebry/Settings1",
        "org.moalgebry.Settings1",
        method,
        &signature,
    ]);
    command.args(args);
    let output = command
        .output()
        .map_err(|e| format!("could not run busctl: {e}"))?;
    if !output.status.success() {
        let reason = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return Err(reason);
    }
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    // busctl prints the type and then the value: s "....", with quotes and escapes.
    let body = text
        .strip_prefix("s ")
        .ok_or_else(|| format!("the daemon answered something unreadable: {text}"))?;
    let body = body
        .strip_prefix('"')
        .and_then(|b| b.strip_suffix('"'))
        .ok_or_else(|| format!("the daemon answered something unreadable: {text}"))?;
    Ok(body.replace("\\\"", "\"").replace("\\\\", "\\"))
}

/// What the updates page shows, read from the daemon.
fn updates_state() -> Result<(usize, Vec<String>, bool, String), String> {
    let text = daemon("Read", &["updates"])?;
    let value: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| format!("unreadable update state: {e}"))?;
    let packages = value["packages"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter_map(|p| {
                    Some(format!(
                        "{} {} → {}",
                        p["name"].as_str()?,
                        p["from"].as_str()?,
                        p["to"].as_str()?
                    ))
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let possible = value["snapshot"]["possible"].as_bool().unwrap_or(false);
    let filesystem = value["snapshot"]["filesystem"]
        .as_str()
        .unwrap_or("unknown")
        .to_string();
    Ok((packages.len(), packages, possible, filesystem))
}

/// The window a page lives in, which a dialog needs to be attached to.
fn parent_window(page: &adw::PreferencesPage) -> Option<gtk::Window> {
    page.root().and_then(|root| root.downcast::<gtk::Window>().ok())
}

fn updates_page() -> adw::PreferencesPage {
    lazy_page(
        tr("Updates", "التحديثات"),
        "software-update-available-symbolic",
        fill_updates,
    )
}

fn fill_updates(page: &adw::PreferencesPage) {
    let group = adw::PreferencesGroup::builder()
        .title(tr("Waiting to be installed", "مستنية تتثبّت"))
        .build();
    page.add(&group);

    let status = adw::ActionRow::builder()
        .title(tr("Checking…", "بيتأكد…"))
        .subtitle(tr(
            "Reading the list of updates needs a moment.",
            "قراءة قايمة التحديثات محتاجة لحظة.",
        ))
        .build();
    group.add(&status);

    let refresh = gtk::Button::with_label(tr("Check again", "اتأكد تاني"));
    refresh.add_css_class("flat");
    refresh.set_valign(gtk::Align::Center);
    status.add_suffix(&refresh);

    let install = gtk::Button::with_label(tr("Install", "ثبّت"));
    install.add_css_class("suggested-action");
    install.set_valign(gtk::Align::Center);
    install.set_sensitive(false);
    status.add_suffix(&install);

    let show_state = {
        let status = status.clone();
        let install = install.clone();
        move || match updates_state() {
            Ok((count, packages, possible, filesystem)) => {
                install.set_visible(true);
                if count == 0 {
                    status.set_title(tr("Everything is up to date", "كله محدَّث"));
                    status.set_subtitle(tr(
                        "There is nothing waiting to be installed.",
                        "مفيش حاجة مستنية تتثبّت.",
                    ));
                    install.set_sensitive(false);
                } else {
                    status.set_title(&updates_waiting(count));
                    let preview = packages.iter().take(4).cloned().collect::<Vec<_>>().join("\n");
                    let more = if count > 4 {
                        format!("\n+{}", count - 4)
                    } else {
                        String::new()
                    };
                    status.set_subtitle(&format!("{preview}{more}"));
                    install.set_sensitive(true);
                }
                // Whether an update can be protected by a snapshot is shown before
                // the button is pressed, not discovered afterwards.
                if !possible {
                    status.set_subtitle(&format!(
                        "{}\n{}",
                        status.subtitle().unwrap_or_default(),
                        if arabic() {
                            format!(
                                "الرجوع للتحديث القديم مش متاح، لأن نظام الملفات بتاعك مش btrfs ({})",
                                ltr(&filesystem)
                            )
                        } else {
                            format!("Rollback is not available: {filesystem} is not btrfs")
                        }
                    ));
                }
            }
            Err(reason) => {
                status.set_title(tr("Could not read the updates", "معرفناش نقرأ التحديثات"));
                status.set_subtitle(&said_plainly(&reason));
                // Nothing can be installed from a list that was never read. A dimmed
                // button still reads as a button to press, so it is not on the page
                // at all until the list has been read.
                install.set_sensitive(false);
                install.set_visible(false);
            }
        }
    };
    show_state();
    {
        let show_state = show_state.clone();
        refresh.connect_clicked(move |_| show_state());
    }

    {
        let show_state = show_state.clone();
        let page_for_dialog = page.clone();
        install.connect_clicked(move |_| {
            // The plan is asked for first, and the warning it carries is what the
            // person agrees to. Nothing runs before that.
            let plan = match daemon("Plan", &["updates", "upgrade", "{}"]) {
                Ok(text) => text,
                Err(reason) => {
                    eprintln!("moalgebry-settings: {reason}");
                    return;
                }
            };
            let parsed: serde_json::Value =
                serde_json::from_str(&plan).unwrap_or(serde_json::Value::Null);
            let summary = parsed["summary"].as_str().unwrap_or("").to_string();
            let warning = parsed["warning"].as_str().unwrap_or("").to_string();
            let dialog = gtk::MessageDialog::builder()
                .text(tr("Install the updates?", "نثبّت التحديثات؟"))
                .secondary_text(format!("{summary}\n\n{warning}"))
                .modal(true)
                .build();
            dialog.add_button(tr("Cancel", "إلغاء"), gtk::ResponseType::Cancel);
            dialog.add_button(tr("Install", "ثبّت"), gtk::ResponseType::Accept);
            dialog.set_default_response(gtk::ResponseType::Cancel);
            let show_state = show_state.clone();
            let page_for_dialog = page_for_dialog.clone();
            let page_in_dialog = page_for_dialog.clone();
            dialog.connect_response(move |dialog, response| {
                dialog.close();
                if response != gtk::ResponseType::Accept {
                    return;
                }
                match daemon("Apply", &["updates", "upgrade", "{}"]) {
                    Ok(_) => show_state(),
                    Err(reason) => {
                        let failed = gtk::MessageDialog::builder()
                            .text(tr("The update did not finish", "التحديث ما خلصش"))
                            .secondary_text(&reason)
                            .modal(true)
                            .build();
                        failed.add_button(tr("OK", "تمام"), gtk::ResponseType::Ok);
                        failed.connect_response(|dialog, _| dialog.close());
                        if let Some(parent) = parent_window(&page_in_dialog) {
                            failed.set_transient_for(Some(&parent));
                        }
                        failed.present();
                    }
                }
            });
            if let Some(parent) = parent_window(&page_for_dialog) {
                dialog.set_transient_for(Some(&parent));
            }
            dialog.present();
        });
    }

}

/// What the AppImage page shows, read from the daemon.
fn appimage_state() -> Result<(Vec<(String, String, String)>, bool), String> {
    let text = daemon("Read", &["appimage"])?;
    let value: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| format!("unreadable AppImage state: {e}"))?;
    let installed = value["installed"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter_map(|entry| {
                    let name = entry["name"].as_str()?.to_string();
                    let title = entry["title"]
                        .as_str()
                        .map(|t| t.to_string())
                        .unwrap_or_else(|| name.clone());
                    let source = entry["source"].as_str().unwrap_or("").to_string();
                    Some((name, title, source))
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let fuse = value["libfuse2"].as_bool().unwrap_or(false);
    Ok((installed, fuse))
}

/// Ask for a plan, show what it says it will do, and only then run it.
///
/// The warning is the point: an AppImage is a program from outside the archive, and
/// the sentence that says so is shown before the button that copies it.
fn confirm_and_apply(
    page: &adw::PreferencesPage,
    heading: &str,
    module: &str,
    action: &str,
    args: &str,
    afterwards: impl Fn() + 'static,
) {
    let plan = match daemon("Plan", &[module, action, args]) {
        Ok(text) => text,
        Err(reason) => {
            eprintln!("moalgebry-settings: {reason}");
            let failed = gtk::MessageDialog::builder()
                .text(tr("That cannot be done", "ده مش ممكن"))
                .secondary_text(&reason)
                .modal(true)
                .build();
            failed.add_button(tr("OK", "تمام"), gtk::ResponseType::Ok);
            failed.connect_response(|dialog, _| dialog.close());
            if let Some(parent) = parent_window(page) {
                failed.set_transient_for(Some(&parent));
            }
            failed.present();
            return;
        }
    };
    let parsed: serde_json::Value = serde_json::from_str(&plan).unwrap_or(serde_json::Value::Null);
    let summary = parsed["summary"].as_str().unwrap_or("").to_string();
    let warning = parsed["warning"].as_str().unwrap_or("").to_string();

    let dialog = gtk::MessageDialog::builder()
        .text(heading)
        .secondary_text(format!("{summary}\n\n{warning}"))
        .modal(true)
        .build();
    dialog.add_button(tr("Cancel", "إلغاء"), gtk::ResponseType::Cancel);
    dialog.add_button(tr("Continue", "كمّل"), gtk::ResponseType::Accept);
    dialog.set_default_response(gtk::ResponseType::Cancel);
    let page_for_dialog = page.clone();
    let args = args.to_string();
    let module = module.to_string();
    let action = action.to_string();
    dialog.connect_response(move |dialog, response| {
        dialog.close();
        if response != gtk::ResponseType::Accept {
            return;
        }
        match daemon("Apply", &[&module, &action, &args]) {
            Ok(_) => afterwards(),
            Err(reason) => {
                let failed = gtk::MessageDialog::builder()
                    .text(tr("It did not finish", "ما خلصش"))
                    .secondary_text(&reason)
                    .modal(true)
                    .build();
                failed.add_button(tr("OK", "تمام"), gtk::ResponseType::Ok);
                failed.connect_response(|dialog, _| dialog.close());
                if let Some(parent) = parent_window(&page_for_dialog) {
                    failed.set_transient_for(Some(&parent));
                }
                failed.present();
            }
        }
    });
    if let Some(parent) = parent_window(page) {
        dialog.set_transient_for(Some(&parent));
    }
    dialog.present();
}

/// Empty a preferences group, row by row.
///
/// `first_child()` walks everything the group holds, including the boxes
/// libadwaita builds inside it, and `remove()` only accepts a row that was added
/// to the group. Handing it one of those inner boxes is what printed
/// "tried to remove non-child ... of type 'GtkBox' from ... 'AdwPreferencesGroup'"
/// six times on the live image. Only rows are removed here, and the next sibling
/// is read before the removal so the walk does not stop on a stale pointer.
fn clear_group(group: &adw::PreferencesGroup) {
    let mut child = group.first_child();
    while let Some(widget) = child {
        child = widget.next_sibling();
        if widget.is::<adw::PreferencesRow>() {
            group.remove(&widget);
        }
    }
}

/// Fill the list of installed AppImages, from what the daemon reports.
///
/// A function rather than a closure because the rows it adds have to be able to ask
/// for it again: removing one leaves a row that no longer describes anything.
fn fill_appimage_group(group: &adw::PreferencesGroup, page: &adw::PreferencesPage) {
    clear_group(group);
    match appimage_state() {
        Ok((list, fuse)) => {
            if list.is_empty() {
                group.add(
                    &adw::ActionRow::builder()
                        .title(tr("None installed", "مفيش حاجة مثبَّتة"))
                        .subtitle(tr(
                            "Programs you install appear here.",
                            "البرامج اللي بتثبّتها بتظهر هنا.",
                        ))
                        .build(),
                );
            }
            for (name, title, source) in list {
                let subtitle = if source.is_empty() { name.clone() } else { source };
                let row = adw::ActionRow::builder()
                    .title(title.as_str())
                    .subtitle(subtitle.as_str())
                    .build();
                let remove = gtk::Button::with_label(tr("Remove", "شيل"));
                remove.add_css_class("destructive-action");
                remove.set_valign(gtk::Align::Center);
                let group_for_remove = group.clone();
                let page_for_remove = page.clone();
                remove.connect_clicked(move |_| {
                    let args = serde_json::json!({ "name": name }).to_string();
                    let group_after = group_for_remove.clone();
                    let page_after = page_for_remove.clone();
                    confirm_and_apply(
                        &page_for_remove,
                        tr("Remove this program?", "تشيل البرنامج ده؟"),
                        "appimage",
                        "remove",
                        &args,
                        move || fill_appimage_group(&group_after, &page_after),
                    );
                });
                row.add_suffix(&remove);
                group.add(&row);
            }
            if !fuse {
                group.add(
                    &adw::ActionRow::builder()
                        .title(tr("libfuse2 is missing", "مكتبة libfuse2 مش موجودة"))
                        .subtitle(tr(
                            "It is installed with the first AppImage you add.",
                            "بتتثبّت مع أول برنامج AppImage تضيفه.",
                        ))
                        .build(),
                );
            }
        }
        Err(reason) => {
            group.add(
                &adw::ActionRow::builder()
                    .title(tr("Could not read the list", "معرفناش نقرأ القايمة"))
                    .subtitle(said_plainly(reason.as_str()).as_str())
                    .build(),
            );
        }
    }
}

fn appimage_page() -> adw::PreferencesPage {
    let page = adw::PreferencesPage::builder()
        .title(tr("AppImages", "برامج AppImage"))
        .icon_name("application-x-executable-symbolic")
        .build();

    let installed = adw::PreferencesGroup::builder()
        .title(tr("Installed", "المثبَّتة"))
        .description(tr(
            "A program that arrives as one file. It is copied somewhere that cleaning the download folder cannot reach, and given a menu entry of its own.",
            "البرنامج ده بييجي في ملف واحد. بيتحفظ في مكان مابيتمسحش لما تنضّف مجلد التنزيلات، وبيظهر في القائمة زي أي برنامج تاني.",
        ))
        .build();
    page.add(&installed);

    let add = adw::PreferencesGroup::builder()
        .title(tr("Add one", "ضيف برنامج"))
        .build();
    let choose_row = adw::ActionRow::builder()
        .title(tr("Install an AppImage", "ثبّت برنامج AppImage"))
        .subtitle(tr(
            "Pick the file you downloaded. Only install one from the program's own site.",
            "اختار الملف اللي نزّلته. ثبّت بس من موقع البرنامج نفسه.",
        ))
        .build();
    let choose = gtk::Button::with_label(tr("Choose…", "اختار…"));
    choose.add_css_class("suggested-action");
    choose.set_valign(gtk::Align::Center);
    choose_row.add_suffix(&choose);
    add.add(&choose_row);
    page.add(&add);

    fill_appimage_group(&installed, &page);

    {
        let page_for_dialog = page.clone();
        let group_for_dialog = installed.clone();
        choose.connect_clicked(move |_| {
            // The chooser is the widget one rather than the newer dialog object: this
            // is the one this gtk-rs release carries, and it does the same job.
            let dialog = gtk::FileChooserDialog::builder()
                .title(tr("Choose an AppImage", "اختار برنامج AppImage"))
                .modal(true)
                .action(gtk::FileChooserAction::Open)
                .build();
            dialog.add_button(tr("Cancel", "إلغاء"), gtk::ResponseType::Cancel);
            dialog.add_button(tr("Open", "افتح"), gtk::ResponseType::Accept);
            if let Some(window) = parent_window(&page_for_dialog) {
                dialog.set_transient_for(Some(&window));
            }
            let page_for_file = page_for_dialog.clone();
            let group_for_file = group_for_dialog.clone();
            dialog.connect_response(move |dialog, response| {
                let chosen = if response == gtk::ResponseType::Accept {
                    dialog.file().and_then(|file| file.path())
                } else {
                    None
                };
                dialog.close();
                let path = match chosen {
                    Some(path) => path.to_string_lossy().to_string(),
                    None => return,
                };
                let args = serde_json::json!({ "path": path }).to_string();
                let group_after = group_for_file.clone();
                let page_after = page_for_file.clone();
                confirm_and_apply(
                    &page_for_file,
                    tr("Install this program?", "تثبّت البرنامج ده؟"),
                    "appimage",
                    "install",
                    &args,
                    move || fill_appimage_group(&group_after, &page_after),
                );
            });
            dialog.present();
        });
    }

    page
}

/// What the disks page shows, read from the daemon.
fn disks_state() -> Result<Vec<serde_json::Value>, String> {
    let text = daemon("Read", &["disks"])?;
    let value: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| format!("unreadable disk state: {e}"))?;
    Ok(value["devices"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|device| {
            // Every disk and partition is listed. A person looking for the disk
            // they just plugged in needs to see it whether or not it already has a
            // filesystem, and a page that hides it looks like it missed a disk.
            // The ones without a filesystem go in their own group further down.
            let kind = device["kind"].as_str().unwrap_or("");
            kind == "part" || kind == "disk"
        })
        .collect())
}

fn fill_disks_group(
    group: &adw::PreferencesGroup,
    spare: &adw::PreferencesGroup,
    page: &adw::PreferencesPage,
) {
    clear_group(group);
    clear_group(spare);
    match disks_state() {
        Ok(devices) if devices.is_empty() => {
            spare.set_visible(false);
            group.add(
                &adw::ActionRow::builder()
                    .title(tr("Nothing to mount", "مفيش حاجة تتحمّل"))
                    .subtitle(tr(
                        "A disk with a filesystem on it appears here.",
                        "أي قرص عليه نظام ملفات بيظهر هنا.",
                    ))
                    .build(),
            );
        }
        Ok(devices) => {
            let mut without_a_filesystem = 0;
            for device in devices {
                let path = device["device"].as_str().unwrap_or("").to_string();
                let mounted = device["mounted"].as_bool().unwrap_or(false);
                let mountpoint = device["mountpoint"].as_str().unwrap_or("").to_string();
                let filesystem = device["filesystem"].as_str().unwrap_or("");
                let label = device["label"].as_str().unwrap_or("");
                let size = device["size"].as_u64().unwrap_or(0);

                let title = if label.is_empty() {
                    path.clone()
                } else {
                    format!("{label} — {path}")
                };
                if filesystem.is_empty() {
                    // It is on the page, so a person can see the disk is there, and
                    // it carries no button, because there is nothing to mount yet.
                    let row = adw::ActionRow::builder()
                        .title(title.as_str())
                        .subtitle(
                            format!(
                                "{} · {}",
                                human_size(size),
                                tr("no filesystem yet", "مفيش نظام ملفات")
                            )
                            .as_str(),
                        )
                        .build();
                    spare.add(&row);
                    without_a_filesystem += 1;
                    continue;
                }
                let where_it_is = if mounted {
                    match device["free"].as_u64() {
                        Some(free) => {
                            if arabic() {
                                format!("فاضي {} في {}", ltr(&human_size(free)), ltr(&mountpoint))
                            } else {
                                format!("{} free on {mountpoint}", human_size(free))
                            }
                        }
                        None => mountpoint.clone(),
                    }
                } else {
                    tr("not mounted", "مش محمّل").to_string()
                };
                // Each number is isolated and each Arabic word sits between two
                // of them, so nothing on this line can be reordered.
                let subtitle = if arabic() {
                    format!("{} · {} · {where_it_is}", ltr(&human_size(size)), ltr(filesystem))
                } else {
                    format!("{} · {filesystem} · {where_it_is}", human_size(size))
                };
                let row = adw::ActionRow::builder()
                    .title(title.as_str())
                    .subtitle(subtitle.as_str())
                    .build();

                let action = gtk::Button::with_label(if mounted {
                    tr("Unmount", "افصل")
                } else {
                    tr("Mount", "حمّل")
                });
                action.set_valign(gtk::Align::Center);
                let page_for_button = page.clone();
                let group_for_button = group.clone();
                let spare_for_button = spare.clone();
                let path_for_button = path.clone();
                let verb = if mounted { "unmount" } else { "mount" };
                action.connect_clicked(move |_| {
                    let args = serde_json::json!({ "device": path_for_button }).to_string();
                    let group_after = group_for_button.clone();
                    let spare_after = spare_for_button.clone();
                    let page_after = page_for_button.clone();
                    confirm_and_apply(
                        &page_for_button,
                        if verb == "mount" {
                            tr("Mount this disk?", "نحمّل القرص ده؟")
                        } else {
                            tr("Unmount this disk?", "نفصل القرص ده؟")
                        },
                        "disks",
                        verb,
                        &args,
                        move || fill_disks_group(&group_after, &spare_after, &page_after),
                    );
                });
                row.add_suffix(&action);
                group.add(&row);
            }
            spare.set_visible(without_a_filesystem > 0);
        }
        Err(reason) => {
            spare.set_visible(false);
            group.add(
                &adw::ActionRow::builder()
                    .title(tr("Could not read the disks", "معرفناش نقرأ الأقراص"))
                    .subtitle(said_plainly(reason.as_str()).as_str())
                    .build(),
            );
        }
    }
}

fn disks_page() -> adw::PreferencesPage {
    lazy_page(
        tr("Disks", "الأقراص"),
        "drive-harddisk-symbolic",
        fill_disks,
    )
}

fn fill_disks(page: &adw::PreferencesPage) {
    let group = adw::PreferencesGroup::builder()
        .title(tr("Connected", "المتوصّلة"))
        .description(tr(
            "Mounting a disk makes its files available. Unmounting is what makes it safe to unplug.",
            "لما تحمّل القرص بتقدر تفتح ملفاته. وافصله قبل ما تشيله.",
        ))
        .build();
    page.add(&group);
    // A disk with no filesystem cannot be mounted, so it is shown on its own,
    // without a button, rather than mixed in with the ones that can be.
    let spare = adw::PreferencesGroup::builder()
        .title(tr("No filesystem yet", "مفيش نظام ملفات"))
        .description(tr(
            "These are on the machine and hold nothing yet, so there is nothing to mount.",
            "الأقراص دي موجودة على الجهاز بس لسه من غير نظام ملفات، فمفيش حاجة تتحمّل.",
        ))
        .build();
    page.add(&spare);
    fill_disks_group(&group, &spare, &page);
}

fn build_window(app: &adw::Application) {
    // Reached from the activate handler: GTK and libadwaita are initialised by now,
    // which is the stage the import warnings belong to.
    let _ = mark(&STAGE_GTK);
    // Seven pages, and their names are longer in Arabic than in English: at 720 the
    // switcher cut every one of them to "ال…" and "الذ…", which is what a person sees
    // first when the program opens. The window opens wide enough to carry all seven,
    // and it cannot be dragged narrower than that: a tab cut in half is worse than a
    // window that stops shrinking.
    let window = adw::PreferencesWindow::builder()
        .application(app)
        .title(tr("Moalgebry Settings", "إعدادات Moalgebry"))
        .default_width(1240)
        .default_height(700)
        .search_enabled(true)
        .build();
    window.set_size_request(1050, 560);
    let pages = vec![
        appearance_page(),
        memory_page(),
        services_page(),
        updates_page(),
        appimage_page(),
        disks_page(),
        space_page(),
    ];
    for page in &pages {
        window.add(page);
    }
    if let Some(page) = battery_page() {
        window.add(&page);
    }
    // Which page the window opens on, by number in the order the tabs are drawn, with
    // 1 the first page added. A run that photographs one page at a time has no
    // reliable way to click every tab on every machine - a click on the end of the
    // strip lands on the window's own edge, and the leftmost tab was never reached in
    // run 52996012274 - so the page can be asked for instead of clicked. Nothing a
    // person's session does passes this.
    if let Some(Some(number)) = OPEN_PAGE.get().copied() {
        match pages.get(number.saturating_sub(1)) {
            Some(page) => window.set_visible_page(page),
            None => eprintln!("--page {number} is outside 1 to {}", pages.len()),
        }
    }
    let built = mark(&STAGE_BUILT);
    window.present();
    // What a person waits for, measured by the program itself: from the start of
    // the process to the window being asked for. A run that timed this from outside
    // needed a frame before the launch and got three numbers that disagreed with
    // each other; the program knows the answer without a picture.
    //
    // Behind a variable, because a person's journal is not a place for measurement
    // lines: a CI run sets MOALGEBRY_DEBUG_TIMING=1 and reads it, and nothing else
    // ever prints it.
    if timing() {
        let shown = STARTED
            .get_or_init(std::time::Instant::now)
            .elapsed()
            .as_secs_f64();
        eprintln!("settings-window: shown after {shown:.2}s");
        // Where the wait before the window went. A stage that was never reached is
        // printed as -1, so a missing number cannot be read as a fast one.
        eprintln!(
            "settings-stage: env={:.2}s gtk-init={:.2}s window-built={:.2}s presented={:.2}s",
            mark(&STAGE_ENV),
            STAGE_GTK.get().copied().unwrap_or(-1.0),
            built,
            shown
        );
    }
}


/// The two lists that decide whether the bar has its applications: the extensions that
/// draw the desktop, and the applications pinned to it.
fn desktop_state() -> String {
    let mut parts = Vec::new();
    for (schema, key) in [
        ("org.gnome.shell", "enabled-extensions"),
        ("org.gnome.shell", "favorite-apps"),
    ] {
        let settings = gtk::gio::Settings::new(schema);
        if settings.settings_schema().is_none() {
            parts.push(format!("{key}=no schema"));
            continue;
        }
        let value = settings.strv(key);
        parts.push(format!(
            "{key}=[{}]",
            value
                .iter()
                .map(|item| item.to_string())
                .collect::<Vec<String>>()
                .join(", ")
        ));
    }
    parts.join(" ")
}

fn main() -> ExitCode {
    // The desktop portal is not on the path to this window. GTK asks the portal for
    // its settings before it draws anything, and on this image the portal takes
    // minutes to answer at the first login: run 52780572278 has the frontend fail to
    // start, be retried, and come up 4.5 minutes after login, while the window was
    // still not on screen (journal: "Cannot get portal org.freedesktop.portal.Settings
    // version: timed out" from this program, then "xdg-desktop-portal.service: start
    // operation timed out"). With the portal off, GTK reads the same settings from
    // gsettings, which is where every key this program writes already lives, and the
    // file chooser falls back to GTK's own instead of asking a service to draw one.
    //
    // Set before GTK is initialised, so it holds however the program is started: the
    // desktop entry, a terminal, the CI autostart.
    // The two variables are the ones the run measured, not a guess: with them the
    // same import took 8.82 s warm and 17.28 s cold, without them 48.58 s and 42.97 s,
    // each of the slow ones printing "Cannot get portal org.freedesktop.portal.Settings
    // version: timed out" (run 52789381552, guest report). GTK_USE_PORTAL=0 says the
    // same thing to GTK itself; the other two are what the measurement used.
    // A CI run measures the same window both ways on the same machine, and this is
    // the switch that gives it the old behaviour back: set, and the program leaves
    // the portal alone exactly as it did before this change. Nothing sets it in a
    // session a person uses.
    STARTED.get_or_init(std::time::Instant::now);
    let _ = mark(&STAGE_ENV);
    if std::env::var("MOALGEBRY_CI_PORTAL").as_deref() != Ok("1") {
        std::env::set_var("GTK_USE_PORTAL", "0");
        std::env::set_var("GDK_DEBUG", "no-portals");
        std::env::set_var("ADW_DISABLE_PORTAL", "1");
    }
    // One question, answered on the command line and without a window: is the bar
    // actually translucent right now? The theme run asks it next to every frame, so a
    // finish that wrote a key nobody can read back says so instead of looking applied.
    // No session of a person's runs this; it is asked by hand or by the test.
    if std::env::args().any(|argument| argument == "--panel-glass") {
        println!("panel-glass: {}", look::panel_glass());
        return ExitCode::SUCCESS;
    }
    // The same work the window does when a person picks a finish or an icon set, asked
    // from the command line: the theme run drives the frames with this, so a frame shows
    // what the program itself does rather than what a script believes it does. The panel
    // is part of it - and the bar's schema is one this program can reach and a bare
    // gsettings cannot, which is exactly the fault that hid here for so long.
    let arguments: Vec<String> = std::env::args().collect();
    if let Some(index) = arguments.iter().position(|value| value == "--finish") {
        let Some(finish) = arguments.get(index + 1) else {
            eprintln!("--finish needs one of: solid-dark, solid-light, glass-dark, glass-light");
            return ExitCode::FAILURE;
        };
        return match look::set_finish(finish) {
            Ok(()) => {
                look::flush(&[
                    look::INTERFACE_SCHEMA,
                    look::DASH_TO_PANEL_SCHEMA,
                    look::USER_THEME_SCHEMA,
                ]);
                println!("finish: {finish} panel-glass: {}", look::panel_glass());
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("finish: {finish} failed: {error}");
                ExitCode::FAILURE
            }
        };
    }
    // A whole look from the command line, the way the window does it: applied to this
    // session now. moalgebry-look apply says the same words.
    if let Some(index) = arguments.iter().position(|value| value == "--look") {
        let Some(id) = arguments.get(index + 1) else {
            eprintln!("--look needs a look id, one of the ids in look::LOOKS");
            return ExitCode::FAILURE;
        };
        // What the desktop looks like before and after, printed on the command line: a
        // look that leaves the bar without its applications is invisible from the
        // outside, and the log is where it has to show.
        println!("look: before {}", desktop_state());
        return match look::apply(id) {
            Ok(look) => {
                look::flush(&[
                    look::INTERFACE_SCHEMA,
                    look::USER_THEME_SCHEMA,
                    look::DASH_TO_PANEL_SCHEMA,
                    look::ARCMENU_SCHEMA,
                    look::DOCK_SCHEMA,
                    look::SHELL_SCHEMA,
                ]);
                println!("look: {} gtk={} icons={} shell={}", look.id, look.gtk, look.icons, look.shell);
                println!("look: after {}", desktop_state());
                println!("{}", look::LOOK_CHANGED_EN);
                println!("{}", look::LOOK_CHANGED_AR);
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("look: {id} failed: {error}");
                ExitCode::FAILURE
            }
        };
    }
    // The look a person chose, waiting for the next login. Written by the window and by
    // the theme run, and applied by --apply-pending below.
    if let Some(index) = arguments.iter().position(|value| value == "--pending") {
        let Some(id) = arguments.get(index + 1) else {
            eprintln!("--pending needs a look id, one of the ids in look::LOOKS");
            return ExitCode::FAILURE;
        };
        return match look::write_pending(id) {
            Ok(()) => {
                println!("pending: written {id}");
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("pending: {id} failed: {error}");
                ExitCode::FAILURE
            }
        };
    }
    // What the login runs, as early as the session allows: the look chosen before this
    // login, applied once and then forgotten. A look that fails says so and is not put
    // back, because a failure that retries on every login is a failure nobody can see.
    if arguments.iter().any(|value| value == "--apply-pending") {
        return match look::take_pending() {
            None => {
                println!("pending: nothing waiting");
                ExitCode::SUCCESS
            }
            Some(id) => match look::apply(&id) {
                Ok(look) => {
                    look::flush(&[
                        look::INTERFACE_SCHEMA,
                        look::USER_THEME_SCHEMA,
                        look::DASH_TO_PANEL_SCHEMA,
                        look::ARCMENU_SCHEMA,
                        look::DOCK_SCHEMA,
                        look::SHELL_SCHEMA,
                    ]);
                    println!(
                        "pending: applied {} gtk={} icons={} shell={}",
                        look.id, look.gtk, look.icons, look.shell
                    );
                    println!("pending: after {}", desktop_state());
                    ExitCode::SUCCESS
                }
                Err(error) => {
                    eprintln!("pending: {id} failed: {error}");
                    ExitCode::FAILURE
                }
            },
        };
    }
    if let Some(index) = arguments.iter().position(|value| value == "--icons") {
        let Some(name) = arguments.get(index + 1) else {
            eprintln!("--icons needs an icon set name");
            return ExitCode::FAILURE;
        };
        return match look::set_icons(name) {
            Ok(()) => {
                look::flush(&[look::INTERFACE_SCHEMA]);
                println!("icons: {name}");
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("icons: {name} failed: {error}");
                ExitCode::FAILURE
            }
        };
    }
    // `--page N` opens the window on that page. It is taken out of the arguments
    // before the application parses them: GApplication refuses an option it does not
    // know, so `moalgebry-settings --page 7` said "Unknown option --page" and exited
    // without a window - run 53028614426 filed seven frames of the installer and no
    // settings window at all.
    let mut kept: Vec<String> = Vec::new();
    let mut wanted: Option<usize> = None;
    let mut rest = arguments.iter();
    while let Some(argument) = rest.next() {
        if argument == "--page" {
            wanted = rest.next().and_then(|value| value.parse::<usize>().ok());
            continue;
        }
        kept.push(argument.clone());
    }
    let _ = OPEN_PAGE.set(wanted);
    let app = adw::Application::builder().application_id(APP_ID).build();
    app.connect_activate(build_window);
    app.run_with_args(&kept);
    ExitCode::SUCCESS
}
