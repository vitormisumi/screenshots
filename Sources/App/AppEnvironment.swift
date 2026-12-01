import AppKit

/// Holds the long-lived objects of the running app. Later tasks add the
/// capture, editor, history and settings coordinators here.
@MainActor
final class AppEnvironment {
    let settings: SettingsStore

    private(set) var statusItemController: StatusItemController?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func start() {
        let statusItemController = StatusItemController(settings: settings)
        statusItemController.refresh()
        self.statusItemController = statusItemController
    }
}
