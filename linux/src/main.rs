//! WisperKit pour Linux : dictée Whisper privée, sur l'ordinateur. Un raccourci, tu parles,
//! le texte s'écrit au curseur.
//!
//! `wisperkit` lance l'app (icône dans la barre système) ; `wisperkit toggle`, `press`,
//! `release`, `cancel`… pilotent l'instance en cours (à lier à un raccourci du bureau).

mod app;
mod audio;
mod hud;
mod i18n;
mod insert;
mod ipc;
mod log;
mod models;
mod prefs;
mod settings;
mod text;
mod transcriber;
mod tray;

use adw::prelude::*;
use ipc::Command;

const APP_ID: &str = "com.eldriic.WisperKit";

fn usage() {
    println!("WisperKit {} — private, on-device dictation\n", env!("CARGO_PKG_VERSION"));
    println!("Usage: wisperkit [--background]     start WisperKit (or open its settings if it is running)");
    println!("       wisperkit <command>\n\nCommands:");
    for (name, _, help) in Command::ALL {
        println!("  {name:<10} {help}");
    }
    println!("\nBind `wisperkit toggle` (or `press` / `release` for hold mode) to a shortcut in your desktop.");
}

fn main() -> std::process::ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let socket = settings::paths::socket();
    let mut background = false;
    match args.first().map(String::as_str) {
        None => {}
        Some("--background") => background = true,
        Some("-h" | "--help" | "help") => {
            usage();
            return 0.into();
        }
        Some("-V" | "--version") => {
            println!("wisperkit {}", env!("CARGO_PKG_VERSION"));
            return 0.into();
        }
        Some(word) => {
            let Some(command) = Command::parse(word) else {
                eprintln!("wisperkit: unknown command '{word}'\n");
                usage();
                return 2.into();
            };
            return match ipc::send(&socket, command) {
                Some(reply) => {
                    if command == Command::Status || reply.starts_with("error") {
                        println!("{reply}");
                    }
                    0.into()
                }
                None if command == Command::Quit || command == Command::Status => {
                    println!("WisperKit is not running.");
                    if command == Command::Status { 1.into() } else { 0.into() }
                }
                None => {
                    // Raccourci pressé alors que l'app ne tourne pas : on la lance.
                    eprintln!("WisperKit is not running: starting it. The model loads in a few seconds.");
                    let _ = std::process::Command::new(std::env::current_exe().unwrap())
                        .arg("--background")
                        .stdin(std::process::Stdio::null())
                        .stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null())
                        .spawn();
                    1.into()
                }
            };
        }
    }

    // Une seule instance : une seconde ouverture affiche les réglages de la première.
    if ipc::send(&socket, Command::Status).is_some() {
        if !background {
            ipc::send(&socket, Command::Settings);
        }
        return 0.into();
    }

    let application =
        adw::Application::builder().application_id(APP_ID).flags(gtk::gio::ApplicationFlags::NON_UNIQUE).build();
    let hold = std::cell::RefCell::new(None);
    application.connect_activate(move |application| {
        if hold.borrow().is_some() {
            return;
        }
        // L'app vit dans la barre système : elle ne quitte pas quand la dernière fenêtre se ferme.
        hold.replace(Some(application.hold()));
        let shell = app::Shell::new(application.clone());
        let tx = shell.app.borrow().tx.clone();
        if let Err(e) = ipc::serve(&socket, move |command, reply| {
            let _ = tx.send_blocking(app::Msg::Command(command, Some(reply)));
        }) {
            log::write(&format!("socket de commande indisponible : {e}"));
            eprintln!("wisperkit: cannot listen on {}: {e}", socket.display());
        }
        let first_launch = !shell.app.borrow().settings.onboarded;
        if first_launch {
            shell.update(|s| s.onboarded = true);
            prefs::show(&shell, Some("shortcut"));
        } else if !background {
            prefs::show(&shell, None);
        }
        // Garde l'état vivant pour toute la durée de l'app.
        std::mem::forget(shell);
    });
    let code = application.run_with_args::<&str>(&[]);
    let _ = std::fs::remove_file(settings::paths::socket());
    std::process::ExitCode::from(code.get())
}
