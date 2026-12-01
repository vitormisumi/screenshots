import AppKit
import ScreenCaptureKit

/// Owns the capture flows: target display, overlays, capture, window
/// composition and the temporary copy-to-pasteboard path (replaced in Task 6).
@MainActor
final class CaptureCoordinator {
    private let settings: SettingsStore
    private let captureService: ScreenCaptureService
    private let hud: HUDPanel

    private(set) var isCapturing = false
    private var areaSelection: AreaSelectionController?
    private var windowSelection: WindowSelectionController?

    init(settings: SettingsStore, captureService: ScreenCaptureService, hud: HUDPanel) {
        self.settings = settings
        self.captureService = captureService
        self.hud = hud
    }

    // MARK: - Flows

    func beginScreen() {
        begin {
            let frame = try await self.captureService.captureScreen()
            try await self.copy(frame.image)
        }
    }

    func beginArea() {
        begin {
            let content = try await self.captureService.shareableContent()
            guard let (display, screen) = self.targetDisplay(in: content) else {
                throw ScreenCaptureError.noDisplayForPointer
            }

            let selection = AreaSelectionController()
            self.areaSelection = selection
            let area = await selection.select(on: screen)
            self.areaSelection = nil

            guard let area else { return }
            // Let the compositor draw one frame without the overlay.
            await Task.yield()

            let image = try await self.captureService.capture(area: area, in: display)
            try await self.copy(image)
        }
    }

    func beginWindow() {
        begin {
            let content = try await self.captureService.shareableContent()
            guard let (_, screen) = self.targetDisplay(in: content) else {
                throw ScreenCaptureError.noDisplayForPointer
            }

            let frozen = try await self.captureService.captureScreen()
            let selection = WindowSelectionController(frozenImage: frozen.image)
            self.windowSelection = selection
            let window = await selection.select(on: screen, content: content)
            self.windowSelection = nil

            guard let window else { return }
            await Task.yield()

            let image = try await self.captureService.capture(window: window)
            let composed = WindowComposer.compose(
                window: image,
                mode: self.settings.windowBackground,
                color: self.settings.solidBackgroundColor,
                scale: frozen.scale,
                cornerRadius: window.windowLayer == 0 ? 12 : 0
            )
            try await self.copy(composed)
        }
    }

    // MARK: - Internals

    private func begin(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isCapturing else { return }
        isCapturing = true

        Task { @MainActor in
            defer { isCapturing = false }
            do {
                try await operation()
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

    private func targetDisplay(in content: SCShareableContent) -> (SCDisplay, NSScreen)? {
        ScreenGeometry.display(
            for: NSEvent.mouseLocation,
            in: NSScreen.screens,
            displays: content.displays
        )
    }

    /// Temporary until Task 6: encode off the main actor and copy PNG + TIFF to
    /// the pasteboard, then show the HUD.
    private func copy(_ image: CGImage) async throws {
        let encoded = await encode(image)
        guard let png = encoded.png else {
            throw CaptureCopyError.encodingFailed
        }
        try writeToPasteboard(png: png, tiff: encoded.tiff)
        hud.show("Copied")
    }

    private func encode(_ image: CGImage) async -> EncodedImage {
        let box = SendableImage(image: image)
        return await Task.detached(priority: .userInitiated) {
            EncodedImage(
                png: ImageIO.pngData(box.image),
                tiff: ImageIO.tiffData(box.image)
            )
        }.value
    }

    private func writeToPasteboard(png: Data, tiff: Data?) throws {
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
