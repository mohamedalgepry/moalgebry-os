//! The modules the settings app offers.
//!
//! Six are planned and three are here: appearance, memory, battery, services, cleanup
//! and updates. They are files in this crate, not crates of their own, because the
//! program is meant to stay small - a module that is a file can be read in one
//! sitting, and a crate per module would cost more build time than it saves.
//!
//! `services`, `updates` and `appimage` are wired in. The other three are added one at a time,
//! each one finished before the next starts, so that what is in the window is
//! always something that works.

pub mod appimage;
pub mod disks;
pub mod services;
pub mod updates;

use crate::SettingModule;

/// Every module the daemon will answer for, in the order the window shows them.
pub fn registry() -> Vec<Box<dyn SettingModule>> {
    vec![
        Box::new(services::Services),
        Box::new(updates::Updates),
        Box::new(appimage::AppImages::default()),
        Box::new(disks::Disks),
    ]
}

/// Look a module up by the name a caller sent over the bus.
pub fn by_name(name: &str) -> Option<Box<dyn SettingModule>> {
    registry().into_iter().find(|m| m.name() == name)
}

/// What the window shows before it asks anything: names and titles.
pub fn catalogue() -> serde_json::Value {
    serde_json::Value::Array(
        registry()
            .iter()
            .map(|m| serde_json::json!({ "name": m.name(), "title": m.title() }))
            .collect(),
    )
}
