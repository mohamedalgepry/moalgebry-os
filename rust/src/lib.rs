//! The parts of the settings app that are not a window.
//!
//! `look` is here rather than in either program because two programs set the
//! look: this app, and the welcome window. One implementation, called two ways,
//! so a look cannot mean two different things depending on which window set it.

pub mod look;
