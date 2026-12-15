import AppKit
import SwiftUI

/// Hosts one editor window for a captured image. Closing the window discards
/// the annotations and leaves the capture untouched.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private static let autosaveBase = "ScreenshotsEditorWindow"

    let state: EditorState
    let kind: CaptureKind
    /// The history entry this editor replaces on a successful export, when it
    /// was opened from a capture or a history entry.
    let historyEntryID: UUID?
    private let settings: SettingsStore
    private let pasteboard: NSPasteboard
    private let onImageExported: ((CGImage) -> Void)?
    private let onExport: ((CGImage, CGImage, [Annotation]) -> Void)?
    var onHUD: (String) -> Void
    var onClose: ((EditorWindowController) -> Void)?

    /// Delays for the bounded activation retry. The app is an accessory
    /// (`LSUIElement`), so activation can land after the first `showWindow`.
    private static let focusRecoveryDelays: [TimeInterval] = [0.05, 0.1, 0.2, 0.4]
    private var focusRecoveryToken = 0
    private var focusRecoveryWorkItems: [DispatchWorkItem] = []

    init(
        image: CGImage,
        kind: CaptureKind,
        annotations: [Annotation] = [],
        settings: SettingsStore,
        onHUD: @escaping (String) -> Void,
        pasteboard: NSPasteboard = .general,
        historyEntryID: UUID? = nil,
        onImageExported: ((CGImage) -> Void)? = nil,
        onExport: ((CGImage, CGImage, [Annotation]) -> Void)? = nil
    ) {
        self.state = EditorState(image: image, annotations: annotations)
        self.kind = kind
        self.historyEntryID = historyEntryID
        self.settings = settings
        self.onHUD = onHUD
        self.pasteboard = pasteboard
        self.onImageExported = onImageExported
        self.onExport = onExport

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
    /// reports the flattened image to the history hook and closes the editor;
    /// a failed write reports an error and keeps it open.
    func exportCopy() {
        commitInlineTextIfNeeded()
        let image = state.render()
        guard PasteboardWriter.copy(image, to: pasteboard) else {
            onHUD("Copy failed")
            return
        }
        onImageExported?(image)
        onExport?(image, state.image, state.annotations)
        onHUD("Copied")
        close()
    }

    /// Flattens the image and writes it through the settings folder and
    /// filename template. Success reports the flattened image to the history
    /// hook, reports the filename and closes the editor; a failed write keeps
    /// the editor open so the annotations are not lost.
    func exportSave() {
        commitInlineTextIfNeeded()
        let image = state.render()
        do {
            let url = try ScreenshotFileWriter.save(
                image,
                in: settings.saveDirectory,
                template: settings.filenameTemplate,
                kind: kind
            )
            onImageExported?(image)
            onExport?(image, state.image, state.annotations)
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
        cancelFocusRecovery()
        // A closed window keeps its content view, so stop the key monitor here.
        if let canvas = Self.findCanvas(in: window?.contentView) {
            canvas.stop()
        }
        onClose?(self)
    }

    /// Shown when the window really becomes key, which may happen after the
    /// asynchronous app activation lands. The open inline text field owns the
    /// keyboard then, so it must keep first responder.
    func windowDidBecomeKey(_ notification: Notification) {
        cancelFocusRecovery()
        guard !state.isInlineTextEditing else { return }
        focusCanvas()
    }

    // MARK: - Focus

    /// Shows the editor and makes it key. The app is an accessory
    /// (`LSUIElement`) and is normally inactive right after a capture, and an
    /// inactive app cannot key a window. `NSApp.activate()` is asynchronous, so
    /// ordering the window before activation lands leaves it visible but not
    /// key, and shortcuts do not reach the canvas. `activate(ignoringOtherApps:)`
    /// is deprecated on macOS 14+ but is still the reliable activation path for
    /// an accessory app; the bounded retry below covers activation that lands
    /// after the first attempt.
    func showAndFocus() {
        activateAndOrderFront()
        focusCanvas()
        startFocusRecovery()
    }

    private func activateAndOrderFront() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// A few time-boxed attempts, not an unbounded timer. The token invalidates
    /// stale attempts when the editor closes, is re-shown, or becomes key.
    private func startFocusRecovery() {
        cancelFocusRecovery()
        let token = focusRecoveryToken
        for delay in Self.focusRecoveryDelays {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self,
                          self.focusRecoveryToken == token,
                          let window = self.window,
                          window.isVisible,
                          !window.isKeyWindow else {
                        return
                    }
                    self.activateAndOrderFront()
                    window.makeKey()
                }
            }
            focusRecoveryWorkItems.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func cancelFocusRecovery() {
        focusRecoveryToken += 1
        for work in focusRecoveryWorkItems {
            work.cancel()
        }
        focusRecoveryWorkItems.removeAll()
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
