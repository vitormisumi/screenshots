import AppKit
import Observation

/// Owns the menu bar status item and its menu. Items for features that are not
/// implemented yet stay disabled rather than pretending to work.
@MainActor
final class StatusItemController: NSObject {
    /// Called when Capture Screen is chosen, once the menu has closed.
    var onCaptureScreen: (() -> Void)?
    /// Called when Capture Area is chosen, once the menu has closed.
    var onCaptureArea: (() -> Void)?
    /// Called when Capture Window is chosen, once the menu has closed.
    var onCaptureWindow: (() -> Void)?
    /// Called when History… is chosen, once the menu has closed.
    var onShowHistory: (() -> Void)?
    /// Called when Settings… is chosen, once the menu has closed.
    var onShowSettings: (() -> Void)?

    private let settings: SettingsStore
    private let statusItem: NSStatusItem
    /// Exposed read-only so tests can inspect the menu; only this controller
    /// rebuilds it.
    private(set) var menu = NSMenu()

    init(settings: SettingsStore) {
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        menu.autoenablesItems = false
        rebuildMenu()
        observeHotkeys()
    }

    deinit {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    /// Re-applies the status item image and menu contents from the current
    /// settings.
    func refresh() {
        configureStatusItem()
        rebuildMenu()
    }

    // MARK: - Status item

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Screenshots")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "Screenshots"
    }

    // MARK: - Menu

    private func rebuildMenu() {
        menu.removeAllItems()

        let captureScreen = captureItem(
            title: "Capture Screen",
            action: #selector(captureScreenFromMenu),
            kind: .screen,
            enabled: true
        )
        captureScreen.target = self
        menu.addItem(captureScreen)

        let captureArea = captureItem(
            title: "Capture Area",
            action: #selector(captureAreaFromMenu),
            kind: .area,
            enabled: true
        )
        captureArea.target = self
        menu.addItem(captureArea)

        let captureWindow = captureItem(
            title: "Capture Window",
            action: #selector(captureWindowFromMenu),
            kind: .window,
            enabled: true
        )
        captureWindow.target = self
        menu.addItem(captureWindow)

        menu.addItem(.separator())

        let history = NSMenuItem(
            title: "History…",
            action: #selector(showHistoryFromMenu),
            keyEquivalent: "y"
        )
        history.keyEquivalentModifierMask = [.command]
        history.target = self
        history.isEnabled = true
        menu.addItem(history)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(showSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Screenshots",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.target = NSApp
        quit.isEnabled = true
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func captureItem(
        title: String,
        action: Selector?,
        kind: CaptureKind,
        enabled: Bool
    ) -> NSMenuItem {
        let config = settings.hotkeyConfigs[kind]
        let item = NSMenuItem(
            title: title,
            action: action,
            keyEquivalent: config?.menuKeyEquivalent ?? ""
        )
        if let config, config.isValid {
            item.keyEquivalentModifierMask = Self.modifierMask(from: config.carbonModifiers)
        }
        item.isEnabled = enabled
        return item
    }

    /// Rebuilds the menu when a shortcut changes. Observation fires before the
    /// change is applied, so the refresh is hopped to the main queue and the
    /// tracking is re-armed afterwards. The closure captures `self` weakly, so
    /// the registration does not keep the controller alive.
    private func observeHotkeys() {
        withObservationTracking {
            _ = settings.hotkeyScreen
            _ = settings.hotkeyArea
            _ = settings.hotkeyWindow
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refresh()
                self.observeHotkeys()
            }
        }
    }

    // MARK: - Actions

    /// Gives the menu 150 ms to close before anything is captured, so the
    /// status menu itself never appears in the screenshot or overlay.
    @objc private func captureScreenFromMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.onCaptureScreen?()
        }
    }

    @objc private func captureAreaFromMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.onCaptureArea?()
        }
    }

    @objc private func captureWindowFromMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.onCaptureWindow?()
        }
    }

    /// Shows the history window after the menu has closed, so the window gets
    /// key focus instead of the still-tracking menu.
    @objc private func showHistoryFromMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.async { [weak self] in
            self?.onShowHistory?()
        }
    }

    /// Shows the settings window after the menu has closed, so the window gets
    /// key focus instead of the still-tracking menu.
    @objc private func showSettingsFromMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.async { [weak self] in
            self?.onShowSettings?()
        }
    }

    // MARK: - Hotkey mapping

    private static func modifierMask(from carbonModifiers: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & HotkeyConfig.command != 0 { flags.insert(.command) }
        if carbonModifiers & HotkeyConfig.shift != 0 { flags.insert(.shift) }
        if carbonModifiers & HotkeyConfig.option != 0 { flags.insert(.option) }
        if carbonModifiers & HotkeyConfig.control != 0 { flags.insert(.control) }
        return flags
    }
}
