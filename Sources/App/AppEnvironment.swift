import AppKit

/// Holds the long-lived objects of the running app: settings, history, the
/// previous-app tracker, the status item and the windows.
@MainActor
final class AppEnvironment {
    let settings: SettingsStore
    let history: HistoryStore
    let tracker: PreviousAppTracker
    let loginItem: LoginItemController

    private let captureCoordinator: CaptureCoordinator
    private(set) var statusItemController: StatusItemController?
    private(set) var historyWindow: HistoryWindowController?
    private(set) var hotkeyManager: HotkeyManager?
    private(set) var settingsWindow: SettingsWindowController?

    init(settings: SettingsStore) {
        self.settings = settings
        self.loginItem = LoginItemController(settings: settings)
        let hud = HUDPanel()
        let history = HistoryStore(directory: Self.defaultHistoryDirectory())
        self.history = history
        let tracker = PreviousAppTracker()
        self.tracker = tracker
        self.captureCoordinator = CaptureCoordinator(
            settings: settings,
            captureService: ScreenCaptureService(),
            showHUD: { hud.show($0) },
            history: history,
            tracker: tracker
        )
        // One history window for the app's lifetime. It closes itself before
        // handing an entry to the editor and before starting a capture from
        // its empty state.
        self.historyWindow = HistoryWindowController(
            store: history,
            settings: settings,
            onHUD: { hud.show($0) },
            onEdit: { [weak self] entry in
                self?.captureCoordinator.openEditor(for: entry)
            },
            onCaptureScreen: { [weak self] in
                self?.historyWindow?.close()
                self?.captureCoordinator.beginScreen()
            },
            onCaptureArea: { [weak self] in
                self?.historyWindow?.close()
                self?.captureCoordinator.beginArea()
            },
            onCaptureWindow: { [weak self] in
                self?.historyWindow?.close()
                self?.captureCoordinator.beginWindow()
            },
            dependencies: HistoryWindowController.liveDependencies(tracker: tracker)
        )
        tracker.start()
        self.hotkeyManager = HotkeyManager(settings: settings) { [weak self] kind in
            guard let self else { return }
            switch kind {
            case .screen: self.captureCoordinator.beginScreen()
            case .area: self.captureCoordinator.beginArea()
            case .window: self.captureCoordinator.beginWindow()
            }
        }
    }

    /// `true` while the unit-test bundle hosts this app.
    /// `applicationDidFinishLaunching` returns before constructing the
    /// environment on a test launch, so the `start()` gates remain only as
    /// defence in depth for direct construction under tests; a real launch is
    /// unaffected.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// `~/Library/Application Support/Screenshots/History`, with a home-based
    /// fallback for the rare case the URL lookup comes back empty.
    private static func defaultHistoryDirectory() -> URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return applicationSupport.appendingPathComponent("Screenshots/History", isDirectory: true)
    }

    /// Opens the single settings window, creating it on first use. The window
    /// outlives closes, so showing it again brings back the same instance with
    /// its saved frame.
    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                settings: settings,
                loginItem: loginItem,
                hotkeyManager: hotkeyManager
            )
        }
        settingsWindow?.show()
    }

    /// Shows the single history window. It is created at launch, so this only
    /// brings the existing instance forward.
    func showHistory() {
        historyWindow?.show()
    }

    func start() {
        // The test host would otherwise claim ⇧⌘1/2/3 on every test run.
        if !Self.isRunningTests {
            hotkeyManager?.register()
        }

        let statusItemController = StatusItemController(settings: settings)
        statusItemController.onCaptureScreen = { [weak self] in
            self?.captureCoordinator.beginScreen()
        }
        statusItemController.onCaptureArea = { [weak self] in
            self?.captureCoordinator.beginArea()
        }
        statusItemController.onCaptureWindow = { [weak self] in
            self?.captureCoordinator.beginWindow()
        }
        statusItemController.onShowHistory = { [weak self] in
            self?.historyWindow?.show()
        }
        statusItemController.onShowSettings = { [weak self] in
            self?.showSettings()
        }
        statusItemController.refresh()
        self.statusItemController = statusItemController

        // Let the launch work finish first, then explain the macOS conflict on
        // the next main-queue turn. The unit-test host launches this app too; a
        // modal launch alert would keep the test host from terminating, so the
        // notice is only scheduled for a real launch.
        if !Self.isRunningTests {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated {
                    HotkeyConflictNotice.presentIfNeeded(settings: self.settings)
                }
            }
        }
    }
}
