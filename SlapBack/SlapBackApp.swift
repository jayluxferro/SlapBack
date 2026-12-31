import SwiftUI

@MainActor
enum AppState {
    static let engine = SlapEngine()
    static let settings = SettingsStore()
}

@main
struct SlapBackApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var engine = AppState.engine
    @ObservedObject private var settings = AppState.settings

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(engine: engine, settings: settings)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: engine.menuBarBounce ? "hand.raised" : "hand.raised.fill")
                if settings.showCountInMenuBar && engine.isRunning && engine.slapCount > 0 {
                    Text("\(engine.slapCount)")
                        .font(.caption)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOtherInstances()

        Task { @MainActor in
            let engine = AppState.engine
            let settings = AppState.settings

            settings.applyAll(to: engine)

            if !settings.hasCompletedOnboarding {
                showOnboarding(engine: engine, settings: settings)
            } else {
                engine.start()
            }
        }
    }

    /// Ensure only one SlapBack instance runs at a time so upgrades never trigger duplicate HUDs or audio.
    private func terminateOtherInstances() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.slapback.app"
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in running where app.processIdentifier != currentPID {
            if !app.terminate() {
                app.forceTerminate()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppState.engine.stop()
            AppState.engine.hotkey.unregister()
        }
    }

    @MainActor
    private func showOnboarding(engine: SlapEngine, settings: SettingsStore) {
        WindowManager.shared.openSwiftUI(
            id: "onboarding",
            title: "Welcome to SlapBack",
            width: 440,
            height: 360,
            view: OnboardingView(
                engine: engine,
                settings: settings,
                hasCompletedOnboarding: Binding(
                    get: { settings.hasCompletedOnboarding },
                    set: { done in
                        settings.hasCompletedOnboarding = done
                        if done {
                            settings.applyAll(to: engine)
                            engine.start()
                            WindowManager.shared.close(id: "onboarding")
                        }
                    }
                )
            )
        )
    }
}
