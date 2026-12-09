import Foundation

/// Vocabulaire personnel, stocké en texte (une entrée par ligne ; l'écran Réglages l'édite en liste via `Entry`) :
///   `KQL`                 → mot à reconnaître ; sa casse est rétablie dans le texte dicté
///   `cool elle -> KQL`    → remplacement (`->`, `=>` ou `→`), insensible à la casse, mot entier
///   `# commentaire`       → ignoré
/// Avec Whisper, les mots servent aussi d'amorce (prompt) pour orienter la reconnaissance ;
/// Parakeet n'a pas d'amorce : les mots lui sont appliqués après coup, y compris mal entendus (`VocabularyFuzzy.swift`).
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
        for entry in Self.entries(from: text) {
            if entry.removes || !entry.written.isEmpty {
                replacements.append(Replacement(heard: entry.heard, written: entry.removes ? "" : entry.written))
            } else {
                terms.append(entry.heard)
            }
        }
    }

    /// Une ligne du vocabulaire telle que l'affiche l'écran Réglages :
    /// « quand j'entends `heard` → écrire `written` » ; `written` vide = garder `heard` tel quel ;
    /// `removes` = retirer `heard` du texte.
    public struct Entry: Equatable, Sendable {
        public var heard: String
        public var written: String
        public var removes: Bool

        public init(heard: String, written: String = "", removes: Bool = false) {
            self.heard = heard
            self.written = written
            self.removes = removes
        }

        /// Forme texte de la ligne ; nil si rien n'est entendu (ligne en cours de saisie).
        var line: String? {
            let heard = heard.trimmingCharacters(in: .whitespaces)
            let written = written.trimmingCharacters(in: .whitespaces)
            guard !heard.isEmpty else { return nil }
            if removes { return heard + " ->" }
            if written.isEmpty || written == heard { return heard }
            return heard + " -> " + written
        }
    }

    /// Lit le texte libre : commentaires et lignes vides ignorés, séparateurs `->`, `=>` ou `→`.
    public static func entries(from text: String) -> [Entry] {
        var out: [Entry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
            if let sep = separators.compactMap({ entry.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                let heard = entry[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
                let written = entry[sep.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !heard.isEmpty else { continue }
                out.append(Entry(heard: heard, written: written, removes: written.isEmpty))
            } else {
                out.append(Entry(heard: entry))
            }
        }
        return out
    }

    /// Inverse de `entries(from:)` : une ligne par entrée, les lignes sans mot entendu sont omises.
    public static func text(from entries: [Entry]) -> String {
        entries.compactMap(\.line).joined(separator: "\n")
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

    /// Applique remplacements, casse des mots puis correspondance approximative (`VocabularyFuzzy.swift`). Les remplacements les plus longs passent d'abord
    /// (« cool elle requête » avant « cool elle »).
    public func apply(to text: String) -> String {
        var out = text
        for r in replacements.sorted(by: { $0.heard.count > $1.heard.count }) {
            out = Self.replaceWholeWord(r.heard, with: r.written, in: out)
        }
        for term in terms {
            out = Self.replaceWholeWord(term, with: term, in: out)
        }
        out = applyFuzzy(to: out)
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
