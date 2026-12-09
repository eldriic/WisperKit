import Foundation
import Testing
@testable import WisperKitCore

@Suite struct VocabularyTests {
    @Test func parsesTermsReplacementsAndComments() {
        let v = Vocabulary("""
        # outils SOC
        KQL
          Sentinel
        cool elle -> KQL
        edr => EDR
        eldric → eldriic

        """)
        #expect(v.terms == ["KQL", "Sentinel"])
        #expect(v.replacements.map(\.heard) == ["cool elle", "edr", "eldric"])
        #expect(v.replacements.map(\.written) == ["KQL", "EDR", "eldriic"])
    }

    @Test func emptyTextIsEmpty() {
        #expect(Vocabulary("").isEmpty)
        #expect(Vocabulary("# rien\n\n  ").isEmpty)
        #expect(Vocabulary().prompt == nil)
    }

    @Test func replacementWithoutHeardSideIsIgnored() {
        #expect(Vocabulary("-> KQL").isEmpty)
    }

    @Test func promptIsBounded() {
        let v = Vocabulary((1...200).map { "mot\($0)" }.joined(separator: "\n"))
        #expect((v.prompt?.count ?? 0) <= Vocabulary.promptLimit)
    }
}

/// Cas de SpeechTrimmer : voir ParityTests (Tests/Fixtures/parity.json).
@Suite struct SpeechTrimmerTests {
    static func tone(_ seconds: Double, amplitude: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { amplitude * sin(Float($0) * 0.2) }
    }
}

@MainActor
@Suite struct DictationVocabularyTests {
    final class Calls: @unchecked Sendable {
        var samples: [Int] = []
        var prompts: [String?] = []
    }

    @Test func appliesVocabularyAndPassesPrompt() async {
        let calls = Calls(), out = FakeOutput()
        var t = FakeTranscriber(text: " une requête kql sur l'edr ")
        t.onCall = { calls.samples.append($0); calls.prompts.append($1) }
        let c = DictationController(recorder: FakeRecorder(), transcriber: t, output: out)
        c.vocabulary = Vocabulary("KQL\nedr -> EDR")
        c.toggle(); c.toggle()
        await c.waitForCompletion()
        #expect(out.delivered == ["une requête KQL sur l'EDR"])
        #expect(calls.prompts == ["KQL, EDR"])
    }

    @Test func noVocabularyMeansNoPrompt() async {
        let calls = Calls()
        var t = FakeTranscriber()
        t.onCall = { calls.samples.append($0); calls.prompts.append($1) }
        let c = DictationController(recorder: FakeRecorder(), transcriber: t, output: FakeOutput())
        c.toggle(); c.toggle()
        await c.waitForCompletion()
        #expect(calls.prompts == [nil])
    }

    @Test func promptEchoIsNotPasted() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(), transcriber: FakeTranscriber(text: "KQL, Sentinel."),
                                    output: out)
        c.vocabulary = Vocabulary("KQL\nSentinel")
        var events: [String] = []
        c.onEvent = { events.append("\($0)") }
        c.toggle(); c.toggle()
        await c.waitForCompletion()
        #expect(out.delivered.isEmpty)
        #expect(events.last == "cancelled")
    }

    @Test func silentRecordingSkipsTranscription() async {
        let calls = Calls(), rec = FakeRecorder()
        rec.samples = [Float](repeating: 0, count: 16_000)
        var t = FakeTranscriber()
        t.onCall = { calls.samples.append($0); calls.prompts.append($1) }
        let c = DictationController(recorder: rec, transcriber: t, output: FakeOutput())
        var events: [String] = []
        c.onEvent = { events.append("\($0)") }
        c.toggle(); c.toggle()
        await c.waitForCompletion()
        #expect(calls.samples.isEmpty)
        #expect(c.state == .idle)
        #expect(events == ["started", "stopped", "cancelled"])
    }

    @Test func trimmedAudioIsSentToTranscriber() async {
        let calls = Calls(), rec = FakeRecorder()
        let quiet = SpeechTrimmerTests.tone(1, amplitude: 0.001)
        rec.samples = quiet + SpeechTrimmerTests.tone(1, amplitude: 0.2) + quiet
        var t = FakeTranscriber()
        t.onCall = { calls.samples.append($0); calls.prompts.append($1) }
        let c = DictationController(recorder: rec, transcriber: t, output: FakeOutput())
        c.toggle(); c.toggle()
        await c.waitForCompletion()
        #expect(calls.samples.count == 1)
        #expect(calls.samples[0] < rec.samples.count)
    }
}

@Suite struct AudioDevicesTests {
    /// Sur une machine sans micro (CI), la liste est vide : seule l'unicité des UID est vérifiée.
    @Test func inputsHaveUniqueNonEmptyIDs() {
        let inputs = AudioDevices.inputs()
        print("Micros : \(inputs.map(\.name))")
        #expect(Set(inputs.map(\.id)).count == inputs.count)
        #expect(inputs.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty })
        for device in inputs { #expect(AudioDevices.deviceID(forUID: device.id) != nil) }
    }
}
