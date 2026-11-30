//! Nettoyage de la sortie de Whisper et choix du décodage (mêmes règles que macOS et Windows).

/// Phrases « hallucinées » par Whisper sur du silence ; supprimées seulement si elles
/// constituent tout le texte, pour ne jamais tronquer une vraie dictée.
const HALLUCINATIONS: &[&str] = &[
    "sous-titres réalisés par la communauté d'amara.org",
    "sous-titrage st' 501",
    "sous-titrage société radio-canada",
    "merci d'avoir regardé cette vidéo",
    "merci d'avoir regardé",
    "merci de votre attention",
    "abonnez-vous",
    "thank you for watching",
    "thanks for watching",
    "you",
];

/// Retire les annotations non verbales ([Musique], (rires), *soupir*), compacte les espaces
/// et écarte les hallucinations connues.
pub fn clean(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut closing: Option<char> = None;
    for c in raw.chars() {
        match closing {
            Some(end) if c == end => {
                closing = None;
                out.push(' ');
            }
            Some(_) => {}
            None => match c {
                '[' => closing = Some(']'),
                '(' => closing = Some(')'),
                '*' => closing = Some('*'),
                _ => out.push(c),
            },
        }
    }
    // Une annotation jamais refermée n'en était pas une : on garde le texte tel quel.
    if closing.is_some() {
        out = raw.to_string();
    }
    let text = out.split_whitespace().collect::<Vec<_>>().join(" ");
    let key = text.to_lowercase().trim_matches(|c| c == ' ' || c == '.' || c == '!' || c == '…').to_string();
    if HALLUCINATIONS.contains(&key.as_str()) { String::new() } else { text }
}

/// Comment décoder : transcrire dans la langue parlée, ou traduire en anglais.
#[derive(Debug, PartialEq, Eq)]
pub struct DecodingPlan {
    pub translate_task: bool,
    /// `None` : détection automatique.
    pub language: Option<String>,
}

impl DecodingPlan {
    /// `large-v3-turbo` n'a pas été entraîné pour la tâche « translate » : on lui impose
    /// la sortie anglaise, ce qui le fait traduire en écrivant directement en anglais.
    pub fn make(language: &str, translate: bool, model_is_turbo: bool) -> Self {
        let source = (language != "auto").then(|| language.to_string());
        match (translate, model_is_turbo) {
            (false, _) => Self { translate_task: false, language: source },
            (true, true) => Self { translate_task: false, language: Some("en".into()) },
            (true, false) => Self { translate_task: true, language: source },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn removes_non_verbal_annotations() {
        assert_eq!(clean(" [Musique] Bonjour  (rires) à tous *soupir* "), "Bonjour à tous");
    }

    #[test]
    fn drops_hallucinations_only_when_alone() {
        assert_eq!(clean("Merci d'avoir regardé !"), "");
        assert_eq!(clean(" you. "), "");
        assert_eq!(clean("Thank you for watching my demo"), "Thank you for watching my demo");
    }

    #[test]
    fn keeps_unclosed_brackets() {
        assert_eq!(clean("a (b"), "a (b");
    }

    #[test]
    fn turbo_translates_by_forcing_english() {
        assert_eq!(
            DecodingPlan::make("fr", true, true),
            DecodingPlan { translate_task: false, language: Some("en".into()) }
        );
        assert_eq!(DecodingPlan::make("auto", true, false), DecodingPlan { translate_task: true, language: None });
        assert_eq!(DecodingPlan::make("auto", false, true), DecodingPlan { translate_task: false, language: None });
    }
}
