import Foundation

/// Collage « avec accusé de lecture » : le texte est publié dans le presse-papiers comme une
/// promesse, fournie seulement quand une app le lit. Cette lecture prouve que l'app cible a collé ;
/// l'ancien contenu n'est restauré qu'ensuite, au lieu d'après un délai fixe qui peut être trop court
/// sur une app chargée (l'ancien presse-papiers serait alors collé à la place de la dictée).
///
/// Ce type ne contient que la décision (pure, testée) ; l'insertion la consulte en boucle.
/// Même règle sous Windows (`PasteReceipt.cs`).
public struct PasteReceipt: Equatable, Sendable {
    /// Délai de calme après la dernière lecture : certaines apps lisent plusieurs fois (Chromium sonde puis lit).
    public static let quietPeriod: TimeInterval = 0.2
    /// Au-delà, on restaure quoi qu'il arrive (aucune app n'a lu : pas de champ texte, touche perdue).
    public static let timeout: TimeInterval = 8
    /// Raccourci de collage non envoyé : aucune lecture légitime ne viendra.
    public static let failedInjectionTimeout: TimeInterval = 0.5

    public enum Decision: Equatable, Sendable {
        case keepWaiting
        /// Fin de l'attente ; `restore` = l'ancien contenu peut être remis.
        case finish(restore: Bool)
    }

    public let publishedAt: TimeInterval
    public private(set) var injectedAt: TimeInterval?
    public private(set) var injectionFailed = false
    public private(set) var lastReceipt: TimeInterval?
    /// Quelqu'un d'autre a écrit dans le presse-papiers : sa copie l'emporte, on ne restaure pas.
    public private(set) var ownershipLost = false

    public init(publishedAt: TimeInterval) { self.publishedAt = publishedAt }

    public mutating func injected(at time: TimeInterval, succeeded: Bool = true) {
        injectedAt = time
        injectionFailed = !succeeded
    }

    /// Une app a lu le texte. Les lectures d'avant le raccourci ne comptent pas : c'est un
    /// gestionnaire de presse-papiers qui réagit au changement, pas l'app cible.
    public mutating func received(at time: TimeInterval) {
        guard let injectedAt, time >= injectedAt else { return }
        lastReceipt = time
    }

    public mutating func lostOwnership() { ownershipLost = true }

    public var wasRead: Bool { lastReceipt != nil }

    public func evaluate(now: TimeInterval) -> Decision {
        if ownershipLost { return .finish(restore: false) }
        if injectionFailed, now - (injectedAt ?? publishedAt) >= Self.failedInjectionTimeout {
            return .finish(restore: true)
        }
        if let lastReceipt, now - lastReceipt >= Self.quietPeriod { return .finish(restore: true) }
        if now - publishedAt >= Self.timeout { return .finish(restore: true) }
        return .keepWaiting
    }
}
