import AppKit
import ScreenCaptureKit

/// Owns the capture flows: target display, overlays, capture, window
/// composition and the configured after-capture action.
@MainActor
final class CaptureCoordinator {
    private let settings: SettingsStore
    private let captureService: ScreenCaptureService
    private let history: HistoryStore
    private let tracker: PreviousAppTracker
    /// Reports after-capture and editor copy/save results.
    private let showHUD: (String) -> Void
    /// Receives the image when the after-capture action is copy.
    private let pasteboard: NSPasteboard

    private(set) var isCapturing = false
    private var areaSelection: AreaSelectionController?
    private var windowSelection: WindowSelectionController?
    private(set) var editors: [EditorWindowController] = []

    init(
        settings: SettingsStore,
        captureService: ScreenCaptureService,
        showHUD: @escaping (String) -> Void,
        pasteboard: NSPasteboard = .general,
        history: HistoryStore,
        tracker: PreviousAppTracker
    ) {
        self.settings = settings
        self.captureService = captureService
        self.showHUD = showHUD
        self.pasteboard = pasteboard
        self.history = history
        self.tracker = tracker
    }

    // MARK: - Flows

    func beginScreen() {
        begin {
            let frame = try await self.captureService.captureScreen()
            self.finishCapture(frame.image, kind: .screen)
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
            self.finishCapture(image, kind: .area)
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
            self.finishCapture(composed, kind: .window)
        }
    }

    // MARK: - Internals

    private func begin(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isCapturing else { return }
        // The app frontmost when the capture starts is the paste target; the
        // overlay and the editor must not replace it.
        tracker.recordFrontmostApp()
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

    /// Stores the flattened capture in history, then routes it through the
    /// configured after-capture action (spec §6). A failed history insert must
    /// not block the capture or the action.
    func finishCapture(_ image: CGImage, kind: CaptureKind) {
        let entry: HistoryEntry?
        do {
            entry = try history.insert(image: image, kind: kind)
        } catch {
            NSLog("Screenshots: history insert failed: \(error)")
            entry = nil
        }
        switch settings.afterCaptureAction {
        case .edit:
            presentEditor(for: image, kind: kind, historyEntryID: entry?.id)
        case .copy:
            if PasteboardWriter.copy(image, to: pasteboard) {
                showHUD("Copied")
            } else {
                showHUD("Copy failed")
            }
        case .save:
            do {
                let url = try ScreenshotFileWriter.save(
                    image,
                    in: settings.saveDirectory,
                    template: settings.filenameTemplate,
                    kind: kind
                )
                showHUD("Saved to \(url.lastPathComponent)")
            } catch {
                showHUD("Save failed")
            }
        }
    }

    /// Opens an editor for an existing history entry (part D's history
    /// window). Edited entries reopen on their base image with their saved
    /// annotations; legacy entries without a base image open flattened and
    /// become editable once exported. A successful copy/save replaces the
    /// stored flattened image, base image and annotations.
    func openEditor(for entry: HistoryEntry) {
        if let base = history.baseImage(for: entry.id) {
            presentEditor(
                for: base,
                kind: entry.kind,
                historyEntryID: entry.id,
                annotations: entry.annotations
            )
        } else if let image = history.image(for: entry.id) {
            presentEditor(for: image, kind: entry.kind, historyEntryID: entry.id)
        }
    }

    /// Opens an editor window for a finished capture and keeps it alive until
    /// it closes.
    private func presentEditor(
        for image: CGImage,
        kind: CaptureKind,
        historyEntryID: UUID? = nil,
        annotations: [Annotation] = []
    ) {
        let onExport: ((CGImage, CGImage, [Annotation]) -> Void)?
        if let historyEntryID {
            onExport = { [weak self] flattenedImage, baseImage, annotations in
                guard let self else { return }
                do {
                    try self.history.updateEdit(
                        entryID: historyEntryID,
                        flattenedImage: flattenedImage,
                        baseImage: baseImage,
                        annotations: annotations
                    )
                } catch {
                    NSLog("Screenshots: history update failed: \(error)")
                }
            }
        } else {
            onExport = nil
        }

        let editor = EditorWindowController(
            image: image,
            kind: kind,
            annotations: annotations,
            settings: settings,
            onHUD: showHUD,
            pasteboard: pasteboard,
            historyEntryID: historyEntryID,
            onExport: onExport
        )
        editor.onClose = { [weak self] editor in
            self?.editors.removeAll { $0 === editor }
        }
        editors.append(editor)

        // The previous non-activating overlay can leave us inactive; the
        // controller handles activation, ordering and key focus, including
        // retrying until the asynchronous activation lands.
        editor.showAndFocus()
    }
}
