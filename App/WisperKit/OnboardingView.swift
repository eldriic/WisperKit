import Combine
import KeyboardShortcuts
import SwiftUI
import WisperKitCore

/// Étapes de l'accueil du premier lancement.
enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, microphone, accessibility, model, tryIt
    var id: Int { rawValue }
}

/// Fenêtre d'accueil : présentation, autorisations, choix du modèle, premier essai.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var step: OnboardingStep
    @State private var mic = false
    @State private var micDenied = false
    @State private var accessibility = TextInserter.hasAccessibility
    @State private var choice: WhisperModel
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    static let size = CGSize(width: 540, height: 490)
    /// Modèles proposés à l'accueil ; les autres restent dans Réglages › Modèle.
    static let choices: [WhisperModel] = [.parakeet, .turbo]

    init(initialStep: OnboardingStep = .welcome, model: WhisperModel = .default) {
        _step = State(initialValue: initialStep)
        _choice = State(initialValue: Self.choices.contains(model) ? model : .default)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .microphone: microphone
                case .accessibility: accessibilityStep
                case .model: modelStep
                case .tryIt: OnboardingTrial(step: step)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
        .padding(.horizontal, 40).padding(.top, 36).padding(.bottom, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .onAppear { refresh(); choice = Self.choices.contains(app.activeModel) ? app.activeModel : .default }
        .onReceive(timer) { _ in refresh() }
        // Fermer la fenêtre (bouton rouge) vaut fin de l'accueil.
        .onDisappear { app.finishOnboarding() }
    }

    // MARK: Étapes

    private var welcome: some View {
        @Bindable var app = app
        return VStack(spacing: 0) {
            header(L("Dictate anywhere"),
                   L("Press a shortcut, speak, and the text appears at your cursor. Transcription runs entirely on this Mac: no account, no cloud, no audio saved."))
            SettingsCard {
                SettingsRow(title: L("100% local"), description: L("Your voice never leaves your Mac.")) { EmptyView() }
                SettingsRow(title: L("Works in every app"), description: L("Mail, Slack, your editor, the browser…")) { EmptyView() }
                SettingsRow(title: L("Interface language"), description: L("You can change it later in Settings.")) {
                    PillMenu(selection: $app.interfaceLanguage, options: AppLanguage.allCases.map { ($0, $0.nativeName) })
                }
            }
        }
    }

    private var microphone: some View {
        VStack(spacing: 0) {
            header(L("Allow the microphone"),
                   L("WisperKit only listens while you use the shortcut. Audio stays in memory and is discarded after transcription."))
            SettingsCard {
                SettingsRow(title: L("Microphone"), description: mic ? L("Allowed") : micDenied
                            ? L("Denied: turn on WisperKit in System Settings, then come back.") : L("Not allowed yet")) {
                    if mic {
                        granted
                    } else if micDenied {
                        Button(L("Open Settings")) { AppModel.openPrivacyPane("Privacy_Microphone") }
                            .buttonStyle(PillButtonStyle())
                    } else {
                        Button(L("Allow")) { Task { _ = await app.requestMicrophone(); refresh() } }
                            .buttonStyle(PillButtonStyle(foreground: .white, fill: Theme.blue))
                    }
                }
            }
        }
    }

    private var accessibilityStep: some View {
        VStack(spacing: 0) {
            header(L("Let WisperKit type for you"),
                   L("Accessibility lets WisperKit paste the text at your cursor. Without it, the text is only copied to the clipboard."))
            SettingsCard {
                SettingsRow(title: L("Accessibility"),
                            description: accessibility ? L("Allowed")
                                : L("In System Settings, turn on WisperKit, then come back here.")) {
                    if accessibility {
                        granted
                    } else {
                        Button(L("Open Settings")) {
                            TextInserter.requestAccessibility()
                            AppModel.openPrivacyPane("Privacy_Accessibility")
                        }
                        .buttonStyle(PillButtonStyle(foreground: .white, fill: Theme.blue))
                    }
                }
            }
        }
    }

    private var modelStep: some View {
        // Pendant un téléchargement, on ne change plus de modèle (deux chargements en parallèle).
        let busy = app.modelState.isBusy
        return VStack(spacing: 0) {
            header(L("Choose a model"),
                   L("Downloaded once from Hugging Face, then everything works offline. You can change it later."))
            SettingsCard {
                ForEach(Self.choices) { model in
                    Button { choice = model } label: {
                        SettingsRow(title: "\(model.title) · \(L(model.size))", description: L(model.detail),
                                    badge: model == .default ? L("recommended") : nil) {
                            if model == app.activeModel { modelStatus } else { EmptyView() }
                        }
                        .overlay(alignment: .leading) { radio(model == choice).offset(x: -26) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 26)
                    .disabled(busy)
                }
            }
            Text(L("large-v3, small and base are in Settings › Model."))
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary).padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var modelStatus: some View {
        switch app.modelState {
        case .downloading(let f):
            HStack(spacing: 8) {
                ProgressView(value: f).frame(width: 70).tint(Theme.blue)
                Text("\(Int(f * 100)) %").font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondary)
            }
        case .loading: ProgressView().controlSize(.small)
        case .ready: Image(systemName: "checkmark").foregroundStyle(Theme.green)
        case .failed: Text(L("Failed")).font(.system(size: 11.5)).foregroundStyle(Theme.danger)
        case .missing: EmptyView()
        }
    }

    // MARK: Navigation

    private var footer: some View {
        HStack {
            if step != .welcome {
                Button(L("Back")) { move(-1) }.buttonStyle(PillButtonStyle(foreground: Theme.secondary, fill: .clear))
            }
            Spacer()
            switch step {
            case .welcome:
                primary(L("Get started")) { move(1) }
            case .microphone:
                if mic { primary(L("Continue")) { move(1) } } else { secondary(L("Skip for now")) { move(1) } }
            case .accessibility:
                if accessibility { primary(L("Continue")) { move(1) } } else { secondary(L("Skip: clipboard only")) { move(1) } }
            case .model:
                primary(L("Continue")) { app.chooseModel(choice); move(1) }
            case .tryIt:
                primary(L("Done")) { dismissWindow(id: WisperKitApp.onboardingWindowID) }
            }
        }
    }

    private func move(_ delta: Int) {
        guard let next = OnboardingStep(rawValue: step.rawValue + delta) else { return }
        step = next
    }

    private func refresh() {
        mic = app.micAuthorized
        micDenied = app.micDenied
        accessibility = TextInserter.hasAccessibility
    }

    // MARK: Composants

    private func header(_ title: String, _ subtitle: String) -> some View {
        OnboardingHeader(step: step, title: title, subtitle: subtitle)
    }

    private func radio(_ on: Bool) -> some View {
        Circle().strokeBorder(on ? Theme.blue : Color(white: 0.33), lineWidth: on ? 4.5 : 1.5).frame(width: 15, height: 15)
    }

    private var granted: some View {
        Label(L("Allowed"), systemImage: "checkmark.circle")
            .font(.system(size: 12)).foregroundStyle(Theme.green)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Theme.pill))
    }

    private func primary(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(label, action: action).buttonStyle(PillButtonStyle(foreground: .white, fill: Theme.blue))
            .keyboardShortcut(.defaultAction)
    }

    private func secondary(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(label, action: action).buttonStyle(PillButtonStyle())
    }
}

// MARK: - Essai

/// Dernière étape : une vraie dictée dans une zone de texte de la fenêtre.
/// Le texte arrive par le même chemin que partout (collage au curseur), ce qui teste micro,
/// modèle et Accessibilité d'un coup.
struct OnboardingTrial: View {
    @Environment(AppModel.self) private var app
    let step: OnboardingStep
    @State private var text = ""
    @State private var baseline = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OnboardingHeader(step: step, title: L("Try it now"),
                             subtitle: app.mode == .toggle ? L("Press the shortcut, say a sentence, then press it again.")
                                                           : L("Hold the shortcut, say a sentence, then release it."))
            HStack(spacing: 10) {
                KeyboardShortcuts.Recorder(for: .toggleDictation).frame(width: 150)
                Text(L("Click to change")).font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
            }
            .padding(.bottom, 16)
            TextEditor(text: $text)
                .focused($focused)
                .font(.system(size: 13)).foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 96)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 15).padding(.vertical, 10).allowsHitTesting(false)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(succeeded ? Theme.green : Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: text.isEmpty ? [4] : [])))
            result.padding(.top, 10)
        }
        .onAppear { baseline = app.deliveries; focused = true }
    }

    private var placeholder: String {
        switch (app.modelState, app.dictation.state) {
        case (.downloading(let f), _): L("Model downloading… %d%%", Int(f * 100))
        case (.loading, _): L("Loading model…")
        case (.failed, _), (.missing, _): L("The model is not ready: check Settings › Model.")
        case (_, .recording): L("Listening…")
        case (_, .transcribing): L("Transcribing…")
        default: L("Your text will appear here.")
        }
    }

    private var delivered: Bool { app.deliveries > baseline }
    private var succeeded: Bool { delivered && (app.lastDelivery == .pasted || app.lastDelivery == .typed) }

    @ViewBuilder private var result: some View {
        if succeeded {
            Label(L("It works. WisperKit lives in the menu bar."), systemImage: "checkmark.circle")
                .font(.system(size: 12)).foregroundStyle(Theme.green)
        } else if delivered {
            // Transcrit mais pas inséré : presque toujours l'Accessibilité.
            Text(L("Transcribed and copied, but not inserted: allow Accessibility, then try again."))
                .font(.system(size: 12)).foregroundStyle(Theme.danger).multilineTextAlignment(.leading)
        } else {
            Text(L("WisperKit lives in the menu bar.")).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - En-tête

/// En-tête commun des étapes : repère « Étape n sur N », titre, filet aux couleurs de la vague, texte.
/// Remplace les pictogrammes : la progression et la typographie portent l'écran.
struct OnboardingHeader: View {
    let step: OnboardingStep
    let title: String
    let subtitle: String

    /// Bleu, violet, rose : les trois premières couleurs de la vague du HUD.
    static let accent = LinearGradient(
        colors: WaveRenderer.palette.prefix(3).map { Color(red: $0.0, green: $0.1, blue: $0.2) },
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Step %d of %d", step.rawValue + 1, OnboardingStep.allCases.count).uppercased())
                .font(.system(size: 10.5, weight: .semibold)).tracking(1.1).foregroundStyle(Theme.blue)
                .padding(.bottom, 10)
                .contentTransition(.numericText())
            Text(title).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                .padding(.bottom, 12)
            Capsule().fill(Self.accent).frame(width: 40, height: 2.5).padding(.bottom, 12)
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440, alignment: .leading)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: step)
    }
}

extension ModelState {
    /// Téléchargement ou chargement en cours.
    var isBusy: Bool {
        switch self {
        case .downloading, .loading: true
        default: false
        }
    }
}
