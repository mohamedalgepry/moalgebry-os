//! Set the desktop's look from a script or another program.
//!
//! The welcome window and the settings app both need the same answer to "what is
//! a look and how is one applied". This program is that answer, reachable from
//! outside either of them, so a look set from a terminal and a look set from a
//! window cannot drift apart.
//!
//! `apply` writes the choice for the next login, exactly as the settings window does,
//! and changes nothing in the running session: a look applied to a session that is
//! already running empties the bar of its applications. `apply-now` is the live path,
//! kept for the theme run that photographs looks, and for nothing a person does.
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
         \x20 apply ID   choose that look for the next login, changing nothing now\n\
         \x20 apply-now ID  write that look into this running session, for the theme run"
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
            Some(id) => match look::write_pending(id) {
                Ok(()) => {
                    println!("{id}");
                    println!("{}", look::PENDING_NOTICE_EN);
                    println!("{}", look::PENDING_NOTICE_AR);
                    ExitCode::SUCCESS
                }
                Err(reason) => {
                    eprintln!("moalgebry-look: could not choose the look: {reason}");
                    ExitCode::FAILURE
                }
            },
            None => usage(),
        },
        Some("apply-now") => match arguments.get(1) {
            Some(id) => match look::apply(id) {
                Ok(look) => {
                    println!("{}", look.id);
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
