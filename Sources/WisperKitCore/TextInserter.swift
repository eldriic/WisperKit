import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Façon d'écrire le texte dans l'app au premier plan.
public enum InsertionMethod: String, CaseIterable, Codable, Sendable {
    /// Presse-papiers + ⌘V (le plus rapide ; presse-papiers restauré ensuite).
    case paste
    /// Frappe simulée caractère par caractère : le presse-papiers n'est jamais touché.
    case type
}

/// Touche envoyée après l'insertion (réglage par app) : envoie le message dans une messagerie, un terminal…
public enum SubmitKey: String, CaseIterable, Codable, Sendable {
    /// ↩
    case enter
    /// ⌘↩ (Ctrl+Entrée sous Windows)
    case modifierEnter
}

/// Ce qu'il est advenu du texte transcrit.
public enum DeliveryResult: Equatable, Sendable {
    /// Collé (⌘V) au curseur.
    case pasted
    /// Tapé au curseur, sans passer par le presse-papiers.
    case typed
    /// Laissé dans le presse-papiers seulement (insertion désactivée ou refusée).
    case clipboardOnly
    /// Rien n'a été inséré ni copié (mode frappe sans autorisation Accessibilité).
    case notInserted
}

/// Destination du texte transcrit (permet de tester le contrôleur).
@MainActor
public protocol TextOutput: AnyObject {
    /// `submit` : touche envoyée une fois le texte inséré (jamais s'il n'a pas pu l'être).
    func deliver(_ text: String, autoInsert: Bool, method: InsertionMethod, restoreClipboard: Bool,
                 submit: SubmitKey?) -> DeliveryResult
    /// Efface les derniers caractères tapés (« supprime ça »).
    func erase(characters: Int)
}

/// Écrit le texte dans l'app au premier plan.
/// Diagnostic : ~/Library/Logs/WisperKit/wisperkit.log
@MainActor
public final class TextInserter: TextOutput {
    public init() {}

    /// Coller ou taper n'a besoin que du droit d'envoyer des événements clavier
    /// (rangé par macOS dans Accessibilité) ; AXIsProcessTrusted le couvre aussi.
    public static var hasAccessibility: Bool { canPostEvents || AXIsProcessTrusted() }
    public static var canPostEvents: Bool { CGPreflightPostEventAccess() }

    /// Ouvre la demande système d'autorisation (ajoute WisperKit à la liste Accessibilité).
    public static func requestAccessibility() {
        _ = CGRequestPostEventAccess()
        let key = "AXTrustedCheckOptionPrompt" // valeur de kAXTrustedCheckOptionPrompt
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    public func deliver(_ text: String, autoInsert: Bool, method: InsertionMethod,
                        restoreClipboard: Bool, submit: SubmitKey?) -> DeliveryResult {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        let post = Self.canPostEvents, ax = AXIsProcessTrusted()
        let trusted = post || ax
        DiagnosticLog.write("livraison \(text.count) car. → app=\(front) méthode=\(method.rawValue) auto=\(autoInsert) "
                            + "envoiTouches=\(post) axTrusted=\(ax) saisieSécurisée=\(IsSecureEventInputEnabled())")

        switch method {
        case .type:
            // Jamais de presse-papiers dans ce mode, même en cas d'échec.
            guard autoInsert else { return .notInserted }
            guard trusted else {
                DiagnosticLog.write("frappe impossible : WisperKit n'est pas autorisé dans Accessibilité")
                return .notInserted
            }
            Task { @MainActor in
                await Self.type(text)
                DiagnosticLog.write("texte tapé dans \(front)")
                await Self.press(submit, after: .milliseconds(50))
            }
            return .typed

        case .paste:
            let pb = NSPasteboard.general
            guard autoInsert, trusted else {
                Self.write(text, to: pb)
                if autoInsert { DiagnosticLog.write("collage impossible : WisperKit n'est pas autorisé dans Accessibilité") }
                return .clipboardOnly
            }
            guard restoreClipboard else {
                // Presse-papiers non restauré : la dictée y reste, écrite normalement (visible des gestionnaires).
                Self.write(text, to: pb)
                Task { @MainActor in
                    await Self.pressCommandV()
                    DiagnosticLog.write("⌘V envoyé à \(front)")
                    await Self.press(submit, after: .milliseconds(150))
                }
                return .pasted
            }
            let saved = Self.snapshot(pb)
            let promise = PastePromise(text: text)
            promise.publish(to: pb)
            let count = pb.changeCount
            Task { @MainActor in
                await Self.pressCommandV()
                promise.receipt.injected(at: PastePromise.now)
                DiagnosticLog.write("⌘V envoyé à \(front)")
                await Self.restore(saved, to: pb, after: promise, changeCount: count, submit: submit)
            }
            return .pasted
        }
    }

    /// Attend que l'app cible ait lu la dictée (accusé de lecture) puis remet l'ancien contenu,
    /// sauf si l'utilisateur a copié autre chose entre-temps.
    private static func restore(_ saved: [NSPasteboardItem], to pb: NSPasteboard,
                                after promise: PastePromise, changeCount: Int, submit: SubmitKey?) async {
        while true {
            if pb.changeCount != changeCount { promise.receipt.lostOwnership() }
            guard case .finish(let restore) = promise.receipt.evaluate(now: PastePromise.now) else {
                try? await Task.sleep(for: .milliseconds(25))
                continue
            }
            let waited = Int((PastePromise.now - promise.receipt.publishedAt) * 1000)
            DiagnosticLog.write(promise.receipt.wasRead
                                ? "dictée lue par l'app cible, presse-papiers restauré après \(waited) ms"
                                : (restore ? "aucune lecture de la dictée, presse-papiers restauré après \(waited) ms"
                                           : "presse-papiers modifié entre-temps, pas de restauration"))
            // Valider seulement si l'app a bien lu (collé) la dictée.
            if promise.receipt.wasRead { await Self.press(submit, after: .zero) }
            guard restore else { return }
            pb.clearContents()
            pb.writeObjects(saved)
            return
        }
    }

    /// Retour arrière répété : un appui par caractère (un retour à la ligne compte pour un).
    public func erase(characters: Int) {
        guard characters > 0, Self.hasAccessibility else { return }
        Task { @MainActor in
            let source = CGEventSource(stateID: .hidSystemState)
            for _ in 0..<characters {
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0x33, keyDown: down) // kVK_Delete
                    event?.flags = []
                    event?.post(tap: .cgSessionEventTap)
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
    }

    /// Touche de validation après l'insertion.
    private static func press(_ submit: SubmitKey?, after delay: Duration) async {
        guard let submit else { return }
        try? await Task.sleep(for: delay)
        let source = CGEventSource(stateID: .hidSystemState)
        let ret: CGKeyCode = 0x24, command: CGKeyCode = 0x37 // kVK_Return, kVK_Command
        let steps: [(CGKeyCode, Bool, CGEventFlags)] = submit == .enter
            ? [(ret, true, []), (ret, false, [])]
            : [(command, true, .maskCommand), (ret, true, .maskCommand), (ret, false, .maskCommand), (command, false, [])]
        for (key, down, flags) in steps {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(12))
        }
        DiagnosticLog.write("touche de validation envoyée (\(submit.rawValue))")
    }

    /// Copie le texte ; `transient` le signale aux gestionnaires de presse-papiers
    /// (convention nspasteboard.org) pour qu'ils ne l'enregistrent pas dans leur historique.
    public static func write(_ text: String, to pb: NSPasteboard, transient: Bool = false) {
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if transient {
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        }
        pb.writeObjects([item])
    }

    static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    /// Séquence complète ⌘↓ V↓ V↑ ⌘↑ : les apps Chromium/Electron ignorent souvent un
    /// « V » portant seulement le drapeau ⌘ sans vrai appui de la touche Commande.
    private static func pressCommandV() async {
        let source = CGEventSource(stateID: .hidSystemState)
        let command: CGKeyCode = 0x37 // kVK_Command
        let v: CGKeyCode = 0x09       // kVK_ANSI_V (même position physique en AZERTY)
        let steps: [(CGKeyCode, Bool, CGEventFlags)] = [
            (command, true, .maskCommand), (v, true, .maskCommand),
            (v, false, .maskCommand), (command, false, []),
        ]
        for (key, down, flags) in steps {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    /// Frappe Unicode par petits paquets de caractères (indépendant de la disposition
    /// du clavier). Les modificateurs sont forcés à zéro : si ⌃⌥ sont encore enfoncés
    /// (mode « maintenir »), les caractères ne deviennent pas des raccourcis.
    static func type(_ text: String) async {
        let source = CGEventSource(stateID: .hidSystemState)
        for chunk in chunks(of: text, size: 16) {
            let units = Array(chunk.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.flags = []
                units.withUnsafeBufferPointer { buf in
                    event?.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
                }
                event?.post(tap: .cgSessionEventTap)
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// Découpe par caractères (jamais au milieu d'un emoji ou d'une lettre accentuée composée).
    static func chunks(of text: String, size: Int) -> [String] {
        var out: [String] = [], current = ""
        for character in text {
            current.append(character)
            if current.count == size { out.append(current); current = "" }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// Dictée publiée comme promesse : AppKit ne demande le texte (`provideDataForType`) qu'au moment
/// où une app lit le presse-papiers. Cette demande est l'accusé de lecture de `PasteReceipt`.
/// Les marqueurs « transitoire » sont des données réelles : les gestionnaires de presse-papiers
/// qui les respectent ignorent la dictée sans la lire, ce qui ne fausse pas l'accusé.
@MainActor
final class PastePromise: NSObject, NSPasteboardItemDataProvider {
    let text: String
    var receipt: PasteReceipt

    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(text: String) {
        self.text = text
        receipt = PasteReceipt(publishedAt: Self.now)
    }

    func publish(to pb: NSPasteboard) {
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pb.writeObjects([item])
    }

    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                                provideDataForType type: NSPasteboard.PasteboardType) {
        // AppKit appelle le fournisseur sur le fil principal, de façon synchrone.
        nonisolated(unsafe) let item = item
        MainActor.assumeIsolated {
            item.setString(text, forType: type)
            receipt.received(at: Self.now)
        }
    }
}
