import Foundation
import Testing
@testable import WisperKitCore

/// Faux micro qui expose aussi ses échantillons pendant l'écoute (aperçu en direct).
@MainActor
final class LiveRecorder: AudioRecording {
    var samples: [Float] = (0..<32_000).map { 0.2 * sin(Float($0) * 0.2) }
    func start() throws {}
    func stop() -> [Float] { samples }
    func recentSamples(seconds: Double) -> [Float] { Array(samples.suffix(Int(seconds * 16_000))) }
}

final class Script: @unchecked Sendable {
    var texts: [String]
    var calls: [(language: String, translate: Bool)] = []
    init(_ texts: [String]) { self.texts = texts }
}

struct ScriptedTranscriber: Transcribing {
    let script: Script
    func transcribe(_ samples: [Float], language: String, translate: Bool, prompt: String?) async throws -> String {
        script.calls.append((language, translate))
        return script.texts.count > 1 ? script.texts.removeFirst() : script.texts[0]
    }
}

@MainActor
@Suite struct DictationFeaturesTests {
    func dictate(_ c: DictationController) async {
        c.toggle(); c.toggle()
        await c.waitForCompletion()
    }

    @Test func voiceCommandsAreApplied() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(), transcriber: FakeTranscriber(text: "Bonjour nouvelle ligne merci"),
                                    output: out)
        await dictate(c)
        #expect(out.delivered == ["Bonjour\nMerci"])
    }

    @Test func voiceCommandsCanBeTurnedOff() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(), transcriber: FakeTranscriber(text: "Bonjour nouvelle ligne merci"),
                                    output: out)
        c.voiceCommands = false
        await dictate(c)
        #expect(out.delivered == ["Bonjour nouvelle ligne merci"])
    }

    @Test func deleteThatErasesPreviousInsertion() async {
        let out = FakeOutput(), script = Script(["Bonjour Paul.", "Supprime ça."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        var events: [String] = []
        c.onEvent = { events.append("\($0)") }
        await dictate(c)
        await dictate(c)
        #expect(out.erased == ["Bonjour Paul.".count])
        #expect(c.history.isEmpty)
        #expect(events.last == "erased")
    }

    @Test func deleteThatDoesNothingWhenOnlyCopied() async {
        let out = FakeOutput(), script = Script(["Bonjour Paul.", "Supprime ça."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        c.autoPaste = false
        await dictate(c)
        await dictate(c)
        #expect(out.erased.isEmpty)
    }

    @Test func deleteThatExpires() async {
        let out = FakeOutput(), script = Script(["Bonjour Paul.", "Supprime ça."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        c.undoWindow = 0
        await dictate(c)
        try? await Task.sleep(for: .milliseconds(5))
        await dictate(c)
        #expect(out.erased.isEmpty)
    }

    @Test func historyKeepsFiveNewestWithoutDuplicates() async {
        let script = Script(["Un.", "Deux.", "Trois.", "Un.", "Quatre.", "Cinq.", "Six."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script),
                                    output: FakeOutput())
        for _ in 0..<7 { await dictate(c) }
        #expect(c.history == ["Six.", "Cinq.", "Quatre.", "Un.", "Trois."])
        #expect(c.lastText == "Six.")
        c.clearHistory()
        #expect(c.history.isEmpty)
    }

    @Test func reinsertDeliversAndMovesToTop() async {
        let out = FakeOutput(), script = Script(["Un.", "Deux."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        await dictate(c); await dictate(c)
        #expect(c.reinsert("Un.") == .pasted)
        #expect(out.delivered.last == "Un.")
        #expect(c.history == ["Un.", "Deux."])
    }

    @Test func profileOverridesLanguageTranslationAndMethod() async {
        let out = FakeOutput(), script = Script(["Hello."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        c.language = "fr"
        c.profileProvider = { AppProfile(id: "com.apple.Terminal", name: "Terminal", language: "en", translate: true,
                                         insertion: .type) }
        await dictate(c)
        #expect(script.calls.first?.language == "en")
        #expect(script.calls.first?.translate == true)
        #expect(out.methods == [.type])
        #expect(c.activeProfile?.name == "Terminal")
    }

    @Test func profileWithNilsKeepsGeneralSettings() async {
        let out = FakeOutput(), script = Script(["Salut."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        c.language = "fr"
        c.profileProvider = { AppProfile(id: "x", name: "X") }
        await dictate(c)
        #expect(script.calls.first?.language == "fr")
        #expect(out.methods == [.paste])
        #expect(out.submits == [nil])
    }

    @Test func profileSubmitKeyIsPassedButNotOnReinsert() async {
        let out = FakeOutput(), script = Script(["Envoie ça."])
        let c = DictationController(recorder: FakeRecorder(), transcriber: ScriptedTranscriber(script: script), output: out)
        c.profileProvider = { AppProfile(id: "com.tinyspeck.slackmacgap", name: "Slack", submit: .enter) }
        await dictate(c)
        _ = c.reinsert("Envoie ça.")
        #expect(out.submits == [.enter, nil])
    }

    @Test func profilesRoundTripAsJSON() {
        let list = [AppProfile(id: "com.tinyspeck.slackmacgap", name: "Slack", language: "fr", submit: .modifierEnter),
                    AppProfile(id: "com.apple.Terminal", name: "Terminal", translate: true, insertion: .type)]
        #expect(AppProfile.decodeList(AppProfile.encodeList(list)) == list)
        #expect(AppProfile.decodeList("pas du json").isEmpty)
        // Réglages enregistrés avant l'auto-envoi : la clé absente vaut « aucune touche ».
        #expect(AppProfile.decodeList(#"[{"id":"a","name":"A","language":"fr"}]"#).first?.submit == nil)
    }

    @Test func livePreviewShowsTextWhileRecording() async throws {
        let script = Script(["Bonjour virgule le monde"])
        let c = DictationController(recorder: LiveRecorder(), transcriber: ScriptedTranscriber(script: script),
                                    output: FakeOutput())
        c.previewInterval = .milliseconds(20)
        c.start()
        for _ in 0..<100 where c.liveText.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(c.liveText == "Bonjour, le monde")
        c.stop()
        #expect(c.liveText.isEmpty)
        await c.waitForCompletion()
    }

    @Test func livePreviewOffNeverTranscribesDuringRecording() async throws {
        let script = Script(["x"])
        let c = DictationController(recorder: LiveRecorder(), transcriber: ScriptedTranscriber(script: script),
                                    output: FakeOutput())
        c.previewInterval = .milliseconds(10)
        c.livePreview = false
        c.start()
        try await Task.sleep(for: .milliseconds(80))
        #expect(script.calls.isEmpty)
        c.cancel()
    }
}
