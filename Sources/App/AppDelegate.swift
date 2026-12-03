import AppKit

/// Owns the app-level object graph. No storyboard or nib is used: the app is
/// started from `main.swift` and builds its UI in code.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // The XCTest host launches this app too. Building the environment there
        // would open and prune the real history, write real defaults and sync
        // the real login-item flag, so the hosted test run stops here.
        guard !AppEnvironment.isRunningTests else { return }

        let environment = AppEnvironment(settings: SettingsStore())
        environment.start()
        self.environment = environment
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
