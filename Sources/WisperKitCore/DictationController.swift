import Foundation
import Observation

/// Machine à états de la dictée : repos → écoute → transcription → repos.
@MainActor
@Observable
public final class DictationController {
    public enum State: Equatable, Sendable {
        case idle
        case recording
        case transcribing
        case failed(String)
    }

    public enum Event: Sendable {
        case started, stopped, delivered(DeliveryResult), cancelled, failed
        /// « Supprime ça » : la dictée précédente a été effacée.
        case erased
    }

    public private(set) var state: State = .idle
    /// Dernières dictées livrées, la plus récente d'abord. En mémoire seulement : jamais écrites sur disque.
    public private(set) var history: [String] = []
    public var lastText: String? { history.first }
    public static let historyLimit = 5
    /// Aperçu de la transcription pendant l'écoute (vide hors écoute).
    public private(set) var liveText = ""
    /// Profil de l'app au premier plan au début de la dictée.
    public private(set) var activeProfile: AppProfile?

    // Réglages appliqués à chaque dictée (alimentés par l'app).
    public var language = "auto"
    /// Produit du texte anglais quelle que soit la langue parlée.
    public var translateToEnglish = false
    public var autoPaste = true
    public var insertionMethod: InsertionMethod = .paste
    public var restoreClipboard = true
    /// Dictées plus courtes ignorées (appui accidentel).
    public var minimumDuration: Double = 0.3
    /// Mots et remplacements personnels.
    public var vocabulary = Vocabulary()
    /// « nouvelle ligne », « virgule », « supprime ça »…
    public var voiceCommands = true
    /// Transcrit pendant l'écoute pour afficher un aperçu.
    public var livePreview = true
    /// Intervalle entre deux aperçus.
    public var previewInterval: Duration = .milliseconds(1200)
    /// Fournit le profil de l'app au premier plan (nil : réglages généraux).
    public var profileProvider: (() -> AppProfile?)?
    /// Délai pendant lequel « supprime ça » peut encore effacer la dictée précédente.
    public var undoWindow: TimeInterval = 120

    /// Notifié à chaque transition (sons, icône…).
    public var onEvent: ((Event) -> Void)?

    private let recorder: AudioRecording
    private let transcriber: Transcribing
    private let output: TextOutput
    private var task: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    /// Dernière insertion (caractères, instant), pour « supprime ça ».
    private var lastInsertion: (count: Int, at: Date)?

    public init(recorder: AudioRecording, transcriber: Transcribing, output: TextOutput) {
        self.recorder = recorder
        self.transcriber = transcriber
        self.output = output
    }

    public var isRecording: Bool { state == .recording }

    /// Niveau micro 0…1 pendant l'écoute (non observé : à lire à chaque image).
    public var audioLevel: Float { state == .recording ? recorder.level : 0 }

    // Réglages effectifs : le profil de l'app l'emporte sur les réglages généraux.
    var effectiveLanguage: String { activeProfile?.language ?? language }
    var effectiveTranslate: Bool { activeProfile?.translate ?? translateToEnglish }
    var effectiveMethod: InsertionMethod { activeProfile?.insertion ?? insertionMethod }

    /// Mode bascule : démarre, ou arrête et transcrit.
    public func toggle() {
        if state == .recording { stop() } else { start() }
    }

    public func start() {
        guard state != .recording, state != .transcribing else { return }
        do {
            activeProfile = profileProvider?()
            try recorder.start()
            state = .recording
            liveText = ""
            onEvent?(.started)
            if livePreview { startPreview() }
        } catch {
            fail(error)
        }
    }

    /// Arrête l'écoute et lance la transcription en tâche de fond.
    public func stop() {
        guard state == .recording else { return }
        stopPreview()
        let samples = recorder.stop()
        onEvent?(.stopped)

        guard Double(samples.count) / AudioRecorder.sampleRate >= minimumDuration else {
            state = .idle
            onEvent?(.cancelled)
            return
        }
        let speech: [Float]
        switch SpeechTrimmer.trim(samples) {
        case .silent:
            DiagnosticLog.write(String(format: "aucune voix détectée (%.1f s) : rien à transcrire",
                                       Double(samples.count) / AudioRecorder.sampleRate))
            state = .idle
            onEvent?(.cancelled)
            return
        case .speech(let kept):
            speech = kept
            if kept.count < samples.count {
                DiagnosticLog.write(String(format: "silences retirés : %.1f s → %.1f s",
                                           Double(samples.count) / AudioRecorder.sampleRate,
                                           Double(kept.count) / AudioRecorder.sampleRate))
            }
        }
        state = .transcribing
        let lang = effectiveLanguage, translate = effectiveTranslate, prompt = vocabulary.prompt
        task = Task { [transcriber] in
            do {
                let raw = try await transcriber.transcribe(speech, language: lang, translate: translate, prompt: prompt)
                self.finish(raw)
            } catch is CancellationError {
                self.state = .idle
            } catch {
                self.fail(error)
            }
        }
    }

    /// Abandonne l'écoute (Échap) sans rien transcrire.
    public func cancel() {
        switch state {
        case .recording:
            stopPreview()
            _ = recorder.stop()
        case .transcribing:
            task?.cancel()
        default:
            return
        }
        task = nil
        state = .idle
        onEvent?(.cancelled)
    }

    /// Réinitialise après une erreur affichée.
    public func dismissError() {
        if case .failed = state { state = .idle }
    }

    /// Attend la fin de la transcription en cours (tests).
    public func waitForCompletion() async {
        await task?.value
    }

    /// Réinsère une dictée de l'historique au curseur.
    @discardableResult
    public func reinsert(_ text: String) -> DeliveryResult {
        let result = output.deliver(text, autoInsert: true, method: insertionMethod, restoreClipboard: restoreClipboard,
                                    submit: nil)
        remember(text, result: result)
        return result
    }

    #if DEBUG
    /// Captures d'écran : historique et aperçu factices.
    public func seedForSnapshots(history: [String], liveText: String = "") {
        self.history = history
        self.liveText = liveText
    }
    #endif

    /// Vide l'historique (menu).
    public func clearHistory() {
        history.removeAll()
        lastInsertion = nil
    }

    /// Texte final : nettoyage, commandes vocales, vocabulaire. nil + undo pour « supprime ça » seul.
    func process(_ raw: String) -> (text: String, undo: Bool) {
        let cleaned = TextCleaner.clean(raw)
        if vocabulary.isPromptEcho(cleaned) { return ("", false) }
        var text = cleaned, undo = false
        if voiceCommands {
            let result = VoiceCommands.apply(text)
            text = result.text
            undo = result.undoPrevious
        }
        return (vocabulary.apply(to: text), undo)
    }

    private func finish(_ raw: String) {
        guard state == .transcribing else { return } // annulé entre-temps
        let (text, undo) = process(raw)
        state = .idle
        task = nil
        if undo {
            eraseLastInsertion()
            return
        }
        guard !text.isEmpty else {
            onEvent?(.cancelled)
            return
        }
        let result = output.deliver(text, autoInsert: autoPaste, method: effectiveMethod,
                                    restoreClipboard: restoreClipboard, submit: activeProfile?.submit)
        remember(text, result: result)
        onEvent?(.delivered(result))
    }

    private func remember(_ text: String, result: DeliveryResult) {
        history.removeAll { $0 == text }
        history.insert(text, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        lastInsertion = result == .pasted || result == .typed ? (text.count, Date()) : nil
    }

    /// « Supprime ça » : efface la dernière insertion si elle est récente.
    private func eraseLastInsertion() {
        guard let last = lastInsertion, Date().timeIntervalSince(last.at) <= undoWindow else {
            DiagnosticLog.write("« supprime ça » : rien de récent à effacer")
            onEvent?(.cancelled)
            return
        }
        output.erase(characters: last.count)
        lastInsertion = nil
        if !history.isEmpty { history.removeFirst() }
        DiagnosticLog.write("« supprime ça » : \(last.count) car. effacés")
        onEvent?(.erased)
    }

    // MARK: Aperçu en direct

    /// Transcrit périodiquement les 20 dernières secondes ; un seul aperçu à la fois.
    private func startPreview() {
        previewTask?.cancel()
        let interval = previewInterval
        previewTask = Task { [weak self, transcriber] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard let self, !Task.isCancelled, self.state == .recording else { return }
                let samples = self.recorder.recentSamples(seconds: 20)
                guard Double(samples.count) / AudioRecorder.sampleRate >= 1,
                      case .speech(let speech) = SpeechTrimmer.trim(samples) else { continue }
                let lang = self.effectiveLanguage, translate = self.effectiveTranslate
                let prompt = self.vocabulary.prompt
                guard let raw = try? await transcriber.transcribe(speech, language: lang, translate: translate,
                                                                  prompt: prompt),
                      !Task.isCancelled, self.state == .recording else { continue }
                self.liveText = self.process(raw).text
            }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        liveText = ""
    }

    private func fail(_ error: Error) {
        stopPreview()
        state = .failed(error.localizedDescription)
        task = nil
        onEvent?(.failed)
    }
}

/// Réglages propres à une app : nil = réglage général.
public struct AppProfile: Codable, Equatable, Identifiable, Sendable {
    /// Identifiant de bundle (macOS) ou nom de processus (Windows).
    public var id: String
    public var name: String
    public var language: String?
    public var translate: Bool?
    public var insertion: InsertionMethod?
    /// Touche après l'insertion (nil : aucune ; pas de réglage général, trop risqué partout).
    public var submit: SubmitKey?

    public init(id: String, name: String, language: String? = nil, translate: Bool? = nil,
                insertion: InsertionMethod? = nil, submit: SubmitKey? = nil) {
        self.id = id
        self.name = name
        self.language = language
        self.translate = translate
        self.insertion = insertion
        self.submit = submit
    }

    /// Liste persistée en JSON (réglages).
    public static func decodeList(_ json: String) -> [AppProfile] {
        (try? JSONDecoder().decode([AppProfile].self, from: Data(json.utf8))) ?? []
    }

    public static func encodeList(_ profiles: [AppProfile]) -> String {
        (try? String(decoding: JSONEncoder().encode(profiles), as: UTF8.self)) ?? "[]"
    }
}
