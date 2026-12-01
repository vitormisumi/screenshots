import AppKit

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

    private let settings: SettingsStore
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    init(settings: SettingsStore) {
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        menu.autoenablesItems = false
        rebuildMenu()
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

        let history = NSMenuItem(title: "History…", action: nil, keyEquivalent: "y")
        history.keyEquivalentModifierMask = [.command]
        history.isEnabled = false
        menu.addItem(history)

        let settingsItem = NSMenuItem(title: "Settings…", action: nil, keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.isEnabled = false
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
        let item = NSMenuItem(title: title, action: action, keyEquivalent: Self.character(for: settings.hotkeyConfigs[kind]))
        if let modifiers = settings.hotkeyConfigs[kind]?.modifiers {
            item.keyEquivalentModifierMask = Self.modifierMask(from: modifiers)
        }
        item.isEnabled = enabled
        return item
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

    // MARK: - Hotkey mapping

    /// Minimal key-code to menu-equivalent mapping for the three default
    /// shortcuts. Task 8 replaces this with the full hotkey codec.
    private static func character(for config: HotkeyConfig?) -> String {
        switch config?.keyCode {
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        default: return ""
        }
    }

    private static func modifierMask(from carbonModifiers: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & 256 != 0 { flags.insert(.command) }
        if carbonModifiers & 512 != 0 { flags.insert(.shift) }
        if carbonModifiers & 2048 != 0 { flags.insert(.option) }
        if carbonModifiers & 4096 != 0 { flags.insert(.control) }
        return flags
    }
}
