import AppKit
import SwiftUI

/// Hosts one editor window for a captured image. Closing the window discards
/// the annotations and leaves the capture untouched.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private static let autosaveBase = "ScreenshotsEditorWindow"

    let state: EditorState
    let kind: CaptureKind
    private let settings: SettingsStore
    private let pasteboard: NSPasteboard
    var onHUD: (String) -> Void
    var onClose: ((EditorWindowController) -> Void)?

    init(
        image: CGImage,
        kind: CaptureKind,
        settings: SettingsStore,
        onHUD: @escaping (String) -> Void,
        pasteboard: NSPasteboard = .general
    ) {
        self.state = EditorState(image: image)
        self.kind = kind
        self.settings = settings
        self.onHUD = onHUD
        self.pasteboard = pasteboard

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.title = "Edit Screenshot"
        window.contentMinSize = NSSize(width: 640, height: 480)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: EditorView(
            state: state,
            onCopy: { [weak self] in self?.exportCopy() },
            onSave: { [weak self] in self?.exportSave() }
        ))
        configureFrame(for: image, window: window)
    }

    // MARK: - Export

    /// Flattens the image and writes PNG + TIFF to the pasteboard. Success
    /// closes the editor; a failed write reports an error and keeps it open.
    func exportCopy() {
        commitInlineTextIfNeeded()
        guard PasteboardWriter.copy(state.render(), to: pasteboard) else {
            onHUD("Copy failed")
            return
        }
        onHUD("Copied")
        close()
    }

    /// Flattens the image and writes it through the settings folder and
    /// filename template. Success reports the filename and closes the editor;
    /// a failed write keeps the editor open so the annotations are not lost.
    func exportSave() {
        commitInlineTextIfNeeded()
        do {
            let url = try ScreenshotFileWriter.save(
                state.render(),
                in: settings.saveDirectory,
                template: settings.filenameTemplate,
                kind: kind
            )
            onHUD("Saved to \(url.lastPathComponent)")
            close()
        } catch {
            onHUD("Save failed")
        }
    }

    /// A pill click does not necessarily resign an open inline text field
    /// before the action runs, so both export paths commit it first. The
    /// canvas seam is a no-op when nothing is being edited and when the
    /// keyboard path already committed.
    private func commitInlineTextIfNeeded() {
        guard let window,
              let canvas = Self.findCanvas(in: window.contentView) else {
            return
        }
        canvas.commitInlineTextForExport()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        // A closed window keeps its content view, so stop the key monitor here.
        if let canvas = Self.findCanvas(in: window?.contentView) {
            canvas.stop()
        }
        onClose?(self)
    }

    /// Makes the canvas the window's first responder, immediately and again
    /// after the SwiftUI hierarchy has laid out.
    func focusCanvas() {
        focusCanvasNow()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.focusCanvasNow()
            }
        }
    }

    private func focusCanvasNow() {
        guard let window,
              let canvas = Self.findCanvas(in: window.contentView) else {
            return
        }
        window.makeFirstResponder(canvas)
    }

    private func configureFrame(for image: CGImage, window: NSWindow) {
        Self.assignAutosaveName(to: window)
        let autosaveName = window.frameAutosaveName
        if !autosaveName.isEmpty, window.setFrameUsingName(autosaveName) {
            return
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Default 1100 × 760, shrunk to keep the image inside 70% of the
        // visible frame, never below the 640 × 480 minimum.
        let maxWidth = max(640, visible.width * 0.7)
        let maxHeight = max(480, visible.height * 0.7)
        let desiredWidth = min(1100, CGFloat(image.width) + 80)
        let desiredHeight = min(760, CGFloat(image.height) + 140)
        let width = min(max(640, desiredWidth), maxWidth)
        let height = min(max(480, desiredHeight), maxHeight)

        window.setContentSize(NSSize(width: width, height: height))
        window.centerOnMouseScreen()
    }

    /// Uses the base autosave name when it is free, otherwise the first free
    /// `-2`, `-3`, … suffix, and a UUID suffix if every attempt is refused.
    /// Closing an editor frees its name for the next one.
    private static func assignAutosaveName(to window: NSWindow) {
        if window.setFrameAutosaveName(autosaveBase) {
            return
        }
        for index in 2...100 {
            if window.setFrameAutosaveName("\(autosaveBase)-\(index)") {
                return
            }
        }
        _ = window.setFrameAutosaveName("\(autosaveBase)-\(UUID().uuidString.prefix(8))")
    }

    private static func findCanvas(in view: NSView?) -> CanvasView? {
        guard let view else { return nil }
        if let canvas = view as? CanvasView {
            return canvas
        }
        for subview in view.subviews {
            if let canvas = findCanvas(in: subview) {
                return canvas
            }
        }
        return nil
    }
}
