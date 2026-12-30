//! Set the desktop's look from a script or another program.
//!
//! The welcome window and the settings app both need the same answer to "what is
//! a look and how is one applied". This program is that answer, reachable from
//! outside either of them, so a look set from a terminal and a look set from a
//! window cannot drift apart.
//!
//! `apply` changes the look now, exactly as the settings window does. It used to be
//! written for the next login because a live apply emptied the bar of its applications;
//! that was one wrong value in the panel's element positions, and with the value right a
//! live apply keeps the bar whole (run 52673599756).
//!
//! Exit codes: 0 done, 1 could not be done, 2 nothing was asked for, 3 the
//! session is showing a look this program does not know.

use std::process::ExitCode;

use moalgebry_settings::look;

fn usage() -> ExitCode {
    eprintln!(
        "usage: moalgebry-look <command>\n\
         \n\
         commands:\n\
         \x20 list       the looks installed on this machine, one per line: id, English name, Arabic name\n\
         \x20 current    the look the session is showing, as an id\n\
         \x20 apply ID   change the desktop to that look now"
    );
    ExitCode::from(2)
}

fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.first().map(String::as_str) {
        Some("list") => {
            for look in look::available() {
                println!("{}\t{}\t{}", look.id, look.name_en, look.name_ar);
            }
            ExitCode::SUCCESS
        }
        Some("current") => match look::current() {
            Some(look) => {
                println!("{}", look.id);
                ExitCode::SUCCESS
            }
            None => {
                eprintln!("moalgebry-look: this session is not showing a look this program knows");
                ExitCode::from(3)
            }
        },
        Some("apply") => match arguments.get(1) {
            Some(id) => match look::apply(id) {
                Ok(look) => {
                    println!("{}", look.id);
                    println!("{}", look::LOOK_CHANGED_EN);
                    println!("{}", look::LOOK_CHANGED_AR);
                    ExitCode::SUCCESS
                }
                Err(reason) => {
                    eprintln!("moalgebry-look: could not set the look: {reason}");
                    ExitCode::FAILURE
                }
            },
            None => usage(),
        },
        _ => usage(),
    }
}
