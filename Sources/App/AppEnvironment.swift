import AppKit

/// Holds the long-lived objects of the running app. Later tasks add the
/// editor, history and settings coordinators here.
@MainActor
final class AppEnvironment {
    let settings: SettingsStore

    private let captureCoordinator: CaptureCoordinator
    private(set) var statusItemController: StatusItemController?

    init(settings: SettingsStore) {
        self.settings = settings
        self.captureCoordinator = CaptureCoordinator(
            settings: settings,
            captureService: ScreenCaptureService(),
            hud: HUDPanel()
        )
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
