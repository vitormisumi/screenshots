import AppKit

/// Owns the app-level object graph. No storyboard or nib is used: the app is
/// started from `main.swift` and builds its UI in code.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?
    /// Kept for the app's lifetime: `NSMenuItem` does not retain its target.
    private var mainMenuController: MainMenuController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // The XCTest host launches this app too. Building the environment there
        // would open and prune the real history, write real defaults and sync
        // the real login-item flag, so the hosted test run stops here.
        guard !AppEnvironment.isRunningTests else { return }

        let environment = AppEnvironment(settings: SettingsStore())
        environment.start()
        self.environment = environment

        let mainMenuController = MainMenuController(
            onShowSettings: { [weak self] in self?.environment?.showSettings() },
            onShowHistory: { [weak self] in self?.environment?.showHistory() }
        )
        mainMenuController.install()
        self.mainMenuController = mainMenuController
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
