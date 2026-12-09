import Combine
import KeyboardShortcuts
import SwiftUI
import WisperKitCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, vocabulary, apps, model, keyboard, permissions
    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .general: L("General")
        case .vocabulary: L("Vocabulary")
        case .apps: L("Apps")
        case .model: L("Model")
        case .keyboard: L("Keyboard")
        case .permissions: L("Permissions")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .vocabulary: "character.book.closed"
        case .apps: "square.grid.2x2"
        case .model: "cpu"
        case .keyboard: "keyboard"
        case .permissions: "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var page: SettingsPage

    init(initialPage: SettingsPage = .general) {
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color(white: 0.11)).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(page.title).font(.system(size: 22)).foregroundStyle(Theme.text).padding(.bottom, 20)
                    switch page {
                    case .general: GeneralPage()
                    case .vocabulary: VocabularyPage()
                    case .apps: AppsPage()
                    case .model: ModelPage()
                    case .keyboard: KeyboardPage()
                    case .permissions: PermissionsPage()
                    }
                }
                .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .frame(width: 760, height: 540)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Settings")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 10).padding(.bottom, 6)
            ForEach(SettingsPage.allCases) { item in
                Button { page = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 18)
                        Text(item.title)
                        Spacer()
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(page == item ? Theme.selection : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("WisperKit \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.horizontal, 10)
        }
        .padding(.horizontal, 8).padding(.top, 44).padding(.bottom, 14)
        .frame(width: 190)
    }
}

// MARK: - Général

struct GeneralPage: View {
    @Environment(AppModel.self) private var app
    @State private var microphones = AudioDevices.inputs()

    /// Micro par défaut, puis les micros branchés ; un micro choisi mais débranché reste affiché.
    private var microphoneOptions: [(String, String)] {
        var options = [("", L("System default"))] + microphones.map { ($0.id, $0.name) }
        if !app.microphoneUID.isEmpty, !microphones.contains(where: { $0.id == app.microphoneUID }) {
            options.append((app.microphoneUID, L("Disconnected microphone")))
        }
        return options
    }

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: "WisperKit")
                SettingsCard {
                    SettingsRow(title: L("Interface language"),
                                description: L("Language of WisperKit's menus and settings.")) {
                        PillMenu(selection: $app.interfaceLanguage,
                                 options: AppLanguage.allCases.map { ($0, $0.nativeName) })
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: L("Dictation"))
                SettingsCard {
                    SettingsRow(title: L("Microphone"),
                                description: L("Pick a built-in mic to keep Bluetooth headphones in high quality.")) {
                        PillMenu(selection: $app.microphoneUID, options: microphoneOptions)
                    }
                    SettingsRow(title: L("Insert automatically"),
                                description: L("Writes the text into the frontmost app as soon as it is transcribed.")) {
                        BlueSwitch(isOn: $app.autoPaste)
                    }
                    SettingsRow(title: L("Never use the clipboard"),
                                description: L("Types the text key by key instead of pasting it. A bit slower; your clipboard is never touched.")) {
                        BlueSwitch(isOn: $app.neverUseClipboard)
                    }
                    if !app.neverUseClipboard {
                        SettingsRow(title: L("Restore clipboard"),
                                    description: L("Puts back what you had copied before dictating.")) {
                            BlueSwitch(isOn: $app.restoreClipboard)
                        }
                    }
                    SettingsRow(title: L("Dictation language"), description: L("Auto-detect works for most people; forcing a language avoids detection mistakes.")) {
                        PillMenu(selection: $app.language, options: AppModel.languages.map { ($0.id, L($0.label)) })
                    }
                    if app.activeModel.canTranslate {
                        SettingsRow(title: L("Translate to English"),
                                    description: L("Speak any language, get English text. Works best with large-v3.")) {
                            BlueSwitch(isOn: $app.translateToEnglish)
                        }
                    } else {
                        // Parakeet et Cohere ne traduisent pas : le réglage est gardé mais grisé.
                        SettingsRow(title: L("Translate to English"),
                                    description: L("Not available with %@. Choose Canary or a Whisper model to translate.", app.activeModel.title)) {
                            BlueSwitch(isOn: .constant(false)).disabled(true)
                        }
                    }
                    SettingsRow(title: L("Voice commands"),
                                description: L("Say “new line”, “comma”, “question mark”, or “delete that” to erase the last dictation.")) {
                        BlueSwitch(isOn: $app.voiceCommands)
                    }
                    SettingsRow(title: L("Live preview"),
                                description: L("Shows the text in the indicator while you speak. Uses more processor.")) {
                        BlueSwitch(isOn: $app.livePreview)
                    }
                    SettingsRow(title: L("Sounds"), description: L("A chime when listening starts and ends.")) {
                        BlueSwitch(isOn: $app.sounds)
                    }
                    SettingsRow(title: L("On-screen indicator"),
                                description: L("Small waves in the middle of the screen while listening and transcribing.")) {
                        BlueSwitch(isOn: $app.showHUD)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: L("Startup"))
                SettingsCard {
                    SettingsRow(title: L("Open at login"),
                                description: app.launchError ?? L("WisperKit starts with your macOS session.")) {
                        BlueSwitch(isOn: $app.launchAtLogin)
                    }
                }
            }
            UpdatesSection()
        }
        .onAppear { microphones = AudioDevices.inputs() }
    }
}

// MARK: - Apps

struct AppsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Different settings for some apps, used when the dictation starts in them."))
                .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).padding(.bottom, 16)
            HStack {
                SectionTitle(text: L("Your apps"))
                Spacer()
                Menu {
                    let candidates = app.profileCandidates
                    if candidates.isEmpty { Text(L("No other open app")) }
                    ForEach(candidates) { candidate in
                        Button(candidate.name) { app.updateProfile(candidate) }
                    }
                } label: {
                    Label(L("Add an open app"), systemImage: "plus")
                        .font(.system(size: 12)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.pill))
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                .padding(.bottom, 8)
            }
            if app.profiles.isEmpty {
                SettingsCard {
                    SettingsRow(title: L("No app yet"),
                                description: L("Example: French and send with Return in Slack, English and typing in Terminal.")) { EmptyView() }
                }
            } else {
                SettingsCard {
                    ForEach(app.profiles) { profile in row(profile) }
                }
            }
        }
    }

    /// Nom et suppression sur une ligne, réglages dessous : quatre menus ne tiennent pas à côté du nom.
    private func row(_ profile: AppProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(profile.name).font(.system(size: 13)).foregroundStyle(Theme.text)
                Spacer()
                Button { app.removeProfile(profile.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(PillButtonStyle(foreground: Theme.secondary)).help(L("Remove"))
            }
            HStack(spacing: 6) {
                PillMenu(selection: binding(profile, \.language), options: [
                    (nil, L("Language")), ("auto", L("Auto-detect")), ("en", L("English")), ("fr", L("French")),
                ])
                PillMenu(selection: binding(profile, \.insertion), options: [
                    (nil, L("Insert as")), (.paste, L("Paste")), (.type, L("Type")),
                ])
                PillMenu(selection: binding(profile, \.translate), options: [
                    (nil, L("Translation")), (true, L("Translate")), (false, L("Don't translate")),
                ])
                PillMenu(selection: binding(profile, \.submit), options: [
                    (nil, L("Don't send")), (.enter, L("Send with Return")), (.modifierEnter, L("Send with ⌘Return")),
                ])
            }
        }
        .padding(.vertical, 12)
    }

    private func binding<T>(_ profile: AppProfile, _ key: WritableKeyPath<AppProfile, T>) -> Binding<T> {
        Binding(get: { app.profiles.first { $0.id == profile.id }?[keyPath: key] ?? profile[keyPath: key] },
                set: { var p = app.profiles.first { $0.id == profile.id } ?? profile; p[keyPath: key] = $0; app.updateProfile(p) })
    }
}

// MARK: - Vocabulaire

struct VocabularyPage: View {
    @Environment(AppModel.self) private var app

    /// Une ligne éditable ; l'identifiant garde le focus quand une ligne au-dessus disparaît.
    struct Row: Identifiable {
        let id = UUID()
        var entry: Vocabulary.Entry
    }

    /// Lignes en cours d'édition ; nil tant qu'on n'a rien touché (lues alors depuis les réglages).
    @State private var edited: [Row]?

    private var rows: [Row] {
        if let edited { return edited }
        let entries = Vocabulary.entries(from: app.vocabulary)
        return (entries.isEmpty ? [Vocabulary.Entry(heard: "")] : entries).map { Row(entry: $0) }
    }

    private func update(_ change: (inout [Row]) -> Void) {
        var next = rows
        change(&next)
        edited = next
        app.vocabulary = Vocabulary.text(from: next.map(\.entry))
    }

    private func binding<T>(_ id: UUID, _ key: WritableKeyPath<Vocabulary.Entry, T>) -> Binding<T> {
        Binding(get: { rows.first { $0.id == id }.map { $0.entry[keyPath: key] } ?? Vocabulary.Entry(heard: "")[keyPath: key] },
                set: { value in update { rows in
                    if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].entry[keyPath: key] = value }
                } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Names, acronyms and jargon WisperKit should get right."))
                .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).padding(.bottom, 16)
            SectionTitle(text: L("Your words"))
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(L("When I hear")).frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: 12)
                    Text(L("Write")).frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: 64)
                }
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .padding(.vertical, 10)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                    rowView(row, isFirst: index == 0)
                }
                Rectangle().fill(Theme.stroke).frame(height: 1)
                HStack {
                    Button { update { $0.append(Row(entry: Vocabulary.Entry(heard: ""))) } } label: {
                        Label(L("Add a word"), systemImage: "plus")
                    }
                    .buttonStyle(PillButtonStyle())
                    Spacer()
                }
                .padding(.vertical, 10)
            }
            .padding(.horizontal, 16)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.stroke, lineWidth: 1))
            // Fige les identifiants des lignes avant toute saisie (sinon chaque rendu en recrée).
            .onAppear { if edited == nil { edited = rows } }
            SectionTitle(text: L("How it works")).padding(.top, 18)
            SettingsCard {
                SettingsRow(title: L("Keep the spelling"),
                            description: L("Leave “Write” empty: the word is written with exactly this spelling and capitalization, even when slightly misheard. Whisper models also listen for it.")) {
                    example("KQL", L("same"))
                }
                SettingsRow(title: L("Fix a word"),
                            description: L("What the model writes on the left, what you want on the right.")) {
                    example("cool elle", "KQL")
                }
                SettingsRow(title: L("Remove a word"),
                            description: L("The eraser removes the word from the text.")) {
                    example("euh", L("removed"))
                }
            }
        }
    }

    private func rowView(_ row: Row, isFirst: Bool) -> some View {
        HStack(spacing: 10) {
            field(binding(row.id, \.heard), placeholder: isFirst ? "cool elle" : "")
            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.secondary).frame(width: 12)
            if row.entry.removes {
                Text(L("removed")).font(.system(size: 12)).italic().foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.selection.opacity(0.5)))
            } else {
                field(binding(row.id, \.written), placeholder: isFirst && row.entry.heard.isEmpty ? "KQL" : L("same"))
            }
            HStack(spacing: 4) {
                iconButton("eraser", help: L("Remove this word from the text"), active: row.entry.removes) {
                    update { rows in
                        if let i = rows.firstIndex(where: { $0.id == row.id }) { rows[i].entry.removes.toggle() }
                    }
                }
                iconButton("xmark", help: L("Remove")) {
                    update { rows in
                        rows.removeAll { $0.id == row.id }
                        if rows.isEmpty { rows.append(Row(entry: Vocabulary.Entry(heard: ""))) }
                    }
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 8)
    }

    private func field(_ text: Binding<String>, placeholder: String) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(Theme.secondary.opacity(0.7)))
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(Theme.text)
            .autocorrectionDisabled()
            .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.selection))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private func iconButton(_ symbol: String, help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11))
                .foregroundStyle(active ? Theme.blue : Theme.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(active ? Theme.blue.opacity(0.18) : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func example(_ heard: String, _ written: String) -> some View {
        HStack(spacing: 6) {
            Text(heard).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text)
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            Text(written).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
        }
        .fixedSize()
    }
}

// MARK: - Mises à jour

struct UpdatesSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var updater = app.updater
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L("Updates"))
            SettingsCard {
                SettingsRow(title: L("Check for updates automatically"),
                            description: L("Once a day, WisperKit asks GitHub for the latest version. Nothing else is sent.")) {
                    BlueSwitch(isOn: $updater.automaticChecks)
                }
                SettingsRow(title: L("Version %@", Self.version), description: status) {
                    Button(L("Check now")) { app.updater.checkNow() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!app.updater.canCheck)
                }
            }
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private var status: String {
        if let version = app.updater.availableVersion { return L("WisperKit %@ is available.", version) }
        guard let date = app.updater.lastCheck else { return L("Not checked yet.") }
        let when = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localizer.shared.locale))
        return L("Up to date · checked %@", when)
    }
}

// MARK: - Modèle

struct ModelPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: L("Installed and available models"))
                SettingsCard {
                    ForEach(WhisperModel.all) { model in
                        SettingsRow(title: model.title, description: "\(L(model.detail)) · \(L(model.size))",
                                    badge: model.id == app.modelID ? L("active") : nil) {
                            trailing(for: model)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: L("Storage"))
                SettingsCard {
                    SettingsRow(title: L("Models folder"),
                                description: "~/Library/Application Support/WisperKit · \(usage)") {
                        Button(L("Show")) {
                            try? FileManager.default.createDirectory(at: ModelStore.baseURL, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([ModelStore.baseURL])
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
    }

    private var usage: String {
        _ = app.installed
        return ByteCountFormatter.string(fromByteCount: ModelStore.diskUsage(), countStyle: .file)
    }

    @ViewBuilder private func trailing(for model: WhisperModel) -> some View {
        let isActive = model.id == app.modelID
        if isActive {
            switch app.modelState {
            case .downloading(let f): progress(f)
            case .loading: ProgressView().controlSize(.small)
            case .ready: Image(systemName: "checkmark").foregroundStyle(Theme.text)
            case .failed:
                Button(L("Retry")) { Task { await app.loadActiveModel() } }.buttonStyle(PillButtonStyle())
            case .missing:
                Button(L("Download")) { Task { await app.loadActiveModel() } }.buttonStyle(PillButtonStyle())
            }
        } else if let f = app.downloads[model.id] {
            progress(f)
        } else if app.installed.contains(model.id) {
            HStack(spacing: 8) {
                Button { app.delete(model) } label: { Image(systemName: "trash") }
                    .buttonStyle(PillButtonStyle(foreground: Theme.secondary)).help(L("Delete model"))
                Button(L("Use")) { app.use(model) }.buttonStyle(PillButtonStyle())
            }
        } else {
            Button { app.download(model) } label: { Label(L("Download"), systemImage: "arrow.down") }
                .buttonStyle(PillButtonStyle())
        }
    }

    private func progress(_ fraction: Double) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: fraction).frame(width: 90).tint(Theme.blue)
            Text("\(Int(fraction * 100)) %").font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: - Clavier

struct KeyboardPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L("Shortcut"))
            SettingsCard {
                SettingsRow(title: L("Start / stop dictation"), description: L("Works from any app.")) {
                    KeyboardShortcuts.Recorder(for: .toggleDictation).frame(width: 150)
                }
                SettingsRow(title: L("Mode"), description: app.mode.detail) {
                    PillMenu(selection: $app.mode, options: TriggerMode.allCases.map { ($0, $0.label) })
                }
                SettingsRow(title: L("Cancel with Esc"), description: L("Pressing Esc while listening discards the recording.")) {
                    BlueSwitch(isOn: $app.escapeCancels)
                }
            }
        }
    }
}

// MARK: - Autorisations

struct PermissionsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var accessibility = TextInserter.hasAccessibility
    @State private var mic = false
    @State private var micDenied = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "macOS")
            SettingsCard {
                SettingsRow(title: L("Microphone"), description: L("To record your voice. Nothing leaves your Mac.")) {
                    if mic {
                        granted
                    } else if micDenied {
                        openButton { AppModel.openPrivacyPane("Privacy_Microphone") }
                    } else {
                        Button(L("Allow")) { Task { _ = await app.requestMicrophone(); refresh() } }
                            .buttonStyle(PillButtonStyle())
                    }
                }
                SettingsRow(title: L("Accessibility"),
                            description: L("To write the text at your cursor. Without it, the text stays in the clipboard.")) {
                    if accessibility {
                        granted
                    } else {
                        openButton {
                            TextInserter.requestAccessibility()
                            AppModel.openPrivacyPane("Privacy_Accessibility")
                        }
                    }
                }
            }
            Text(L("If inserting stops working after an update: System Settings > Accessibility, remove WisperKit with − then add it back with +."))
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondary).padding(.top, 10)
            SectionTitle(text: L("Setup guide")).padding(.top, 18)
            SettingsCard {
                SettingsRow(title: L("Welcome screens"),
                            description: L("Permissions, model choice and a first test dictation, step by step.")) {
                    Button(L("Open")) { openWindow(id: WisperKitApp.onboardingWindowID) }
                        .buttonStyle(PillButtonStyle())
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in refresh() }
    }

    private var granted: some View {
        Label(L("Allowed"), systemImage: "checkmark.circle")
            .font(.system(size: 12)).foregroundStyle(Theme.green)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Theme.pill))
    }

    private func openButton(_ action: @escaping () -> Void) -> some View {
        Button(L("Open Settings"), action: action)
            .buttonStyle(PillButtonStyle(foreground: Theme.danger, fill: Theme.dangerFill))
    }

    private func refresh() {
        accessibility = TextInserter.hasAccessibility
        mic = app.micAuthorized
        micDenied = app.micDenied
    }
}
