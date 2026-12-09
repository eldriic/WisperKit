import AppKit
import KeyboardShortcuts
import SwiftUI
import WisperKitCore

/// Contenu du popover de la barre de menus.
struct MenuBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            separator
            MenuRow(icon: app.dictation.isRecording ? "stop.circle" : "mic",
                    title: app.dictation.isRecording ? L("Stop dictation") : L("Start dictation"),
                    shortcut: KeyboardShortcuts.getShortcut(for: .toggleDictation)?.description,
                    enabled: app.canDictate || app.dictation.isRecording) {
                dismiss()
                // Laisse le popover se fermer pour que le texte arrive dans l'app d'origine.
                Task { try? await Task.sleep(for: .milliseconds(150)); app.toggleDictation() }
            }
            if !app.dictation.history.isEmpty {
                separator
                Text(L("Recent dictations")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 2)
                // En mémoire seulement : effacées en quittant WisperKit. Clic = réinsérer au curseur.
                ForEach(Array(app.dictation.history.enumerated()), id: \.offset) { _, text in
                    MenuRow(icon: "arrow.uturn.backward", title: Self.preview(text), trailingIcon: "text.insert") {
                        dismiss()
                        app.reinsert(text)
                    }
                    .help(L("Insert again at the cursor"))
                }
                MenuRow(icon: "xmark.circle", title: L("Clear recent dictations")) {
                    app.dictation.clearHistory()
                }
            }
            separator
            if let version = app.updater.availableVersion {
                MenuRow(icon: "arrow.down.circle", title: L("Update available"), subtitle: "WisperKit \(version)",
                        tint: Theme.blue) {
                    dismiss()
                    app.updater.checkNow()
                    NSApp.activate()
                }
            }
            MenuRow(icon: "gearshape", title: L("Settings…"), shortcut: "⌘,") {
                dismiss()
                openWindow(id: WisperKitApp.settingsWindowID)
                NSApp.activate()
            }
            .keyboardShortcut(",", modifiers: .command)
            MenuRow(icon: "rectangle.portrait.and.arrow.right", title: L("Quit"), shortcut: "⌘Q") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(6)
        .frame(width: 280)
        .background(Theme.popover)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("WisperKit").font(.system(size: 13)).foregroundStyle(Theme.text)
                Text(app.statusLine).font(.system(size: 11)).foregroundStyle(statusColor).lineLimit(2)
            }
            Spacer()
            if case .downloading(let f) = app.modelState {
                ProgressView(value: f).frame(width: 50).tint(Theme.blue)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private var statusColor: Color {
        if case .failed = app.dictation.state { return Theme.danger }
        if case .failed = app.modelState { return Theme.danger }
        return app.dictation.isRecording ? Color(nsColor: .systemRed) : Theme.secondary
    }

    /// Une ligne : retours à la ligne remplacés, tronquée.
    static func preview(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ⏎ ")
        return flat.count > 30 ? String(flat.prefix(29)) + "…" : flat
    }

    private var separator: some View {
        Rectangle().fill(Theme.popoverStroke).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 4)
    }
}

/// Ligne de menu avec survol en pastille.
struct MenuRow: View {
    let icon: String
    let title: String
    var subtitle: String?
    var shortcut: String?
    var trailingIcon: String?
    /// Ligne mise en avant (mise à jour disponible) : icône et titre de cette couleur.
    var tint: Color?
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: subtitle == nil ? .center : .top, spacing: 10) {
                Image(systemName: icon).frame(width: 18).padding(.top, subtitle == nil ? 0 : 1)
                    .foregroundStyle(tint ?? (enabled ? Theme.text : Theme.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(tint ?? (enabled ? Theme.text : Theme.secondary)).lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 8)
                if let shortcut { Text(shortcut).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                if let trailingIcon { Image(systemName: trailingIcon).foregroundStyle(Theme.secondary) }
            }
            .font(.system(size: 13))
            .foregroundStyle(enabled ? Theme.text : Theme.secondary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(hover && enabled ? Theme.popoverStroke : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}

/// Icône de la barre de menus selon l'état.
struct MenuBarIcon: View {
    let dictation: DictationController.State
    let model: ModelState

    var body: some View {
        Image(nsImage: image)
    }

    private var image: NSImage {
        switch dictation {
        case .recording: return Self.symbol("mic.fill", color: .systemRed)
        case .transcribing: return Self.symbol("waveform", color: NSColor(Theme.blue))
        case .failed: return Self.symbol("mic.slash", color: nil)
        case .idle: break
        }
        switch model {
        case .downloading, .loading: return Self.symbol("arrow.down.circle", color: nil)
        case .failed, .missing: return Self.symbol("mic.slash", color: nil)
        case .ready: return Self.logo
        }
    }

    /// Logo de l'app (les vagues de l'icône) en image template monochrome, au repos.
    static let logo: NSImage = {
        let image = NSImage(size: NSSize(width: 22, height: 14), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let midY = rect.midY, amplitude = rect.height / 2 * 0.92
            // Mêmes paramètres que les deux passes de vagues d'AppIconArt.
            for (time, level) in [(1.3, 0.95), (4.1, 0.55)] {
                for i in 0..<4 {
                    let a = amplitude * level * (1 - Double(i) * 0.12)
                    let freq = 1.1 + Double(i) * 0.35
                    let phase = time * (1.3 + Double(i) * 0.4) + Double(i) * 2
                    let path = CGMutablePath(), steps = 60
                    func x(_ u: Double) -> Double { rect.minX + u * rect.width }
                    for k in 0...steps {
                        let u = Double(k) / Double(steps)
                        let p = CGPoint(x: x(u), y: midY + sin(u * .pi * 2 * freq + phase) * a * pow(sin(.pi * u), 1.4))
                        k == 0 ? path.move(to: p) : path.addLine(to: p)
                    }
                    for k in stride(from: steps, through: 0, by: -1) {
                        let u = Double(k) / Double(steps)
                        path.addLine(to: CGPoint(x: x(u), y: midY - sin(u * .pi * 2 * freq + phase + 1) * a * pow(sin(.pi * u), 1.4) * 0.7))
                    }
                    path.closeSubpath()
                    // Opacité élevée : reste lisible à 22 pt une fois superposée.
                    ctx.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
                    ctx.addPath(path)
                    ctx.fillPath()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "WisperKit"
        return image
    }()

    /// Symbole SF ; en couleur (non template) pour les états actifs, sinon template monochrome.
    static func symbol(_ name: String, color: NSColor?) -> NSImage {
        var config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        if let color { config = config.applying(.init(paletteColors: [color])) }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "WisperKit")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = color == nil
        return image
    }
}
