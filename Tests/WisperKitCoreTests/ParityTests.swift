import Foundation
import Testing
@testable import WisperKitCore

/// Cas partagés avec les tests Windows (ParityTests.cs) : Tests/Fixtures/parity.json.
/// Un cas ajouté là-bas est vérifié des deux côtés.
struct Parity: Decodable, Sendable {
    struct TextCase: Decodable, Sendable, CustomTestStringConvertible {
        var input: String
        var expected: String
        var testDescription: String { input.debugDescription }
    }
    struct CommandCase: Decodable, Sendable, CustomTestStringConvertible {
        var input: String
        var expected: String
        var undoPrevious: Bool?
        var testDescription: String { input.debugDescription }
    }
    struct VocabularyCase: Decodable, Sendable, CustomTestStringConvertible {
        var vocabulary: String
        var input: String
        var expected: String
        var testDescription: String { input.debugDescription }
    }
    struct PromptCase: Decodable, Sendable, CustomTestStringConvertible {
        var vocabulary: String
        var prompt: String?
        var testDescription: String { vocabulary.debugDescription }
    }
    struct EchoCase: Decodable, Sendable, CustomTestStringConvertible {
        var vocabulary: String
        var input: String
        var isEcho: Bool
        var testDescription: String { input.debugDescription }
    }
    struct LanguageCase: Decodable, Sendable, CustomTestStringConvertible {
        var requested: String?
        var supported: [String]
        var system: String?
        var expected: String
        var testDescription: String { "\(requested ?? "auto") / \(system ?? "-")" }
    }
    struct EntriesCase: Decodable, Sendable, CustomTestStringConvertible {
        struct Row: Decodable, Sendable {
            var heard: String
            var written: String
            var removes: Bool
        }
        var text: String
        var entries: [Row]
        var normalized: String
        var testDescription: String { text.debugDescription }
    }
    struct TrimCase: Decodable, Sendable, CustomTestStringConvertible {
        struct Segment: Decodable, Sendable {
            var seconds: Double
            var amplitude: Float
        }
        struct Range: Decodable, Sendable {
            var start: Int
            var end: Int
        }
        var name: String
        var segments: [Segment]
        /// nil : « silent ».
        var expected: Range?
        var testDescription: String { name }

        enum CodingKeys: String, CodingKey { case name, segments, expected }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            segments = try c.decode([Segment].self, forKey: .segments)
            if let word = try? c.decode(String.self, forKey: .expected) {
                guard word == "silent" else {
                    throw DecodingError.dataCorruptedError(forKey: .expected, in: c, debugDescription: word)
                }
                expected = nil
            } else {
                expected = try c.decode(Range.self, forKey: .expected)
            }
        }

        /// Même génération que ParityTests.cs : amplitude · sin(i · 0,2), i repartant de 0 à chaque segment.
        var samples: [Float] {
            segments.flatMap { s in (0..<Int(s.seconds * 16_000)).map { s.amplitude * sin(Float($0) * 0.2) } }
        }
    }

    var textCleaner: [TextCase]
    var voiceCommands: [CommandCase]
    var vocabulary: [VocabularyCase]
    var vocabularyPrompt: [PromptCase]
    var promptEcho: [EchoCase]
    var vocabularyEntries: [EntriesCase]
    var speechTrimmer: [TrimCase]
    var explicitLanguage: [LanguageCase]
    var dictationLanguages: [String]

    static let cases: Parity = {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/parity.json")
        do {
            return try JSONDecoder().decode(Parity.self, from: Data(contentsOf: url))
        } catch {
            fatalError("Lecture de \(url.path) impossible : \(error)")
        }
    }()
}

@Suite struct ParityTests {
    @Test(arguments: Parity.cases.textCleaner)
    func textCleaner(_ c: Parity.TextCase) {
        #expect(TextCleaner.clean(c.input) == c.expected)
    }

    @Test(arguments: Parity.cases.voiceCommands)
    func voiceCommands(_ c: Parity.CommandCase) {
        #expect(VoiceCommands.apply(c.input) == .init(text: c.expected, undoPrevious: c.undoPrevious ?? false))
    }

    @Test(arguments: Parity.cases.vocabulary)
    func vocabulary(_ c: Parity.VocabularyCase) {
        #expect(Vocabulary(c.vocabulary).apply(to: c.input) == c.expected)
    }

    @Test func dictationLanguages() {
        #expect(DictationLanguages.all.map(\.code) == Parity.cases.dictationLanguages)
    }

    @Test(arguments: Parity.cases.explicitLanguage)
    func explicitLanguage(_ c: Parity.LanguageCase) {
        #expect(ExplicitLanguage.resolve(c.requested, supported: c.supported, system: c.system) == c.expected)
    }

    @Test(arguments: Parity.cases.vocabularyPrompt)
    func vocabularyPrompt(_ c: Parity.PromptCase) {
        #expect(Vocabulary(c.vocabulary).prompt == c.prompt)
    }

    @Test(arguments: Parity.cases.promptEcho)
    func promptEcho(_ c: Parity.EchoCase) {
        #expect(Vocabulary(c.vocabulary).isPromptEcho(c.input) == c.isEcho)
    }

    @Test(arguments: Parity.cases.vocabularyEntries)
    func vocabularyEntries(_ c: Parity.EntriesCase) {
        let entries = Vocabulary.entries(from: c.text)
        #expect(entries == c.entries.map { Vocabulary.Entry(heard: $0.heard, written: $0.written, removes: $0.removes) })
        #expect(Vocabulary.text(from: entries) == c.normalized)
        // Le texte normalisé produit le même comportement que l'original.
        let before = Vocabulary(c.text), after = Vocabulary(c.normalized)
        #expect(after.prompt == before.prompt)
        let sample = "le edr et siem sur Sentinel, euh KQL"
        #expect(after.apply(to: sample) == before.apply(to: sample))
    }

    @Test(arguments: Parity.cases.speechTrimmer)
    func speechTrimmer(_ c: Parity.TrimCase) {
        let samples = c.samples
        let expected: SpeechTrimmer.Result = c.expected.map { .speech(Array(samples[$0.start..<$0.end])) } ?? .silent
        #expect(SpeechTrimmer.trim(samples) == expected)
    }
}
