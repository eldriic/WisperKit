import Foundation

/// Vocabulaire personnel, saisi en texte libre (une entrée par ligne) :
///   `KQL`                 → mot à reconnaître ; sa casse est rétablie dans le texte dicté
///   `cool elle -> KQL`    → remplacement (`->`, `=>` ou `→`), insensible à la casse, mot entier
///   `# commentaire`       → ignoré
/// Avec Whisper, les mots servent aussi d'amorce (prompt) pour orienter la reconnaissance ;
/// Parakeet n'a pas d'amorce, seuls les remplacements s'appliquent.
public struct Vocabulary: Equatable, Sendable {
    public struct Replacement: Equatable, Sendable {
        public var heard: String
        public var written: String
    }

    public private(set) var terms: [String] = []
    public private(set) var replacements: [Replacement] = []

    /// Taille maximale de l'amorce (Whisper accepte environ 220 jetons ; on reste large).
    static let promptLimit = 400
    static let separators = ["->", "=>", "→"]

    public init(_ text: String = "") {
        for line in text.split(whereSeparator: \.isNewline) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
            if let sep = Self.separators.compactMap({ entry.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                let heard = entry[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
                let written = entry[sep.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !heard.isEmpty else { continue }
                replacements.append(Replacement(heard: heard, written: written))
            } else {
                terms.append(entry)
            }
        }
    }

    public var isEmpty: Bool { terms.isEmpty && replacements.isEmpty }

    /// Amorce pour Whisper : les mots puis les formes écrites des remplacements, sans doublon.
    /// nil si rien à proposer.
    public var prompt: String? {
        var seen = Set<String>(), words: [String] = []
        for word in terms + replacements.map(\.written) where !word.isEmpty {
            if seen.insert(word.lowercased()).inserted { words.append(word) }
        }
        var out = ""
        for word in words {
            let next = out.isEmpty ? word : out + ", " + word
            if next.count > Self.promptLimit { break }
            out = next
        }
        return out.isEmpty ? nil : out
    }

    /// Applique remplacements puis casse des mots. Les remplacements les plus longs passent d'abord
    /// (« cool elle requête » avant « cool elle »).
    public func apply(to text: String) -> String {
        var out = text
        for r in replacements.sorted(by: { $0.heard.count > $1.heard.count }) {
            out = Self.replaceWholeWord(r.heard, with: r.written, in: out)
        }
        for term in terms {
            out = Self.replaceWholeWord(term, with: term, in: out)
        }
        if replacements.contains(where: \.written.isEmpty) {
            // Un mot supprimé laisse des espaces doubles ou un espace avant la ponctuation.
            out = out.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #" +([,.;:!?…])"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// Whisper recopie parfois son amorce quand il n'entend rien : ce texte-là n'est pas une dictée.
    public func isPromptEcho(_ text: String) -> Bool {
        guard let prompt else { return false }
        let strip = CharacterSet(charactersIn: " .,!…").union(.whitespacesAndNewlines)
        return text.lowercased().trimmingCharacters(in: strip) == prompt.lowercased().trimmingCharacters(in: strip)
    }

    /// Mot entier : pas de lettre ni de chiffre collé avant ou après (« KQL » ne touche pas « KQLs »).
    static func replaceWholeWord(_ word: String, with replacement: String, in text: String) -> String {
        let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: word) + #"(?![\p{L}\p{N}])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range,
                                              withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }
}
