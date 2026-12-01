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
                let encoded = await encode(frame.image)

                // Only touch the pasteboard once the PNG exists; a failed
                // encode leaves the previous clipboard contents intact.
                guard let png = encoded.png else {
                    throw CaptureCopyError.encodingFailed
                }
                try copyToPasteboard(png: png, tiff: encoded.tiff)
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

    /// Encodes off the main actor so a native-resolution capture does not block
    /// the menu bar while the PNG and TIFF are produced.
    private func encode(_ image: CGImage) async -> EncodedImage {
        let box = SendableImage(image: image)
        return await Task.detached(priority: .userInitiated) {
            EncodedImage(
                png: ImageIO.pngData(box.image),
                tiff: ImageIO.tiffData(box.image)
            )
        }.value
    }

    private func copyToPasteboard(png: Data, tiff: Data?) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff {
            item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else {
            throw CaptureCopyError.pasteboardWriteFailed
        }
    }
}

/// `CGImage` is immutable, so moving it to the encoding task is safe even
/// though Core Graphics types are not marked `Sendable`.
private struct SendableImage: @unchecked Sendable {
    let image: CGImage
}

private struct EncodedImage {
    let png: Data?
    let tiff: Data?
}

private enum CaptureCopyError: LocalizedError {
    case encodingFailed
    case pasteboardWriteFailed

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "The screenshot could not be encoded as PNG."
        case .pasteboardWriteFailed:
            return "The screenshot could not be written to the pasteboard."
        }
    }
}
