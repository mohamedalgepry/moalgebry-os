// The same window the settings app would open, in Rust: a libadwaita
// application with one window, printing how long it took to reach a mapped
// window and then leaving. Nothing here ships.
use gtk::prelude::*;
use std::time::Instant;

fn main() {
    let started = Instant::now();
    let app = libadwaita::Application::builder()
        .application_id("org.moalgebry.Hello")
        .build();
    app.connect_activate(move |app| {
        let window = libadwaita::ApplicationWindow::builder()
            .application(app)
            .title("hello")
            .default_width(900)
            .default_height(600)
            .build();
        window.present();
        println!("mapped_ms={}", started.elapsed().as_millis());
        std::process::exit(0);
    });
    app.run();
}
