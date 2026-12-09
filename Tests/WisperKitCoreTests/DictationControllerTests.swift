import AppKit
import Foundation
import Testing
@testable import WisperKitCore

@MainActor
final class FakeRecorder: AudioRecording {
    var samples: [Float] = Array(repeating: 0.1, count: 16_000) // 1 s
    var startError: Error?
    private(set) var running = false

    func start() throws {
        if let startError { throw startError }
        running = true
    }

    func stop() -> [Float] {
        running = false
        return samples
    }
}

struct FakeTranscriber: Transcribing {
    var text = " Bonjour le monde. "
    var error: Error?
    var delay: Duration = .zero
    var onCall: (@Sendable (_ samples: Int, _ prompt: String?) -> Void)?

    func transcribe(_ samples: [Float], language: String, translate: Bool, prompt: String?) async throws -> String {
        onCall?(samples.count, prompt)
        try await Task.sleep(for: delay)
        if let error { throw error }
        return text
    }
}

@MainActor
final class FakeOutput: TextOutput {
    var delivered: [String] = []
    var methods: [InsertionMethod] = []
    var pastes = true

    var erased: [Int] = []
    func erase(characters: Int) { erased.append(characters) }

    var submits: [SubmitKey?] = []
    func deliver(_ text: String, autoInsert: Bool, method: InsertionMethod, restoreClipboard: Bool,
                 submit: SubmitKey?) -> DeliveryResult {
        delivered.append(text)
        methods.append(method)
        submits.append(submit)
        guard autoInsert && pastes else { return method == .type ? .notInserted : .clipboardOnly }
        return method == .type ? .typed : .pasted
    }
}

struct Boom: LocalizedError { var errorDescription: String? { "boum" } }

@MainActor
@Suite struct DictationControllerTests {
    @Test func toggleRecordsThenDeliversCleanText() async {
        let rec = FakeRecorder(), out = FakeOutput()
        let c = DictationController(recorder: rec, transcriber: FakeTranscriber(), output: out)
        var events: [String] = []
        c.onEvent = { events.append("\($0)") }

        c.toggle()
        #expect(c.state == .recording)
        #expect(rec.running)

        c.toggle()
        #expect(c.state == .transcribing)
        await c.waitForCompletion()

        #expect(c.state == .idle)
        #expect(out.delivered == ["Bonjour le monde."])
        #expect(c.lastText == "Bonjour le monde.")
        #expect(events == ["started", "stopped", "delivered(WisperKitCore.DeliveryResult.pasted)"])
    }

    @Test func tooShortRecordingIsIgnored() async {
        let rec = FakeRecorder(); rec.samples = Array(repeating: 0, count: 1_000)
        let out = FakeOutput()
        let c = DictationController(recorder: rec, transcriber: FakeTranscriber(), output: out)
        c.start(); c.stop()
        #expect(c.state == .idle)
        #expect(out.delivered.isEmpty)
    }

    @Test func cancelDuringRecordingDropsAudio() async {
        let rec = FakeRecorder(), out = FakeOutput()
        let c = DictationController(recorder: rec, transcriber: FakeTranscriber(), output: out)
        c.start(); c.cancel()
        #expect(c.state == .idle)
        #expect(!rec.running)
        #expect(out.delivered.isEmpty)
    }

    @Test func cancelDuringTranscriptionDeliversNothing() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(),
                                    transcriber: FakeTranscriber(delay: .milliseconds(200)), output: out)
        c.start(); c.stop()
        #expect(c.state == .transcribing)
        c.cancel()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(c.state == .idle)
        #expect(out.delivered.isEmpty)
    }

    @Test func transcriptionErrorSurfacesAndCanRestart() async {
        let c = DictationController(recorder: FakeRecorder(),
                                    transcriber: FakeTranscriber(error: Boom()), output: FakeOutput())
        c.start(); c.stop()
        await c.waitForCompletion()
        #expect(c.state == .failed("boum"))
        c.start()
        #expect(c.state == .recording)
    }

    @Test func microphoneErrorFails() {
        let rec = FakeRecorder(); rec.startError = AudioRecorderError.noInputDevice
        let c = DictationController(recorder: rec, transcriber: FakeTranscriber(), output: FakeOutput())
        c.start()
        #expect(c.state == .failed("No microphone available."))
    }

    @Test func hallucinationOnSilenceIsNotPasted() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(),
                                    transcriber: FakeTranscriber(text: " Merci d'avoir regardé ! "), output: out)
        c.start(); c.stop()
        await c.waitForCompletion()
        #expect(out.delivered.isEmpty)
        #expect(c.lastText == nil)
    }
}

/// Test d'intégration réel (télécharge le modèle base, ~140 Mo) :
/// `WK_INTEGRATION=1 swift test --filter Integration`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WK_INTEGRATION"] == "1"))
struct IntegrationTests {
    @Test func transcribesFrenchSpeech() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wk-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "phrase.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Thomas", "-o", wav.path, "--data-format=LEF32@16000",
                         "Bonjour, je veux créer une application de budget."]
        try say.run(); say.waitUntilExit()

        let samples = try Self.readFloats(wav)
        let t = Transcriber()
        try await t.load(.base)
        let clock = ContinuousClock()
        var text = ""
        let elapsed = try await clock.measure { text = try await t.transcribe(samples, language: "fr", translate: false) }
        print("Transcription (\(elapsed)): \(text)")
        #expect(TextCleaner.clean(text).lowercased().contains("budget"))
    }

    /// Amorce du vocabulaire passée à Whisper et silence ajouté autour de la voix, retiré par la VAD.
    @Test func promptAndSilenceTrimmingWithRealSpeech() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wk-vo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "phrase.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Thomas", "-o", wav.path, "--data-format=LEF32@16000",
                         "Je lance une requête dans Sentinel."]
        try say.run(); say.waitUntilExit()

        let silence = [Float](repeating: 0.0005, count: 32_000)
        let samples = silence + (try Self.readFloats(wav)) + silence
        guard case .speech(let kept) = SpeechTrimmer.trim(samples) else { Issue.record("voix non détectée"); return }
        print("VAD : \(samples.count) → \(kept.count) échantillons")
        #expect(kept.count < samples.count - 48_000)

        let vocabulary = Vocabulary("Sentinel\nKQL")
        let t = Transcriber()
        try await t.load(.base)
        let raw = try await t.transcribe(kept, language: "fr", translate: false, prompt: vocabulary.prompt)
        let text = vocabulary.apply(to: TextCleaner.clean(raw))
        print("Transcription avec amorce : \(text)")
        #expect(text.contains("Sentinel"))
        #expect(!vocabulary.isPromptEcho(text))
    }

    /// Tâche « translate » de Whisper (modèles non turbo) : parole française → texte anglais.
    @Test func translatesFrenchSpeechToEnglish() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wk-tr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "phrase.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Thomas", "-o", wav.path, "--data-format=LEF32@16000",
                         "Bonjour, je voudrais réserver une table pour ce soir."]
        try say.run(); say.waitUntilExit()
        let t = Transcriber()
        try await t.load(.base)
        let text = try await t.transcribe(try Self.readFloats(wav), language: "fr", translate: true)
        print("Traduction : \(text)")
        let lower = text.lowercased()
        #expect(lower.contains("table") && (lower.contains("hello") || lower.contains("would") || lower.contains("tonight")))
    }

    /// Parakeet Ultra (FluidAudio, ~630 Mo) : la traduction demandée est ignorée, le texte reste en français.
    @Test func parakeetTranscribesFrenchSpeech() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wk-pk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "phrase.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Thomas", "-o", wav.path, "--data-format=LEF32@16000",
                         "Bonjour, je veux créer une application de budget."]
        try say.run(); say.waitUntilExit()

        let t = Transcriber()
        try await t.load(.parakeet)
        let samples = try Self.readFloats(wav)
        let clock = ContinuousClock()
        var text = ""
        let elapsed = try await clock.measure { text = try await t.transcribe(samples, language: "fr", translate: true) }
        print("Parakeet (\(elapsed)): \(text)")
        #expect(TextCleaner.clean(text).lowercased().contains("budget"))
    }

    /// Cohere Transcribe 2.0 Nano (FluidAudio, ~530 Mo) : langue détectée (« auto »), pas de traduction.
    @Test func cohereTranscribesFrenchSpeech() async throws {
        let samples = try Self.speak("Bonjour, je veux créer une application de budget.")
        let t = Transcriber()
        try await t.load(.cohere)
        let clock = ContinuousClock()
        var text = ""
        let elapsed = try await clock.measure { text = try await t.transcribe(samples, language: "auto", translate: true) }
        print("Cohere (\(elapsed)): \(text)")
        #expect(TextCleaner.clean(text).lowercased().contains("budget"))
    }

    /// Canary 1B v2 (FluidAudio, ~600 Mo) : transcription en français, puis traduction vers l'anglais.
    @Test func canaryTranscribesAndTranslatesFrenchSpeech() async throws {
        let samples = try Self.speak("Bonjour, je voudrais réserver une table pour ce soir.")
        let t = Transcriber()
        try await t.load(.canary)
        let clock = ContinuousClock()
        var text = ""
        let elapsed = try await clock.measure { text = try await t.transcribe(samples, language: "fr", translate: false) }
        print("Canary (\(elapsed)): \(text)")
        #expect(text.lowercased().contains("réserver"))
        let english = try await t.transcribe(samples, language: "fr", translate: true)
        print("Canary, traduction : \(english)")
        #expect(english.lowercased().contains("table") && english.lowercased().contains("tonight"))
    }

    /// Voix de synthèse française en échantillons 16 kHz mono.
    static func speak(_ sentence: String) throws -> [Float] {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wk-say-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "phrase.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Thomas", "-o", wav.path, "--data-format=LEF32@16000", sentence]
        try say.run(); say.waitUntilExit()
        return try readFloats(wav)
    }

    static func readFloats(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        // Cherche le bloc « data » du WAV et lit le PCM float32 qui suit.
        guard let r = data.range(of: Data("data".utf8)) else { return [] }
        let start = r.upperBound + 4
        return data[start...].withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}

@Suite struct ModelStoreTests {
    @Test func partialDownloadIsNotInstalled() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "wk-ms-\(UUID().uuidString)")
        let folder = ModelStore.folder(for: .base, base: base)
        try FileManager.default.createDirectory(at: folder.appending(path: "AudioEncoder.mlmodelc"),
                                                withIntermediateDirectories: true)
        #expect(!ModelStore.isInstalled(.base, base: base))
        ModelStore.markInstalled(.base, base: base)
        #expect(ModelStore.isInstalled(.base, base: base))
        try ModelStore.remove(.base, base: base)
        #expect(!ModelStore.isInstalled(.base, base: base))
    }
}

@Suite struct LevelTests {
    @Test func silenceIsZeroAndLoudIsOne() {
        let silence = [Float](repeating: 0, count: 1600)
        let loud = (0..<1600).map { Float(sin(Double($0) * 0.1)) * 0.8 }
        let speech = (0..<1600).map { Float(sin(Double($0) * 0.1)) * 0.03 }
        silence.withUnsafeBufferPointer { #expect(SampleBuffer.normalizedLevel($0) == 0) }
        loud.withUnsafeBufferPointer { #expect(SampleBuffer.normalizedLevel($0) == 1) }
        speech.withUnsafeBufferPointer {
            let l = SampleBuffer.normalizedLevel($0)
            #expect(l > 0.2 && l < 0.8)
        }
    }
}

@MainActor
@Suite struct InsertionTests {
    @Test func typeModeIsPassedToOutput() async {
        let out = FakeOutput()
        let c = DictationController(recorder: FakeRecorder(), transcriber: FakeTranscriber(), output: out)
        c.insertionMethod = .type
        var result: DeliveryResult?
        c.onEvent = { if case .delivered(let r) = $0 { result = r } }
        c.start(); c.stop()
        await c.waitForCompletion()
        #expect(out.methods == [.type])
        #expect(result == .typed)
    }

    @Test func chunksNeverSplitCharacters() {
        let text = "Café 👩‍💻 déjà vu, ça marche ?"
        let parts = TextInserter.chunks(of: text, size: 4)
        #expect(parts.joined() == text)
        #expect(parts.allSatisfy { $0.count <= 4 })
    }

    @Test func transientClipboardIsMarked() {
        let pb = NSPasteboard(name: NSPasteboard.Name("wk-test-\(UUID().uuidString)"))
        TextInserter.write("secret", to: pb, transient: true)
        #expect(pb.string(forType: .string) == "secret")
        #expect(pb.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) == true)
        pb.releaseGlobally()
    }
}

@Suite struct DecodingPlanTests {
    @Test func transcribesInTheSpokenLanguageByDefault() {
        #expect(DecodingPlan.make(language: "auto", translate: false, modelIsTurbo: true)
                == DecodingPlan(translateTask: false, language: nil))
        #expect(DecodingPlan.make(language: "fr", translate: false, modelIsTurbo: false)
                == DecodingPlan(translateTask: false, language: "fr"))
    }

    @Test func translatesWithWhisperTaskWhenTheModelSupportsIt() {
        #expect(DecodingPlan.make(language: "auto", translate: true, modelIsTurbo: false)
                == DecodingPlan(translateTask: true, language: nil))
        #expect(DecodingPlan.make(language: "fr", translate: true, modelIsTurbo: false)
                == DecodingPlan(translateTask: true, language: "fr"))
    }

    @Test func turboForcesEnglishOutputInstead() {
        #expect(DecodingPlan.make(language: "fr", translate: true, modelIsTurbo: true)
                == DecodingPlan(translateTask: false, language: "en"))
    }

    @Test func modelWithoutTranslationTranscribesInTheSpokenLanguage() {
        #expect(DecodingPlan.make(language: "fr", translate: true, modelIsTurbo: false, modelCanTranslate: false)
                == DecodingPlan(translateTask: false, language: "fr"))
        #expect(DecodingPlan.make(language: "auto", translate: true, modelIsTurbo: false, modelCanTranslate: false)
                == DecodingPlan(translateTask: false, language: nil))
    }
}

@Suite struct ModelCatalogTests {
    @Test func onlyWhisperAndCanaryTranslate() {
        #expect(WhisperModel.all.filter { !$0.canTranslate } == [.parakeet, .cohere])
        #expect(WhisperModel.all.filter { $0.explicitLanguages != nil } == [.canary])
        #expect(WhisperModel.named("parakeet-ultra") == .parakeet)
    }

    /// Le turbo compressé doit garder la règle de traduction de turbo (détectée par « turbo » dans l'id)
    /// et avoir un id distinct, sinon il partagerait le dossier du turbo complet.
    @Test func compactTurboIsATurboWithItsOwnFolder() {
        #expect(WhisperModel.turboCompact.id.contains("turbo"))
        #expect(Set(WhisperModel.all.map(\.id)).count == WhisperModel.all.count)
        #expect(WhisperModel.named(WhisperModel.turboCompact.id) == .turboCompact)
        #expect(ModelStore.folder(for: .turboCompact) != ModelStore.folder(for: .turbo))
    }

    @Test func parakeetLivesInItsRepoFolder() {
        let base = URL(filePath: "/tmp/wk")
        // Dossier où FluidAudio range réellement le modèle (vérifié par un vrai téléchargement).
        #expect(ModelStore.folder(for: .parakeet, base: base).path
                == "/tmp/wk/models/FluidInference/parakeet-ultra")
        #expect(ModelStore.folder(for: .base, base: base).path
                == "/tmp/wk/models/argmaxinc/whisperkit-coreml/openai_whisper-base")
    }
}
