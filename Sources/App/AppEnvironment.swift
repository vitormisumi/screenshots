import AppKit

/// Holds the long-lived objects of the running app: settings, history and the
/// previous-app tracker. Later tasks add the history window here.
@MainActor
final class AppEnvironment {
    let settings: SettingsStore
    let history: HistoryStore
    let tracker: PreviousAppTracker

    private let captureCoordinator: CaptureCoordinator
    private(set) var statusItemController: StatusItemController?

    init(settings: SettingsStore) {
        self.settings = settings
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
        tracker.start()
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

    func start() {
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
        statusItemController.refresh()
        self.statusItemController = statusItemController
    }
}
