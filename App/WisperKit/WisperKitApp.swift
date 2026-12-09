import SwiftUI

@main
struct WisperKitApp: App {
    static let settingsWindowID = "settings"
    static let onboardingWindowID = "onboarding"

    @State private var app: AppModel

    init() {
        let model = AppModel()
        _app = State(initialValue: model)
        #if DEBUG
        Snapshots.runIfRequested(app: model)
        Snapshots.runSelfTestIfRequested(app: model)
        Snapshots.renderIconIfRequested()
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView().environment(app)
        } label: {
            MenuBarIcon(dictation: app.dictation.state, model: app.modelState)
        }
        .menuBarExtraStyle(.window)

        Window("WisperKit Settings", id: Self.settingsWindowID) {
            SettingsView()
                .environment(app)
                .onAppear { NSApp.activate() }
        }
        .defaultLaunchBehavior(.suppressed)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Welcome to WisperKit", id: Self.onboardingWindowID) {
            OnboardingView(model: app.activeModel)
                .environment(app)
                .onAppear { NSApp.activate() }
        }
        // Au premier lancement, l'accueil s'ouvre seul pour guider l'installation.
        .defaultLaunchBehavior(app.isFirstLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}
