//! Journal de diagnostic : ~/.local/share/wisperkit/wisperkit.log.
//! Ne contient jamais le texte dicté, seulement des longueurs et des états.

use std::io::Write;
use std::path::PathBuf;
use std::sync::Mutex;

const MAX_SIZE: u64 = 512 * 1024;
static LOCK: Mutex<()> = Mutex::new(());

pub fn path() -> PathBuf {
    crate::settings::paths::data().join("wisperkit.log")
}

pub fn write(message: &str) {
    let stamp = gtk::glib::DateTime::now_local()
        .and_then(|d| d.format("%Y-%m-%d %H:%M:%S.%f"))
        .map(|s| s.to_string())
        .unwrap_or_default();
    let stamp = stamp.get(..23).unwrap_or(&stamp).to_string();
    let line = format!("{stamp} {message}\n");
    if std::env::var_os("WISPERKIT_DEBUG").is_some() {
        eprint!("{line}");
    }
    let _guard = LOCK.lock();
    let path = path();
    // Le diagnostic ne doit jamais faire échouer l'app.
    let _ = (|| -> std::io::Result<()> {
        std::fs::create_dir_all(path.parent().unwrap())?;
        if std::fs::metadata(&path).map(|m| m.len() > MAX_SIZE).unwrap_or(false) {
            std::fs::remove_file(&path)?;
        }
        std::fs::OpenOptions::new().create(true).append(true).open(&path)?.write_all(line.as_bytes())
    })();
}
