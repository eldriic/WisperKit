//! Écrit le texte dans l'application active. Wayland n'offre pas d'API commune pour simuler
//! le clavier : on passe par l'outil disponible (wtype sur les compositeurs wlroots comme
//! Hyprland ou Sway, ydotool partout via uinput, xdotool sous X11), et par wl-clipboard / xclip
//! pour le presse-papiers.

use std::io::Write;
use std::process::{Command, Stdio};
use std::time::Duration;

use crate::audio::which;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InsertionMethod {
    /// Presse-papiers + Ctrl+V, presse-papiers restauré ensuite.
    Paste,
    /// Frappe simulée : le presse-papiers n'est jamais touché.
    Type,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeliveryResult {
    Pasted,
    Typed,
    /// Laissé dans le presse-papiers seulement.
    ClipboardOnly,
    /// Ni inséré ni copié.
    NotInserted,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Keyboard {
    Wtype,
    Ydotool,
    Xdotool,
}

impl Keyboard {
    pub fn name(self) -> &'static str {
        match self {
            Keyboard::Wtype => "wtype",
            Keyboard::Ydotool => "ydotool",
            Keyboard::Xdotool => "xdotool",
        }
    }
}

fn wayland() -> bool {
    std::env::var_os("WAYLAND_DISPLAY").is_some()
}

fn desktop() -> String {
    std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase()
}

/// Outils de frappe utilisables, par ordre de préférence.
pub fn keyboards() -> Vec<Keyboard> {
    let mut list = Vec::new();
    if wayland() {
        // GNOME et KDE n'exposent pas le protocole « virtual keyboard » qu'utilise wtype.
        let d = desktop();
        if which("wtype") && !d.contains("gnome") && !d.contains("kde") {
            list.push(Keyboard::Wtype);
        }
        if which("ydotool") {
            list.push(Keyboard::Ydotool);
        }
        if std::env::var_os("DISPLAY").is_some() && which("xdotool") {
            // Applications XWayland seulement : dernier recours.
            list.push(Keyboard::Xdotool);
        }
    } else if which("xdotool") {
        list.push(Keyboard::Xdotool);
    } else if which("ydotool") {
        list.push(Keyboard::Ydotool);
    }
    list
}

pub fn clipboard_tool() -> Option<&'static str> {
    if wayland() {
        which("wl-copy").then_some("wl-copy")
    } else if which("xclip") {
        Some("xclip")
    } else {
        which("xsel").then_some("xsel")
    }
}

/// Paquets à installer pour que l'insertion fonctionne, s'il en manque.
pub fn missing_tools() -> Vec<&'static str> {
    let mut missing = Vec::new();
    if keyboards().is_empty() {
        let d = desktop();
        missing.push(if !wayland() {
            "xdotool"
        } else if d.contains("gnome") || d.contains("kde") {
            "ydotool"
        } else {
            "wtype"
        });
    }
    if clipboard_tool().is_none() {
        missing.push(if wayland() { "wl-clipboard" } else { "xclip" });
    }
    missing
}

fn run(program: &str, args: &[&str]) -> bool {
    Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn output(program: &str, args: &[&str]) -> Option<Vec<u8>> {
    let out = Command::new(program).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    out.status.success().then_some(out.stdout)
}

// ---- Presse-papiers ----

struct SavedClipboard {
    mime: String,
    data: Vec<u8>,
}

fn read_clipboard() -> Option<SavedClipboard> {
    match clipboard_tool()? {
        "wl-copy" => {
            let types = String::from_utf8(output("wl-paste", &["--list-types"])?).ok()?;
            let types: Vec<&str> = types.lines().collect();
            let mime = ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain"]
                .into_iter()
                .find(|t| types.contains(t))
                .or_else(|| types.first().copied())?
                .to_string();
            let data = output("wl-paste", &["--no-newline", "--type", &mime])?;
            Some(SavedClipboard { mime, data })
        }
        "xclip" => {
            let data = output("xclip", &["-selection", "clipboard", "-o"])?;
            Some(SavedClipboard { mime: "text/plain".into(), data })
        }
        _ => {
            let data = output("xsel", &["--clipboard", "--output"])?;
            Some(SavedClipboard { mime: "text/plain".into(), data })
        }
    }
}

fn write_clipboard(data: &[u8], mime: Option<&str>) -> bool {
    let Some(tool) = clipboard_tool() else { return false };
    let mut command = Command::new(tool);
    match tool {
        "wl-copy" => {
            if let Some(mime) = mime {
                command.args(["--type", mime]);
            }
        }
        "xclip" => {
            command.args(["-selection", "clipboard"]);
            if let Some(mime) = mime {
                command.args(["-t", mime]);
            }
        }
        _ => {
            command.args(["--clipboard", "--input"]);
        }
    }
    let Ok(mut child) = command.stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() else {
        return false;
    };
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(data);
    }
    // wl-copy et xclip restent en arrière-plan pour servir le presse-papiers ; le premier processus rend la main.
    child.wait().map(|s| s.success()).unwrap_or(false)
}

/// Copie du texte pour l'utilisateur (menu « Dernière dictée »).
pub fn set_clipboard_text(text: &str) -> bool {
    let mime = (clipboard_tool() == Some("wl-copy")).then_some("text/plain;charset=utf-8");
    write_clipboard(text.as_bytes(), mime)
}

// ---- Clavier ----

const TERMINALS: &[&str] = &[
    "kitty",
    "alacritty",
    "foot",
    "footclient",
    "wezterm",
    "org.wezfurlong.wezterm",
    "ghostty",
    "com.mitchellh.ghostty",
    "gnome-terminal",
    "org.gnome.terminal",
    "org.gnome.console",
    "org.gnome.ptyxis",
    "ptyxis",
    "konsole",
    "org.kde.konsole",
    "xterm",
    "urxvt",
    "terminator",
    "tilix",
    "com.gexperts.tilix",
    "xfce4-terminal",
    "lxterminal",
    "st",
    "st-256color",
    "warp",
    "dev.warp.warp",
    "blackbox",
    "com.raggesilver.blackbox",
    "rio",
];

/// Les terminaux collent avec Ctrl+Maj+V (Ctrl+V y envoie un caractère de contrôle).
fn active_window_is_terminal() -> bool {
    let class = if std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some() {
        output("hyprctl", &["activewindow", "-j"])
            .and_then(|o| serde_json::from_slice::<serde_json::Value>(&o).ok())
            .and_then(|v| v.get("class").and_then(|c| c.as_str()).map(str::to_lowercase))
    } else if !wayland() && which("xdotool") {
        output("xdotool", &["getactivewindow", "getwindowclassname"])
            .map(|o| String::from_utf8_lossy(&o).trim().to_lowercase())
    } else {
        None
    };
    class.is_some_and(|c| TERMINALS.contains(&c.as_str()))
}

fn send_paste(keyboard: Keyboard, terminal: bool) -> bool {
    match (keyboard, terminal) {
        (Keyboard::Wtype, false) => run("wtype", &["-M", "ctrl", "v", "-m", "ctrl"]),
        (Keyboard::Wtype, true) => run("wtype", &["-M", "ctrl", "-M", "shift", "v", "-m", "shift", "-m", "ctrl"]),
        // Codes evdev : 29 Ctrl gauche, 42 Maj gauche, 47 V.
        (Keyboard::Ydotool, false) => run("ydotool", &["key", "29:1", "47:1", "47:0", "29:0"]),
        (Keyboard::Ydotool, true) => run("ydotool", &["key", "29:1", "42:1", "47:1", "47:0", "42:0", "29:0"]),
        (Keyboard::Xdotool, false) => run("xdotool", &["key", "--clearmodifiers", "ctrl+v"]),
        (Keyboard::Xdotool, true) => run("xdotool", &["key", "--clearmodifiers", "ctrl+shift+v"]),
    }
}

fn type_text(keyboard: Keyboard, text: &str) -> bool {
    match keyboard {
        Keyboard::Wtype => run("wtype", &["--", text]),
        Keyboard::Ydotool => run("ydotool", &["type", "--key-delay", "2", "--", text]),
        Keyboard::Xdotool => run("xdotool", &["type", "--clearmodifiers", "--delay", "2", "--", text]),
    }
}

/// Livre le texte (bloquant : à appeler hors du fil de l'interface).
pub fn deliver(text: &str, auto_insert: bool, method: InsertionMethod, restore_clipboard: bool) -> DeliveryResult {
    let keyboards = keyboards();
    if auto_insert && method == InsertionMethod::Type {
        if keyboards.iter().any(|k| type_text(*k, text)) {
            return DeliveryResult::Typed;
        }
        return DeliveryResult::NotInserted;
    }
    if !auto_insert {
        if method == InsertionMethod::Type {
            return DeliveryResult::NotInserted;
        }
        return if set_clipboard_text(text) { DeliveryResult::ClipboardOnly } else { DeliveryResult::NotInserted };
    }

    let saved = if restore_clipboard { read_clipboard() } else { None };
    if !set_clipboard_text(text) {
        // Sans presse-papiers, la frappe reste possible.
        return if keyboards.iter().any(|k| type_text(*k, text)) {
            DeliveryResult::Typed
        } else {
            DeliveryResult::NotInserted
        };
    }
    std::thread::sleep(Duration::from_millis(60));
    let terminal = active_window_is_terminal();
    if !keyboards.iter().any(|k| send_paste(*k, terminal)) {
        return DeliveryResult::ClipboardOnly;
    }
    if let Some(saved) = saved {
        // Laisse à l'application le temps de lire le presse-papiers avant de le rendre.
        std::thread::sleep(Duration::from_millis(350));
        write_clipboard(&saved.data, Some(&saved.mime));
    }
    DeliveryResult::Pasted
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Écrit dans la fenêtre active : à lancer avec une zone de texte au premier plan.
    /// `cargo test -- --ignored inserts_into_focused_window`
    #[test]
    #[ignore]
    fn inserts_into_focused_window() {
        set_clipboard_text("presse-papiers d'origine");
        std::thread::sleep(Duration::from_millis(200));
        let pasted = deliver("Bonjour à tous, ça marche ✓ ", true, InsertionMethod::Paste, true);
        assert_eq!(pasted, DeliveryResult::Pasted);
        let typed = deliver("Tapé touche par touche : éàü", true, InsertionMethod::Type, true);
        assert_eq!(typed, DeliveryResult::Typed);
        std::thread::sleep(Duration::from_millis(300));
        let clip = read_clipboard().map(|c| String::from_utf8_lossy(&c.data).to_string());
        assert_eq!(clip.as_deref(), Some("presse-papiers d'origine"));
    }
}
