//! Commandes envoyées à l'instance en cours par un socket Unix. Wayland interdit aux applications
//! d'intercepter le clavier : le raccourci global se déclare dans le compositeur (Hyprland, Sway,
//! GNOME, KDE…) et y lance `wisperkit toggle`, `wisperkit press` / `release`, etc.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::mpsc;
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    /// Démarre ou arrête la dictée.
    Toggle,
    Start,
    Stop,
    /// Raccourci enfoncé : bascule ou démarre selon le mode choisi dans les réglages.
    Press,
    /// Raccourci relâché : arrête en mode « maintenir », ne fait rien en mode « bascule ».
    Release,
    Cancel,
    Settings,
    CopyLast,
    Status,
    Quit,
}

impl Command {
    pub const ALL: &'static [(&'static str, Command, &'static str)] = &[
        ("toggle", Command::Toggle, "start or stop dictation"),
        ("press", Command::Press, "shortcut pressed (toggles, or starts in hold mode)"),
        ("release", Command::Release, "shortcut released (stops in hold mode)"),
        ("start", Command::Start, "start listening"),
        ("stop", Command::Stop, "stop listening and transcribe"),
        ("cancel", Command::Cancel, "discard the current dictation"),
        ("settings", Command::Settings, "open the settings window"),
        ("copy-last", Command::CopyLast, "copy the last dictation to the clipboard"),
        ("status", Command::Status, "print the current state"),
        ("quit", Command::Quit, "quit WisperKit"),
    ];

    pub fn parse(word: &str) -> Option<Command> {
        Self::ALL.iter().find(|(name, _, _)| *name == word).map(|(_, c, _)| *c)
    }

    pub fn name(self) -> &'static str {
        Self::ALL.iter().find(|(_, c, _)| *c == self).map(|(n, _, _)| *n).unwrap()
    }
}

/// Envoie une commande à l'instance en cours et renvoie sa réponse (None : aucune instance).
pub fn send(path: &Path, command: Command) -> Option<String> {
    let mut stream = UnixStream::connect(path).ok()?;
    stream.set_read_timeout(Some(Duration::from_secs(3))).ok()?;
    writeln!(stream, "{}", command.name()).ok()?;
    let mut reply = String::new();
    BufReader::new(stream).read_line(&mut reply).ok()?;
    Some(reply.trim_end().to_string())
}

pub type Reply = mpsc::Sender<String>;

/// Écoute les commandes ; `handle` les transmet au fil de l'interface avec de quoi répondre.
pub fn serve(path: &Path, handle: impl Fn(Command, Reply) + Send + 'static) -> std::io::Result<()> {
    // Un socket laissé par une instance plantée n'accepte plus de connexion : on le remplace.
    if path.exists() && UnixStream::connect(path).is_err() {
        std::fs::remove_file(path)?;
    }
    let listener = UnixListener::bind(path)?;
    std::thread::Builder::new().name("ipc".into()).spawn(move || {
        for stream in listener.incoming().flatten() {
            let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
            let mut line = String::new();
            let mut reader = BufReader::new(&stream);
            if reader.read_line(&mut line).is_err() {
                continue;
            }
            let answer = match Command::parse(line.trim()) {
                Some(command) => {
                    let (tx, rx) = mpsc::channel();
                    handle(command, tx);
                    rx.recv_timeout(Duration::from_secs(2)).unwrap_or_else(|_| "ok".into())
                }
                None => format!("error: unknown command '{}'", line.trim()),
            };
            let _ = writeln!(&stream, "{answer}");
        }
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip_over_socket() {
        let path = std::env::temp_dir().join(format!("wk-ipc-{}.sock", std::process::id()));
        serve(&path, |command, reply| {
            reply.send(format!("got {}", command.name())).unwrap();
        })
        .unwrap();
        assert_eq!(send(&path, Command::Toggle).as_deref(), Some("got toggle"));
        assert_eq!(Command::parse("copy-last"), Some(Command::CopyLast));
        assert_eq!(Command::parse("nope"), None);
        std::fs::remove_file(path).ok();
    }
}
