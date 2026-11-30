//! Réglages persistés dans ~/.config/wisperkit/settings.json (mêmes que macOS et Windows).

use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

use crate::{log, models::WhisperModel};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum TriggerMode {
    Toggle,
    Hold,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default, rename_all = "PascalCase")]
pub struct Settings {
    pub model_id: String,
    /// "auto" par défaut : le texte sort dans la langue parlée.
    pub dictation_language: String,
    pub translate_to_english: bool,
    pub interface_language: String,
    pub auto_insert: bool,
    pub never_use_clipboard: bool,
    pub restore_clipboard: bool,
    pub sounds: bool,
    pub show_indicator: bool,
    pub mode: TriggerMode,
    pub escape_cancels: bool,
    pub onboarded: bool,
    /// Carte graphique via Vulkan. Coupé automatiquement après un plantage du pilote.
    pub use_gpu: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            model_id: WhisperModel::default_model().id.into(),
            dictation_language: "auto".into(),
            translate_to_english: false,
            interface_language: default_interface_language(),
            auto_insert: true,
            never_use_clipboard: false,
            restore_clipboard: true,
            sounds: true,
            show_indicator: true,
            mode: TriggerMode::Toggle,
            escape_cancels: true,
            onboarded: false,
            use_gpu: true,
        }
    }
}

/// Français si la session est en français, anglais sinon.
fn default_interface_language() -> String {
    let lang = std::env::var("LC_ALL")
        .ok()
        .filter(|v| !v.is_empty())
        .or_else(|| std::env::var("LC_MESSAGES").ok().filter(|v| !v.is_empty()))
        .or_else(|| std::env::var("LANG").ok())
        .unwrap_or_default();
    if lang.starts_with("fr") { "fr".into() } else { "en".into() }
}

impl Settings {
    pub fn default_path() -> PathBuf {
        paths::config().join("settings.json")
    }

    pub fn load(path: &Path) -> Self {
        match std::fs::read_to_string(path) {
            Ok(text) => serde_json::from_str(&text).unwrap_or_else(|e| {
                log::write(&format!("réglages illisibles, valeurs par défaut : {e}"));
                Self::default()
            }),
            Err(_) => Self::default(),
        }
    }

    pub fn save(&self, path: &Path) -> std::io::Result<()> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let tmp = path.with_extension("json.tmp");
        std::fs::write(&tmp, serde_json::to_string_pretty(self)?)?;
        std::fs::rename(tmp, path)
    }
}

pub mod paths {
    use std::path::PathBuf;

    /// ~/.config/wisperkit (réglages).
    pub fn config() -> PathBuf {
        dirs::config_dir().unwrap_or_else(|| PathBuf::from(".")).join("wisperkit")
    }

    /// ~/.local/share/wisperkit (modèles, journal).
    pub fn data() -> PathBuf {
        dirs::data_dir().unwrap_or_else(|| PathBuf::from(".")).join("wisperkit")
    }

    /// Socket de commande ($XDG_RUNTIME_DIR/wisperkit.sock).
    pub fn socket() -> PathBuf {
        dirs::runtime_dir().unwrap_or_else(std::env::temp_dir).join("wisperkit.sock")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_tolerates_missing_keys() {
        let dir = std::env::temp_dir().join(format!("wk-settings-{}", std::process::id()));
        let path = dir.join("settings.json");
        let mut s = Settings::default();
        s.mode = TriggerMode::Hold;
        s.dictation_language = "fr".into();
        s.save(&path).unwrap();
        let back = Settings::load(&path);
        assert_eq!(back.mode, TriggerMode::Hold);
        assert_eq!(back.dictation_language, "fr");

        std::fs::write(&path, r#"{"Sounds": false}"#).unwrap();
        let partial = Settings::load(&path);
        assert!(!partial.sounds);
        assert!(partial.auto_insert);
        std::fs::remove_dir_all(dir).ok();
    }
}
