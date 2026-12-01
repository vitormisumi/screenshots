import AppKit

/// Holds the long-lived objects of the running app. Later tasks add the
/// editor, history and settings coordinators here.
@MainActor
final class AppEnvironment {
    let settings: SettingsStore

    private let captureService: ScreenCaptureService
    private let hud: HUDPanel

    private(set) var statusItemController: StatusItemController?
    private var isCapturing = false

    init(settings: SettingsStore) {
        self.settings = settings
        self.captureService = ScreenCaptureService()
        self.hud = HUDPanel()
    }

    func start() {
        let statusItemController = StatusItemController(settings: settings)
        statusItemController.onCaptureScreen = { [weak self] in
            self?.captureScreen()
        }
        statusItemController.refresh()
        self.statusItemController = statusItemController
    }

    // MARK: - Capture

    /// Temporary until Task 6: capture the mouse display and copy it straight
    /// to the pasteboard.
    private func captureScreen() {
        guard !isCapturing else { return }
        isCapturing = true

        Task { @MainActor in
            defer { isCapturing = false }
            do {
                let frame = try await captureService.captureScreen()
                copyToPasteboard(frame.image)
                hud.show("Copied")
            } catch is CancellationError {
                return
            } catch {
                if Permissions.isScreenRecordingDenied(error) {
                    Permissions.presentScreenRecordingDeniedAlert()
                } else {
                    Permissions.presentCaptureFailedAlert(error)
                }
            }
        }
    }

    private func copyToPasteboard(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        if let png = ImageIO.pngData(image) {
            item.setData(png, forType: .png)
        }
        if let tiff = ImageIO.tiffData(image) {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
    }
}
