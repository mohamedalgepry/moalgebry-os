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
            "سطح المكتب بيتغير كله مع بعضه: الأيقونات والبار ونظام الألوان.",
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
            if let Err(reason) = look::apply(id) {
                // A look that could not be set says so, instead of leaving the
                // window showing a choice the desktop did not take.
                eprintln!("moalgebry-settings: {reason}");
                row_for_signal.set_subtitle(&reason);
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
                scheme_row_for_signal.set_subtitle(&reason);
            }
        }
    });
    group.add(&scheme_row);

    page.add(&group);
    page
}

fn build_window(app: &adw::Application) {
    let window = adw::PreferencesWindow::builder()
        .application(app)
        .title(tr("Moalgebry Settings", "إعدادات Moalgebry"))
        .default_width(720)
        .default_height(560)
        .search_enabled(true)
        .build();
    window.add(&appearance_page());
    window.present();
}

fn main() -> ExitCode {
    let app = adw::Application::builder().application_id(APP_ID).build();
    app.connect_activate(build_window);
    app.run();
    ExitCode::SUCCESS
}
