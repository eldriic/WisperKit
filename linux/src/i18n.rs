//! Langue de l'interface (anglais par défaut). Les textes sources sont en anglais ;
//! les traductions françaises viennent des mêmes tables que macOS et Windows (fr.json),
//! complétées par les textes propres à Linux (fr.linux.json).

use std::cell::RefCell;
use std::collections::HashMap;

pub const LANGUAGES: &[(&str, &str)] = &[("en", "English"), ("fr", "Français")];

thread_local! {
    static TABLE: RefCell<(String, HashMap<String, String>)> = RefCell::new(("en".into(), HashMap::new()));
}

pub fn set_language(language: &str) {
    let known = if LANGUAGES.iter().any(|(id, _)| *id == language) { language } else { "en" };
    let table = if known == "fr" { load_fr() } else { HashMap::new() };
    TABLE.with(|t| *t.borrow_mut() = (known.to_string(), table));
}

pub fn language() -> String {
    TABLE.with(|t| t.borrow().0.clone())
}

fn load_fr() -> HashMap<String, String> {
    let mut table: HashMap<String, String> =
        serde_json::from_str(include_str!("../assets/fr.json")).unwrap_or_default();
    let linux: HashMap<String, String> =
        serde_json::from_str(include_str!("../assets/fr.linux.json")).unwrap_or_default();
    table.extend(linux);
    table
}

/// Texte traduit.
pub fn l(key: &str) -> String {
    TABLE.with(|t| t.borrow().1.get(key).cloned().unwrap_or_else(|| key.to_string()))
}

/// Texte traduit dont les %@ / %d sont remplis dans l'ordre (syntaxe des .strings Apple).
pub fn lf(key: &str, args: &[&dyn std::fmt::Display]) -> String {
    format(&l(key), args)
}

pub fn format(format: &str, args: &[&dyn std::fmt::Display]) -> String {
    let mut out = String::new();
    let mut next = 0;
    let mut chars = format.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '%' {
            match chars.peek() {
                Some('%') => {
                    out.push('%');
                    chars.next();
                    continue;
                }
                Some('@') | Some('d') if next < args.len() => {
                    out.push_str(&args[next].to_string());
                    next += 1;
                    chars.next();
                    continue;
                }
                _ => {}
            }
        }
        out.push(c);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_apple_placeholders() {
        assert_eq!(format("Downloading %d%%", &[&42]), "Downloading 42%");
        assert_eq!(format("Ready · %@", &[&"base"]), "Ready · base");
    }

    #[test]
    fn french_tables_parse() {
        set_language("fr");
        assert_eq!(l("Cancel"), "Annuler");
        assert_eq!(l("Start with your session"), "Lancer avec la session");
        set_language("en");
        assert_eq!(l("Cancel"), "Cancel");
    }
}
