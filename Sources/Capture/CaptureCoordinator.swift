import AppKit
import ScreenCaptureKit

/// Owns the capture flows: target display, overlays, capture, window
/// composition and opening the editor.
@MainActor
final class CaptureCoordinator {
    private let settings: SettingsStore
    private let captureService: ScreenCaptureService
    /// Reports editor copy/save results.
    private let hud: HUDPanel

    private(set) var isCapturing = false
    private var areaSelection: AreaSelectionController?
    private var windowSelection: WindowSelectionController?
    private var editors: [EditorWindowController] = []

    init(settings: SettingsStore, captureService: ScreenCaptureService, hud: HUDPanel) {
        self.settings = settings
        self.captureService = captureService
        self.hud = hud
    }

    // MARK: - Flows

    func beginScreen() {
        begin {
            let frame = try await self.captureService.captureScreen()
            self.presentEditor(for: frame.image, kind: .screen)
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
            let pixelScale = self.captureService.pointPixelScale(for: display, in: content)
            let area = await selection.select(on: screen, pixelScale: pixelScale)
            self.areaSelection = nil

            guard let area else { return }
            // Give the window server a main-queue turn to remove the overlay.
            await self.waitForDisplay()

            let image = try await self.captureService.capture(area: area, in: display)
            self.presentEditor(for: image, kind: .area)
        }
    }

    func beginWindow() {
        begin {
            let content = try await self.captureService.shareableContent()
            guard let (display, screen) = self.targetDisplay(in: content) else {
                throw ScreenCaptureError.noDisplayForPointer
            }

            // Capture the exact display the overlay will cover, with the
            // shareable content already in hand.
            let frozen = try await self.captureService.capture(display: display, in: content)
            let selection = WindowSelectionController(frozenImage: frozen.image)
            self.windowSelection = selection
            let window = await selection.select(on: screen, content: content)
            self.windowSelection = nil

            guard let window else { return }
            await self.waitForDisplay()

            let captured = try await self.captureService.capture(window: window)
            let composed = WindowComposer.compose(
                window: captured.image,
                mode: self.settings.windowBackground,
                color: self.settings.solidBackgroundColor,
                scale: captured.scale,
                cornerRadius: window.windowLayer == 0 ? 12 : 0
            )
            self.presentEditor(for: composed, kind: .window)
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

    /// Hands the main queue one turn so the overlay is really off-screen before
    /// the display is captured.
    private func waitForDisplay() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    /// Opens an editor window for a finished capture and keeps it alive until
    /// it closes.
    private func presentEditor(for image: CGImage, kind: CaptureKind) {
        let editor = EditorWindowController(
            image: image,
            kind: kind,
            settings: settings,
            onHUD: hud.show
        )
        editor.onClose = { [weak self] editor in
            self?.editors.removeAll { $0 === editor }
        }
        editors.append(editor)

        // The accessory app and the previous non-activating overlay can leave
        // us inactive; force the editor to the front and give it key focus.
        _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        editor.showWindow(nil)
        editor.window?.makeKeyAndOrderFront(nil)
        editor.window?.orderFrontRegardless()
        editor.focusCanvas()
    }
}
