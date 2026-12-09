import Testing
@testable import WisperKitCore

@MainActor
@Suite struct TextInserterChunkTests {
    @Test func splitsBySize() {
        #expect(TextInserter.chunks(of: "abcdefgh", size: 3) == ["abc", "def", "gh"])
    }

    @Test func exactMultipleHasNoEmptyTail() {
        #expect(TextInserter.chunks(of: "abcdef", size: 3) == ["abc", "def"])
    }

    @Test func emptyTextGivesNoChunk() {
        #expect(TextInserter.chunks(of: "", size: 16).isEmpty)
    }

    @Test func neverSplitsAGraphemeCluster() {
        // « é » décomposé (e + accent combinant), emoji famille (ZWJ) et drapeau : un caractère chacun.
        let text = "e\u{301}👨‍👩‍👧🇫🇷x"
        let chunks = TextInserter.chunks(of: text, size: 1)
        #expect(chunks == ["e\u{301}", "👨‍👩‍👧", "🇫🇷", "x"])
        #expect(chunks.joined() == text)
    }

    @Test func roundTripsLongText() {
        let text = String(repeating: "Dictée éàü 🎙️ ", count: 40)
        #expect(TextInserter.chunks(of: text, size: 16).joined() == text)
        #expect(TextInserter.chunks(of: text, size: 16).allSatisfy { $0.count <= 16 })
    }
}
