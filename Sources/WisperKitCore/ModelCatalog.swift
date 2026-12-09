import Foundation
import FluidAudio

/// Moteur d'inférence d'un modèle.
public enum ModelEngine: Sendable {
    /// WhisperKit, dépôt argmaxinc/whisperkit-coreml.
    case whisper
    /// FluidAudio : Parakeet TDT (dépôt FluidInference/parakeet-ultra-coreml).
    case parakeet
}

/// Modèles proposés dans les réglages.
public struct WhisperModel: Identifiable, Hashable, Sendable {
    public let id: String          // variante WhisperKit, ou identifiant propre pour Parakeet
    public let title: String
    public let detail: String
    public let size: String
    public var engine: ModelEngine = .whisper

    /// Seul Whisper sait traduire vers l'anglais ; Parakeet transcrit toujours dans la langue parlée.
    public var canTranslate: Bool { engine == .whisper }

    public static let turbo = WhisperModel(id: "openai_whisper-large-v3-v20240930_turbo", title: "large-v3-turbo",
                                           detail: "Best accuracy / speed trade-off", size: "1.6 GB")
    public static let large = WhisperModel(id: "openai_whisper-large-v3", title: "large-v3",
                                           detail: "Most accurate, slower", size: "3 GB")
    public static let small = WhisperModel(id: "openai_whisper-small", title: "small",
                                           detail: "Fast, less accurate on jargon", size: "480 MB")
    public static let base = WhisperModel(id: "openai_whisper-base", title: "base",
                                          detail: "Very fast, for testing", size: "140 MB")
    /// Parakeet Ultra (NVIDIA Parakeet TDT 0.6B v3 réentraîné), 25 langues européennes, pas de traduction.
    public static let parakeet = WhisperModel(id: "parakeet-ultra", title: "Parakeet",
                                              detail: "Fastest, 25 European languages, no translation",
                                              size: "630 MB", engine: .parakeet)

    public static let all: [WhisperModel] = [.parakeet, .turbo, .large, .small, .base]
    public static let `default` = WhisperModel.parakeet

    public static func named(_ id: String) -> WhisperModel {
        all.first { $0.id == id } ?? .default
    }
}

public enum ModelStore {
    /// ~/Library/Application Support/WisperKit/Models
    public static var baseURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "WisperKit/Models", directoryHint: .isDirectory)
    }

    /// Emplacement où WhisperKit (Hub) ou FluidAudio range un modèle téléchargé.
    public static func folder(for model: WhisperModel, base: URL = baseURL) -> URL {
        switch model.engine {
        case .whisper:
            base.appending(path: "models/argmaxinc/whisperkit-coreml/\(model.id)", directoryHint: .isDirectory)
        case .parakeet:
            // Nom de dossier imposé par FluidAudio (« parakeet-ultra ») : on le lui demande plutôt que de le recopier.
            base.appending(path: "models/FluidInference", directoryHint: .isDirectory)
                .appending(path: AsrModels.defaultCacheDirectory(for: .ultra).lastPathComponent, directoryHint: .isDirectory)
        }
    }

    /// Fichier écrit une fois le téléchargement terminé : un dossier partiel
    /// (téléchargement interrompu) n'est donc jamais pris pour un modèle installé.
    static let completeMarker = ".wisperkit-complete"

    public static func isInstalled(_ model: WhisperModel, base: URL = baseURL) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: model, base: base).appending(path: completeMarker).path)
    }

    static func markInstalled(_ model: WhisperModel, base: URL = baseURL) {
        FileManager.default.createFile(atPath: folder(for: model, base: base).appending(path: completeMarker).path,
                                       contents: Data())
    }

    public static func remove(_ model: WhisperModel, base: URL = baseURL) throws {
        try FileManager.default.removeItem(at: folder(for: model, base: base))
    }

    public static func diskUsage(base: URL = baseURL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}
