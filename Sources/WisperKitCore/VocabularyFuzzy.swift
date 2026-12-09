import Foundation

/// Correspondance approximative des mots du vocabulaire. Parakeet n'a pas d'amorce : il écrit
/// « eldric », « kubernets » ou « charge b » au lieu de « eldriic », « Kubernetes », « ChargeBee ».
/// On rapproche donc les mots dictés (seuls ou par groupes de 2-3, pour un mot coupé en deux)
/// des mots du vocabulaire par distance d'édition, sans accents ni casse.
/// Volontairement prudent pour ne pas abîmer du français courant : mots de 5 lettres et plus,
/// 1 faute tolérée (2 à partir de 9 lettres), même première lettre (c/k/q équivalents),
/// et un simple ajout en fin de mot (pluriel, « sentinelle ») n'est pas corrigé.
/// Même règle sous Windows (`Vocabulary.Fuzzy.cs`).
extension Vocabulary {
    static let fuzzyMinLength = 5

    struct FuzzyTerm {
        let term: String
        let key: String
        let words: Int
    }

    /// Mots éligibles : lettres, chiffres, espaces et tirets seulement (« $HOME » ou « C++ » restent exacts).
    var fuzzyTerms: [FuzzyTerm] {
        terms.compactMap { term in
            guard term.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }) else { return nil }
            let key = Self.matchKey(term)
            guard key.count >= Self.fuzzyMinLength else { return nil }
            return FuzzyTerm(term: term, key: key,
                             words: term.split(whereSeparator: { $0 == " " || $0 == "-" }).count)
        }
    }

    /// Minuscules, sans accents, lettres et chiffres seulement.
    static func matchKey(_ s: String) -> String {
        String(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .filter { $0.isLetter || $0.isNumber })
    }

    static func maxDistance(_ length: Int) -> Int { length >= 9 ? 2 : 1 }

    static func sameStart(_ a: String, _ b: String) -> Bool {
        guard let x = a.first, let y = b.first else { return false }
        return x == y || ("ckq".contains(x) && "ckq".contains(y))
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Distance si `candidate` peut s'écrire `term`, sinon nil.
    static func fuzzyDistance(_ candidate: String, _ term: FuzzyTerm) -> Int? {
        let key = term.key
        guard candidate.count >= 4, abs(candidate.count - key.count) <= 2, sameStart(candidate, key) else { return nil }
        if candidate == key { return 0 }
        if candidate.hasPrefix(key) { return nil } // pluriel ou mot plus long : on n'y touche pas
        let d = levenshtein(candidate, key)
        return d <= maxDistance(key.count) ? d : nil
    }

    func applyFuzzy(to text: String) -> String {
        let candidates = fuzzyTerms
        guard !candidates.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"[\p{L}\p{N}]+"#) else { return text }
        let ns = text as NSString
        let tokens = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        /// Deux mots ne se rejoignent que séparés par un espace ou un tiret (jamais par une ponctuation).
        func joinable(_ left: NSRange, _ right: NSRange) -> Bool {
            let gap = ns.substring(with: NSRange(location: NSMaxRange(left), length: right.location - NSMaxRange(left)))
            return (1...2).contains(gap.count) && gap.allSatisfy { $0 == " " || $0 == "-" }
        }

        var out = "", cursor = 0, i = 0
        while i < tokens.count {
            var best: (end: Int, term: String, distance: Int)?
            for term in candidates {
                var key = ""
                for width in 1...min(term.words + 1, 3) where i + width <= tokens.count {
                    let last = i + width - 1
                    if width > 1, !joinable(tokens[last - 1], tokens[last]) { break }
                    key += Self.matchKey(ns.substring(with: tokens[last]))
                    guard let d = Self.fuzzyDistance(key, term) else { continue }
                    if best == nil || d < best!.distance || (d == best!.distance && i + width > best!.end) {
                        best = (i + width, term.term, d)
                    }
                }
            }
            if let best {
                out += ns.substring(with: NSRange(location: cursor, length: tokens[i].location - cursor)) + best.term
                cursor = NSMaxRange(tokens[best.end - 1])
                i = best.end
            } else {
                i += 1
            }
        }
        return out + ns.substring(from: cursor)
    }
}
