import Foundation

/// Commandes dites pendant la dictée, en français et en anglais (mêmes règles que VoiceCommands.cs) :
///   « nouvelle ligne » / « à la ligne » / “new line”            → retour à la ligne
///   « nouveau paragraphe » / “new paragraph”                     → ligne vide
///   « virgule », « point d'interrogation », « point d'exclamation »,
///   “comma”, “question mark”, “exclamation mark/point”           → ponctuation, où qu'ils soient
///   « point », « deux points », “period”, “full stop”, “colon”  → ponctuation seulement en fin de phrase
///                                                                  (« le point clé » reste intact)
///   « supprime ça » / « efface ça » / “delete that” / “scratch that”
///       → efface ce qui précède dans la dictée ; dit seul, efface la dictée précédente.
public enum VoiceCommands {
    public struct Result: Equatable, Sendable {
        public var text: String
        /// La dictée ne contenait que « supprime ça » : effacer le texte inséré juste avant.
        public var undoPrevious: Bool
    }

    /// Marqueurs internes : ponctuation insérée par une commande, et majuscule à mettre ensuite.
    static let inserted = "\u{1F}"
    static let capitalize = "\u{1E}"

    static let deletePhrases = ["supprime ça", "supprime ca", "efface ça", "efface ca", "delete that", "scratch that"]
    static let paragraphPhrases = ["nouveau paragraphe", "new paragraph"]
    static let linePhrases = ["nouvelle ligne", "à la ligne", "a la ligne", "new line", "newline"]
    /// (mots, ponctuation, majuscule après)
    static let anywhere: [([String], String, Bool)] = [
        (["point d'interrogation", "point d’interrogation", "question mark"], "?", true),
        (["point d'exclamation", "point d’exclamation", "exclamation mark", "exclamation point"], "!", true),
        (["virgule", "comma"], ",", false),
        (["point-virgule", "point virgule", "semicolon"], ";", false),
    ]
    static let atEnd: [([String], String, Bool)] = [
        (["deux points", "deux-points", "colon"], ":", false),
        (["point final", "point", "period", "full stop"], ".", true),
    ]

    public static func apply(_ raw: String) -> Result {
        var text = raw
        // « supprime ça » : seul ce qui suit la dernière occurrence est gardé.
        if let range = lastMatch(of: deletePhrases, in: text) {
            let before = text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            text = String(text[range.upperBound...])
            let rest = finish(text)
            return Result(text: rest, undoPrevious: rest.isEmpty && before.isEmpty)
        }
        return Result(text: finish(text), undoPrevious: false)
    }

    private static func finish(_ input: String) -> String {
        var text = input
        let sep = #"[ \t]*"#
        let trailing = #"[.,;:!?]?[ \t]*"#
        // Retours à la ligne : virgule avant et ponctuation ajoutée par le modèle après sont retirées.
        text = replace(paragraphPhrases, in: text, before: #",?"# + sep, after: trailing, with: "\n\n" + capitalize)
        text = replace(linePhrases, in: text, before: #",?"# + sep, after: trailing, with: "\n" + capitalize)
        for (words, mark, cap) in anywhere {
            text = replace(words, in: text, before: #"[,.]?"# + sep, after: #"[.,]?"#,
                           with: inserted + mark + (cap ? capitalize : ""))
        }
        for (words, mark, cap) in atEnd {
            text = replace(words, in: text, before: #"[,.]?"# + sep, after: #"[.,!]?(?=[ \t]*(?:\n|\#(capitalize)|$))"#,
                           with: inserted + mark + (cap ? capitalize : ""))
        }
        // Espace après une ponctuation insérée, suivie d'un mot.
        text = text.replacingOccurrences(of: inserted + #"([,.;:!?])(\#(capitalize)?)[ \t]*(?=[\p{L}\p{N}«"])"#,
                                         with: inserted + "$1$2 ", options: .regularExpression)
        text = capitalizeMarked(text)
        text = text.replacingOccurrences(of: inserted, with: "")
        // Espaces en bord de ligne et en fin de texte.
        text = text.replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }

    /// Met en majuscule la première lettre qui suit chaque marqueur (en sautant espaces et retours).
    private static func capitalizeMarked(_ text: String) -> String {
        var out = "", pending = false
        for ch in text {
            if String(ch) == capitalize { pending = true; continue }
            if pending, ch.isLetter {
                out += ch.uppercased()
                pending = false
                continue
            }
            if pending, !(ch.isWhitespace || String(ch) == inserted || ch.isPunctuation) { pending = false }
            out.append(ch)
        }
        return out
    }

    private static func alternation(_ words: [String]) -> String {
        words.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #"[ \t]+"#) }
            .joined(separator: "|")
    }

    private static func replace(_ words: [String], in text: String, before: String, after: String,
                                with replacement: String) -> String {
        let pattern = before + #"(?<![\p{L}\p{N}])(?:"# + alternation(words) + #")(?![\p{L}\p{N}])"# + after
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    private static func lastMatch(of words: [String], in text: String) -> Range<String.Index>? {
        let pattern = #"(?<![\p{L}\p{N}])(?:"# + alternation(words) + #")(?![\p{L}\p{N}])[.!]?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else { return nil }
        return Range(match.range, in: text)
    }
}
