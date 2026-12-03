import AppKit
import SwiftUI

/// Hosts the settings window: one scrollable form with every preference from
/// spec §6, plus the folder picker the form cannot run itself.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let frameAutosaveName = "ScreenshotsSettingsWindow"
    static let contentSize = NSSize(width: 560, height: 680)
    static let minimumContentSize = NSSize(width: 520, height: 560)

    let settings: SettingsStore
    let loginItem: LoginItemController

    /// Positioned (restored or centred) on the first `show()`, never before:
    /// constructing the window in tests must not depend on saved frames.
    private var hasPositionedWindow = false

    init(
        settings: SettingsStore,
        loginItem: LoginItemController,
        hotkeyManager: HotkeyManager?
    ) {
        self.settings = settings
        self.loginItem = loginItem

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.title = "Settings"
        window.contentMinSize = Self.minimumContentSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: SettingsView(
            settings: settings,
            loginItem: loginItem,
            hotkeyManager: hotkeyManager,
            chooseDirectory: { [weak self] in self?.chooseDirectory() }
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Presentation

    /// Activates the accessory app, brings the window forward keyed and
    /// re-reads the login-item state so the toggle reflects System Settings
    /// changes made since the window last opened.
    func show() {
        positionWindowIfNeeded()
        loginItem.refresh()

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

    /// Restores the autosaved frame, or centres on the mouse screen the first
    /// time there is none or the restored frame is off every screen. Later
    /// shows keep the user's position.
    private func positionWindowIfNeeded() {
        guard !hasPositionedWindow, let window else { return }
        hasPositionedWindow = true
        let restored = window.setFrameUsingName(Self.frameAutosaveName)
        if !restored
            || !Self.frameIntersectsAnyScreen(
                window.frame,
                screenFrames: NSScreen.screens.map(\.visibleFrame)
            ) {
            window.centerOnMouseScreen()
        }
        window.setFrameAutosaveName(Self.frameAutosaveName)
    }

    /// Whether `frame` overlaps at least one visible screen area. A frame left
    /// on a disconnected display intersects none and must not reopen off-screen.
    static func frameIntersectsAnyScreen(_ frame: NSRect, screenFrames: [NSRect]) -> Bool {
        screenFrames.contains { $0.intersects(frame) }
    }

    // MARK: - Folder picker

    /// Runs a directory-only open panel as a sheet and stores the choice.
    func chooseDirectory() {
        guard let window else { return }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = settings.saveDirectory
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            // NSOpenPanel completions already run on the main thread.
            self?.settings.saveDirectory = url
        }
    }
}
