import AppKit
import ApplicationServices
import AVFoundation
import KeyboardShortcuts
import Observation
import ServiceManagement
import WisperKitCore

extension KeyboardShortcuts.Name {
    static let toggleDictation = Self("toggleDictation", initial: .init(.d, modifiers: [.control, .option]))
    /// Actif seulement pendant l'écoute, pour ne pas voler Échap au reste du système.
    static let cancelDictation = Self("cancelDictation", initial: .init(.escape))
}

enum TriggerMode: String, CaseIterable, Identifiable {
    case toggle, hold
    var id: String { rawValue }
    @MainActor var label: String { self == .toggle ? L("Toggle") : L("Hold") }
    @MainActor var detail: String {
        self == .toggle ? L("Press once to start, press again to stop.")
                        : L("Speak while holding the shortcut, release to transcribe.")
    }
}

enum ModelState: Equatable {
    case missing
    case downloading(Double)
    case loading
    case ready
    case failed(String)
}

/// État global de l'app : réglages persistés, modèle, dictée, raccourcis.
@MainActor
@Observable
final class AppModel {
    /// Menu « Langue de dictée » : « Auto », puis les langues triées dans la langue de l'interface.
    static var languageOptions: [(value: String, label: String)] {
        [("auto", L("Auto-detect"))] + DictationLanguages.all.map { ($0.code, L($0.name)) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    let dictation: DictationController
    let updater: Updater
    private let transcriber = Transcriber()
    private let recorder = AudioRecorder()
    private let defaults = UserDefaults.standard
    @ObservationIgnored private lazy var hud = RecordingHUD(dictation: dictation)
    /// Coupe les sons sans toucher au réglage persisté (autotest).
    @ObservationIgnored var transientMute = false
    @ObservationIgnored private var askedAccessibility = false
    /// Le dernier collage auto a échoué faute d'autorisation Accessibilité.
    private(set) var pasteBlocked = false
    /// Premier lancement : la fenêtre d'accueil s'ouvre seule.
    let isFirstLaunch: Bool
    /// Nombre de dictées livrées et résultat de la dernière (étape d'essai de l'accueil).
    private(set) var deliveries = 0
    private(set) var lastDelivery: DeliveryResult?

    private(set) var modelState: ModelState = .missing
    /// Téléchargements en cours depuis la page Modèle (hors modèle actif).
    private(set) var downloads: [String: Double] = [:]
    private(set) var installed: Set<String> = []

    // MARK: Réglages persistés

    var modelID: String { didSet { defaults.set(modelID, forKey: "modelID") } }
    var language: String { didSet { defaults.set(language, forKey: "language"); dictation.language = language } }
    var autoPaste: Bool { didSet { defaults.set(autoPaste, forKey: "autoPaste"); dictation.autoPaste = autoPaste } }
    var restoreClipboard: Bool {
        didSet { defaults.set(restoreClipboard, forKey: "restoreClipboard"); dictation.restoreClipboard = restoreClipboard }
    }
    var sounds: Bool { didSet { defaults.set(sounds, forKey: "sounds") } }
    /// Mode frappe : le texte est tapé touche par touche, le presse-papiers n'est jamais utilisé.
    var neverUseClipboard: Bool {
        didSet {
            defaults.set(neverUseClipboard, forKey: "neverUseClipboard")
            dictation.insertionMethod = neverUseClipboard ? .type : .paste
        }
    }
    var interfaceLanguage: AppLanguage {
        get { Localizer.shared.language }
        set { Localizer.shared.language = newValue }
    }
    var mode: TriggerMode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    var escapeCancels: Bool { didSet { defaults.set(escapeCancels, forKey: "escapeCancels") } }
    var showHUD: Bool { didSet { defaults.set(showHUD, forKey: "showHUD") } }
    var translateToEnglish: Bool {
        didSet { defaults.set(translateToEnglish, forKey: "translateToEnglish"); dictation.translateToEnglish = translateToEnglish }
    }
    /// Vocabulaire personnel, une entrée par ligne (voir `Vocabulary`).
    var vocabulary: String {
        didSet { defaults.set(vocabulary, forKey: "vocabulary"); dictation.vocabulary = Vocabulary(vocabulary) }
    }
    var voiceCommands: Bool { didSet { defaults.set(voiceCommands, forKey: "voiceCommands"); dictation.voiceCommands = voiceCommands } }
    var livePreview: Bool { didSet { defaults.set(livePreview, forKey: "livePreview"); dictation.livePreview = livePreview } }
    /// Réglages par app (JSON dans les préférences).
    var profiles: [AppProfile] { didSet { defaults.set(AppProfile.encodeList(profiles), forKey: "profiles") } }
    /// UID CoreAudio du micro ; vide = micro par défaut du système.
    var microphoneUID: String {
        didSet { defaults.set(microphoneUID, forKey: "microphoneUID"); recorder.deviceUID = microphoneUID.isEmpty ? nil : microphoneUID }
    }

    var launchAtLogin: Bool {
        get { _ = launchTick; return SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                launchError = error.localizedDescription
            }
            launchTick += 1
        }
    }
    private(set) var launchError: String?
    private var launchTick = 0 // force la relecture de `launchAtLogin`

    var activeModel: WhisperModel { WhisperModel.named(modelID) }

    init() {
        // Jusqu'à 0.3, large-v3-turbo était le modèle par défaut et n'était jamais enregistré :
        // on le fige pour qui l'a déjà téléchargé, au lieu de lui imposer Parakeet (630 MB).
        if defaults.object(forKey: "modelID") == nil, ModelStore.isInstalled(.turbo) {
            defaults.set(WhisperModel.turbo.id, forKey: "modelID")
        }
        defaults.register(defaults: [
            "modelID": WhisperModel.default.id, "language": "auto", "autoPaste": true,
            "restoreClipboard": true, "sounds": true, "mode": TriggerMode.toggle.rawValue, "escapeCancels": true,
            "neverUseClipboard": false,
            "showHUD": true, "translateToEnglish": false, "vocabulary": "", "microphoneUID": "",
            "voiceCommands": true, "livePreview": true, "profiles": "[]",
        ])
        modelID = defaults.string(forKey: "modelID") ?? WhisperModel.default.id
        language = defaults.string(forKey: "language") ?? "auto"
        autoPaste = defaults.bool(forKey: "autoPaste")
        restoreClipboard = defaults.bool(forKey: "restoreClipboard")
        sounds = defaults.bool(forKey: "sounds")
        neverUseClipboard = defaults.bool(forKey: "neverUseClipboard")
        mode = TriggerMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .toggle
        escapeCancels = defaults.bool(forKey: "escapeCancels")
        let args = CommandLine.arguments
        // `onboarded` n'est posé qu'à la fin de l'accueil (`finishOnboarding`) : quitter en cours de route le rouvre.
        isFirstLaunch = !defaults.bool(forKey: "onboarded") || args.contains("--first-launch")
        showHUD = defaults.bool(forKey: "showHUD")
        translateToEnglish = defaults.bool(forKey: "translateToEnglish")
        vocabulary = defaults.string(forKey: "vocabulary") ?? ""
        microphoneUID = defaults.string(forKey: "microphoneUID") ?? ""
        voiceCommands = defaults.bool(forKey: "voiceCommands")
        livePreview = defaults.bool(forKey: "livePreview")
        profiles = AppProfile.decodeList(defaults.string(forKey: "profiles") ?? "[]")

        // Pas de vérification de mise à jour dans les modes Debug (captures, autotest, icône).
        updater = Updater(enabled: !args.contains("--snapshots") && !args.contains("--selftest") && !args.contains("--icon"))
        dictation = DictationController(recorder: recorder, transcriber: transcriber, output: TextInserter())
        dictation.language = language
        dictation.translateToEnglish = translateToEnglish
        dictation.autoPaste = autoPaste
        dictation.restoreClipboard = restoreClipboard
        dictation.insertionMethod = neverUseClipboard ? .type : .paste
        dictation.vocabulary = Vocabulary(vocabulary)
        dictation.voiceCommands = voiceCommands
        dictation.livePreview = livePreview
        dictation.profileProvider = { [weak self] in
            guard let self, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
            return self.profiles.first { $0.id == id }
        }
        recorder.deviceUID = microphoneUID.isEmpty ? nil : microphoneUID
        dictation.onEvent = { [weak self] in self?.handle($0) }

        refreshInstalled()
        setUpShortcuts()
        let renderOnly = CommandLine.arguments.contains("--snapshots") || CommandLine.arguments.contains("--icon")
        // Premier lancement sans modèle : le téléchargement attend le choix fait à l'accueil.
        let waitForChoice = isFirstLaunch && !ModelStore.isInstalled(activeModel)
        if !renderOnly && !waitForChoice { Task { await loadActiveModel() } }
        let bundle = Bundle.main.bundlePath
        DiagnosticLog.write("démarrage \(bundle) envoiTouches=\(TextInserter.canPostEvents) axTrusted=\(AXIsProcessTrusted())")
    }

    // MARK: Dictée

    var canDictate: Bool { modelState == .ready }

    func toggleDictation() {
        guard canDictate else { return }
        dictation.toggle()
    }

    private func setUpShortcuts() {
        KeyboardShortcuts.disable(.cancelDictation)
        KeyboardShortcuts.onKeyDown(for: .toggleDictation) { [weak self] in
            guard let self else { return }
            DiagnosticLog.write("raccourci ↓ état=\(String(describing: self.dictation.state)) modèle=\(String(describing: self.modelState))")
            guard self.canDictate else { return }
            switch self.mode {
            case .toggle: self.dictation.toggle()
            case .hold: self.dictation.start()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [weak self] in
            guard let self, self.mode == .hold else { return }
            self.dictation.stop()
        }
        KeyboardShortcuts.onKeyDown(for: .cancelDictation) { [weak self] in
            self?.dictation.cancel()
        }
    }

    private func handle(_ event: DictationController.Event) {
        switch event {
        case .started:
            if escapeCancels { KeyboardShortcuts.enable(.cancelDictation) }
            if showHUD { hud.show() }
            play("Tink")
        case .stopped:
            KeyboardShortcuts.disable(.cancelDictation)
            play("Pop")
        case .delivered(let result):
            let blocked = autoPaste && (result == .clipboardOnly || result == .notInserted)
            pasteBlocked = blocked
            lastDelivery = result
            deliveries += 1
            switch result {
            case .pasted, .typed: hud.hide()
            case .clipboardOnly: autoPaste ? hud.flash(L("Copied · ⌘V to paste")) : hud.hide()
            case .notInserted: autoPaste ? hud.flash(L("Accessibility required to type the text")) : hud.hide()
            }
            // Insertion demandée mais refusée par macOS : on propose l'autorisation une fois.
            if blocked && !askedAccessibility {
                askedAccessibility = true
                TextInserter.requestAccessibility()
            }
            DiagnosticLog.write("texte livré, résultat=\(result) accessibilité=\(TextInserter.hasAccessibility)")
            play("Glass")
        case .erased:
            hud.hide()
            KeyboardShortcuts.disable(.cancelDictation)
        case .cancelled:
            hud.hide()
            KeyboardShortcuts.disable(.cancelDictation)
        case .failed:
            hud.hide()
            KeyboardShortcuts.disable(.cancelDictation)
            play("Basso")
        }
    }

    private func play(_ name: String) {
        guard sounds, !transientMute else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    #if DEBUG
    /// Captures d'écran : état « prêt » sans attendre le chargement du modèle.
    func forceReadyForSnapshots() { modelState = .ready }
    #endif

    // MARK: Profils par app

    /// Apps ouvertes avec une fenêtre, hors WisperKit et apps déjà réglées.
    var profileCandidates: [AppProfile] {
        let taken = Set(profiles.map(\.id))
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AppProfile? in
                guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !taken.contains(id),
                      seen.insert(id).inserted else { return nil }
                return AppProfile(id: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func updateProfile(_ profile: AppProfile) {
        if let i = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[i] = profile } else { profiles.append(profile) }
    }

    func removeProfile(_ id: String) { profiles.removeAll { $0.id == id } }

    /// Réinsère une dictée de l'historique dans l'app au premier plan (après fermeture du menu).
    func reinsert(_ text: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            _ = dictation.reinsert(text)
        }
    }

    // MARK: Modèles

    func refreshInstalled() {
        installed = Set(WhisperModel.all.filter { ModelStore.isInstalled($0) }.map(\.id))
    }

    /// Télécharge (si besoin) puis charge le modèle actif.
    func loadActiveModel() async {
        let model = activeModel
        modelState = ModelStore.isInstalled(model) ? .loading : .downloading(0)
        do {
            try await transcriber.load(model) { fraction in
                Task { @MainActor in
                    guard self.activeModel == model else { return }
                    self.modelState = fraction >= 1 ? .loading : .downloading(fraction)
                }
            }
            guard activeModel == model else { return } // changé pendant le chargement
            modelState = .ready
        } catch {
            guard activeModel == model else { return }
            modelState = .failed(error.localizedDescription)
        }
        refreshInstalled()
    }

    func use(_ model: WhisperModel) {
        guard model.id != modelID, dictation.state == .idle || isFailed else { return }
        modelID = model.id
        Task { await loadActiveModel() }
    }

    func download(_ model: WhisperModel) {
        guard downloads[model.id] == nil else { return }
        downloads[model.id] = 0
        Task {
            do {
                _ = try await Transcriber.download(model) { fraction in
                    Task { @MainActor in self.downloads[model.id] = fraction }
                }
            } catch {
                NSLog("WisperKit: échec du téléchargement de \(model.id): \(error)")
            }
            downloads[model.id] = nil
            refreshInstalled()
        }
    }

    func delete(_ model: WhisperModel) {
        guard model.id != modelID else { return }
        try? ModelStore.remove(model)
        refreshInstalled()
    }

    /// Choix fait à l'accueil : active le modèle et lance son téléchargement s'il n'est pas prêt.
    func chooseModel(_ model: WhisperModel) {
        if model.id != modelID {
            use(model)
        } else if modelState == .missing || isModelFailed {
            Task { await loadActiveModel() }
        }
    }

    /// Fin (ou fermeture) de l'accueil. Les modes Debug partagent les réglages : ils ne le consomment pas.
    func finishOnboarding() {
        let args = CommandLine.arguments
        guard !args.contains("--snapshots"), !args.contains("--selftest") else { return }
        defaults.set(true, forKey: "onboarded")
        // Accueil fermé avant le choix du modèle : on télécharge celui par défaut.
        if modelState == .missing { Task { await loadActiveModel() } }
    }

    private var isModelFailed: Bool { if case .failed = modelState { true } else { false } }

    private var isFailed: Bool { if case .failed = dictation.state { true } else { false } }

    // MARK: Autorisations

    var micAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    var micDenied: Bool {
        let s = AVCaptureDevice.authorizationStatus(for: .audio)
        return s == .denied || s == .restricted
    }

    func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Libellés

    var statusLine: String {
        switch dictation.state {
        case .recording: return L("Listening…")
        case .transcribing: return L("Transcribing…")
        case .failed(let message): return L(message)
        case .idle: break
        }
        switch modelState {
        case .missing: return L("No model")
        case .downloading(let f): return L("Downloading %d%%", Int(f * 100))
        case .loading: return L("Loading model…")
        case .ready:
            if pasteBlocked && !TextInserter.hasAccessibility { return L("Auto-insert blocked: allow Accessibility") }
            return L("Ready · %@", activeModel.title)
        case .failed(let message): return message
        }
    }
}
