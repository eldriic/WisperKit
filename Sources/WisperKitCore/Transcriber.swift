import Foundation
@preconcurrency import WhisperKit
@preconcurrency import FluidAudio

/// Moteur de transcription abstrait (permet de tester le contrôleur sans modèle).
public protocol Transcribing: Sendable {
    /// `language` : code ISO ou "auto" ; `translate` : produire du texte anglais quelle que soit la langue parlée ;
    /// `prompt` : mots du vocabulaire personnel, amorce de Whisper (ignorée par Parakeet).
    func transcribe(_ samples: [Float], language: String, translate: Bool, prompt: String?) async throws -> String
}

/// Comment décoder : transcrire dans la langue parlée, ou traduire en anglais.
public struct DecodingPlan: Equatable, Sendable {
    public var translateTask: Bool
    /// nil = langue détectée automatiquement.
    public var language: String?

    /// `large-v3-turbo` n'a pas été entraîné pour la tâche « translate » de Whisper : on lui impose
    /// alors la sortie anglaise (il traduit en écrivant directement en anglais), ce qui marche bien en pratique.
    /// Un modèle qui ne traduit pas (Parakeet) ignore la demande : il transcrit dans la langue parlée.
    public static func make(language: String, translate: Bool, modelIsTurbo: Bool,
                            modelCanTranslate: Bool = true) -> DecodingPlan {
        let source: String? = language == "auto" ? nil : language
        guard translate, modelCanTranslate else { return DecodingPlan(translateTask: false, language: source) }
        if modelIsTurbo { return DecodingPlan(translateTask: false, language: "en") }
        return DecodingPlan(translateTask: true, language: source)
    }
}

public enum TranscriberError: LocalizedError {
    case notLoaded

    public var errorDescription: String? {
        switch self {
        case .notLoaded: "The model is not loaded yet."
        }
    }
}

/// Enveloppe WhisperKit ou FluidAudio (Parakeet) : le modèle est chargé une fois puis gardé en mémoire,
/// ce qui supprime le temps de chargement à chaque dictée.
public actor Transcriber: Transcribing {
    private var pipe: WhisperKit?
    private var parakeet: AsrManager?
    public private(set) var loadedModel: WhisperModel?

    public init() {}

    /// Télécharge le modèle si besoin (progression 0…1), puis le charge.
    public func load(_ model: WhisperModel, base: URL = ModelStore.baseURL,
                     progress: (@Sendable (Double) -> Void)? = nil) async throws {
        if loadedModel == model, pipe != nil || parakeet != nil { return }
        unload()
        let folder = try await Self.download(model, base: base, progress: progress)
        switch model.engine {
        case .whisper:
            let config = WhisperKitConfig(modelFolder: folder.path, verbose: false, logLevel: .error,
                                          prewarm: true, load: true, download: false)
            pipe = try await WhisperKit(config)
        case .parakeet:
            // Chargement local uniquement : aucun accès réseau une fois le modèle téléchargé.
            let models = try await AsrModels.load(from: folder, version: .ultra)
            let manager = AsrManager()
            try await manager.loadModels(models)
            parakeet = manager
        }
        loadedModel = model
    }

    /// Un appel pendant un téléchargement du même modèle s'y joint (page Modèles + chargement du modèle actif)
    /// au lieu d'écrire les mêmes fichiers en parallèle.
    public static func download(_ model: WhisperModel, base: URL = ModelStore.baseURL,
                                progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        if ModelStore.isInstalled(model, base: base) { return ModelStore.folder(for: model, base: base) }
        return try await DownloadRegistry.shared.run(key: base.appendingPathComponent(model.id).path,
                                                     progress: progress) { report in
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let folder: URL
            switch model.engine {
            case .whisper:
                folder = try await WhisperKit.download(variant: model.id, downloadBase: base) { p in
                    report(p.fractionCompleted)
                }
            case .parakeet:
                folder = try await AsrModels.download(to: ModelStore.folder(for: model, base: base),
                                                      version: .ultra) { p in
                    report(p.fractionCompleted)
                }
            }
            ModelStore.markInstalled(model, base: base)
            return folder
        }
    }

    public func unload() {
        pipe = nil
        parakeet = nil
        loadedModel = nil
    }

    public func transcribe(_ samples: [Float], language: String, translate: Bool,
                           prompt: String? = nil) async throws -> String {
        let plan = DecodingPlan.make(language: language, translate: translate,
                                     modelIsTurbo: loadedModel?.id.contains("turbo") ?? false,
                                     modelCanTranslate: loadedModel?.canTranslate ?? true)
        if let parakeet {
            // Parakeet détecte la langue lui-même ; l'indice filtre seulement l'écriture
            // (et, pour le français, les mots outils anglais parasites).
            var state = TdtDecoderState.make(decoderLayers: await parakeet.decoderLayerCount)
            // Non qualifié : `FluidAudio.Language` désigne la struct `FluidAudio`, pas le module.
            let hint = plan.language.flatMap(Language.init(rawValue:))
            return try await parakeet.transcribe(samples, decoderState: &state, language: hint).text
        }
        guard let pipe else { throw TranscriberError.notLoaded }
        let auto = plan.language == nil
        var options = DecodingOptions(task: plan.translateTask ? .translate : .transcribe, language: plan.language,
                                      temperature: 0, usePrefillPrompt: !auto, detectLanguage: auto,
                                      skipSpecialTokens: true, withoutTimestamps: true)
        if let prompt, let tokenizer = pipe.tokenizer {
            // Même encodage que la CLI de WhisperKit : espace initial, jetons spéciaux exclus.
            options.promptTokens = tokenizer.encode(text: " " + prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return results.map(\.text).joined(separator: " ")
    }
}

/// Téléchargements en cours, partagés par clé : un second appelant attend le même travail
/// et reçoit la progression à partir de son arrivée.
actor DownloadRegistry {
    static let shared = DownloadRegistry()

    private var tasks: [String: Task<URL, Error>] = [:]
    private var listeners: [String: [UUID: @Sendable (Double) -> Void]] = [:]

    func run(key: String, progress: (@Sendable (Double) -> Void)?,
             work: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> URL) async throws -> URL {
        let id = UUID()
        if let progress { listeners[key, default: [:]][id] = progress }
        defer { listeners[key]?[id] = nil }
        if let running = tasks[key] { return try await running.value }

        let task = Task { try await work { fraction in Task { await self.report(key, fraction) } } }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }

    private func report(_ key: String, _ fraction: Double) {
        listeners[key]?.values.forEach { $0(fraction) }
    }
}
