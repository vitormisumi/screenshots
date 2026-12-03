import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Hosts the history window: a grid of stored screenshots with copy, paste,
/// edit, delete, clear and save-as actions (spec §5).
@MainActor
final class HistoryWindowController: NSWindowController, NSWindowDelegate {
    /// Injectable seams for the pasteboard, the confirmation and the
    /// Accessibility explanation, so the action logic is testable without UI.
    struct Dependencies {
        var pasteboard: NSPasteboard
        var copyImage: (CGImage, NSPasteboard) -> Bool = PasteboardWriter.copy
        var pasteImage: (CGImage, NSPasteboard) -> PasteService.Outcome
        var confirmClear: () -> Bool
        var presentAccessibilityAlert: () -> Void
    }

    let store: HistoryStore
    let settings: SettingsStore
    var onHUD: (String) -> Void
    let onEdit: (HistoryEntry) -> Void
    let onCaptureScreen: () -> Void
    let onCaptureArea: () -> Void
    let onCaptureWindow: () -> Void
    let dependencies: Dependencies

    init(
        store: HistoryStore,
        settings: SettingsStore,
        onHUD: @escaping (String) -> Void,
        onEdit: @escaping (HistoryEntry) -> Void,
        onCaptureScreen: @escaping () -> Void,
        onCaptureArea: @escaping () -> Void,
        onCaptureWindow: @escaping () -> Void,
        dependencies: Dependencies
    ) {
        self.store = store
        self.settings = settings
        self.onHUD = onHUD
        self.onEdit = onEdit
        self.onCaptureScreen = onCaptureScreen
        self.onCaptureArea = onCaptureArea
        self.onCaptureWindow = onCaptureWindow
        self.dependencies = dependencies

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.title = "History"
        window.contentMinSize = NSSize(width: 640, height: 480)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: HistoryView(
            store: store,
            onCopy: { [weak self] entry in self?.copy(entry) },
            onPaste: { [weak self] entry in self?.paste(entry) },
            onEdit: { [weak self] entry in self?.edit(entry) },
            onDelete: { [weak self] entry in self?.delete(entry) },
            onClear: { [weak self] in self?.clear() },
            onSaveAs: { [weak self] entry in self?.saveAs(entry) },
            onCaptureScreen: onCaptureScreen,
            onCaptureArea: onCaptureArea,
            onCaptureWindow: onCaptureWindow
        ))
        window.centerOnMouseScreen()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Live dependencies: the injected pasteboard, the tracker-backed paste
    /// target, and the real confirmation and Accessibility alerts.
    ///
    /// The default service is built in this overload rather than in a default
    /// argument: Swift evaluates default arguments in a nonisolated context,
    /// and `PasteService()` is main-actor isolated.
    static func liveDependencies(
        tracker: PreviousAppTracker,
        pasteboard: NSPasteboard = .general
    ) -> Dependencies {
        liveDependencies(
            tracker: tracker,
            pasteService: PasteService(),
            pasteboard: pasteboard
        )
    }

    static func liveDependencies(
        tracker: PreviousAppTracker,
        pasteService: PasteService,
        pasteboard: NSPasteboard = .general
    ) -> Dependencies {
        Dependencies(
            pasteboard: pasteboard,
            copyImage: PasteboardWriter.copy,
            pasteImage: { image, pasteboard in
                let target = tracker.target.map { application in
                    PasteService.Target {
                        application.activate(
                            from: NSRunningApplication.current,
                            options: []
                        )
                    }
                }
                return pasteService.deliver(image: image, to: target, pasteboard: pasteboard)
            },
            confirmClear: { confirmClearAlert() },
            presentAccessibilityAlert: { Permissions.presentAccessibilityDeniedAlert() }
        )
    }

    /// A warning with Clear and Cancel; only the first button confirms.
    static func confirmClearAlert() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear History"
        alert.informativeText = "Delete all screenshots? This cannot be undone."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Presentation

    /// Activates the app and brings the window forward keyed. Activating an
    /// accessory app is asynchronous, so one main-queue turn later the window
    /// is keyed again if it is visible but the menu still holds focus.
    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeKey()
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window, window.isVisible, !window.isKeyWindow else {
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Actions

    /// Copies the stored image as PNG + TIFF.
    func copy(_ entry: HistoryEntry) {
        guard let image = store.image(for: entry.id) else {
            onHUD("Copy failed")
            return
        }
        if dependencies.copyImage(image, dependencies.pasteboard) {
            onHUD("Copied")
        } else {
            onHUD("Copy failed")
        }
    }

    /// Delegates the paste to the tracker-aware service, reporting its outcome.
    func paste(_ entry: HistoryEntry) {
        guard let image = store.image(for: entry.id) else {
            onHUD("Copy failed")
            return
        }
        switch dependencies.pasteImage(image, dependencies.pasteboard) {
        case .pasted:
            onHUD("Pasted")
        case .copied:
            onHUD("Copied")
        case .accessibilityRequired:
            // The image is already on the pasteboard; explain why the paste
            // did not land and offer the permission pane.
            onHUD("Copied")
            dependencies.presentAccessibilityAlert()
        case .copyFailed:
            onHUD("Copy failed")
        }
    }

    /// Closes the window and hands the entry to the editor. A missing or
    /// corrupt stored image keeps the window open and reports "Edit failed".
    func edit(_ entry: HistoryEntry) {
        guard store.image(for: entry.id) != nil else {
            onHUD("Edit failed")
            return
        }
        close()
        onEdit(entry)
    }

    /// Removes the entry and both files immediately, without confirmation.
    /// A file that cannot be removed is logged; the entry is still dropped.
    func delete(_ entry: HistoryEntry) {
        do {
            try store.delete(entryID: entry.id)
        } catch {
            NSLog("Screenshots: history delete failed: \(error)")
        }
    }

    /// Removes every entry and file once the injected confirmation agrees.
    func clear() {
        guard dependencies.confirmClear() else { return }
        do {
            try store.deleteAll()
        } catch {
            NSLog("Screenshots: history clear failed: \(error)")
        }
    }

    /// Writes the stored PNG wherever the save panel points, named from the
    /// filename template by default.
    func saveAs(_ entry: HistoryEntry) {
        guard let image = store.image(for: entry.id) else {
            onHUD("Save failed")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = FilenameTemplate.preview(
            template: settings.filenameTemplate,
            kind: entry.kind,
            date: entry.createdAt
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.writePNG(image, to: url)
            onHUD("Saved to \(url.lastPathComponent)")
        } catch {
            onHUD("Save failed")
        }
    }

    private enum WriteError: Error {
        case encodingFailed
    }

    /// Normalizes to sRGB and writes atomically, so an interrupted save never
    /// leaves a partial PNG.
    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let data = ImageIO.pngData(ImageIO.sRGB(image)) else {
            throw WriteError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
    }
}
