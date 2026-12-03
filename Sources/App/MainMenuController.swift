import AppKit

/// Builds and installs the application main menu shown while one of the app's
/// windows is frontmost.
///
/// A menu-bar-only app still needs a main menu for the menu bar to offer the
/// standard commands: without it the bar shows only the app name. The status
/// menu remains the entry point from other apps; this menu only covers the
/// windowed part of the app.
///
/// `NSMenuItem` does not retain its target, so the owner must keep this
/// controller alive for as long as the menu is installed.
@MainActor
final class MainMenuController: NSObject {
    /// The display name from the bundle, so reinstalling or renaming the app
    /// needs no code change.
    nonisolated static var defaultAppName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Screenshots"
    }

    private let appName: String
    private let onShowSettings: () -> Void
    private let onShowHistory: () -> Void

    init(
        appName: String = MainMenuController.defaultAppName,
        onShowSettings: @escaping () -> Void,
        onShowHistory: @escaping () -> Void
    ) {
        self.appName = appName
        self.onShowSettings = onShowSettings
        self.onShowHistory = onShowHistory
        super.init()
    }

    /// Builds the menu and registers the Services and Window menus with
    /// AppKit.
    func makeMenu() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem())
        mainMenu.addItem(fileMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(windowMenuItem())
        return mainMenu
    }

    /// Installs the built menu as the application main menu.
    func install() {
        NSApp.mainMenu = makeMenu()
    }

    // MARK: - App menu

    private func appMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem()
        menuItem.title = ""
        let menu = NSMenu(title: appName)

        menu.addItem(item(
            title: "About \(appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            target: NSApp
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            title: "Settings…",
            action: #selector(showSettingsFromMenu),
            keyEquivalent: ",",
            target: self
        ))
        menu.addItem(.separator())

        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(servicesItem)

        menu.addItem(.separator())
        menu.addItem(item(
            title: "Hide \(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h",
            target: NSApp
        ))
        menu.addItem(item(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h",
            modifiers: [.command, .option],
            target: NSApp
        ))
        menu.addItem(item(
            title: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            target: NSApp
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            title: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q",
            target: NSApp
        ))

        menuItem.submenu = menu
        return menuItem
    }

    // MARK: - File menu

    private func fileMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "File")
        menu.addItem(item(
            title: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        menuItem.submenu = menu
        return menuItem
    }

    // MARK: - Edit menu

    private func editMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Edit")
        let items: [(title: String, action: Selector, keyEquivalent: String)] = [
            ("Undo", NSSelectorFromString("undo:"), "z"),
            ("Redo", NSSelectorFromString("redo:"), "Z"),
            ("Cut", NSSelectorFromString("cut:"), "x"),
            ("Copy", NSSelectorFromString("copy:"), "c"),
            ("Paste", NSSelectorFromString("paste:"), "v"),
            ("Delete", NSSelectorFromString("delete:"), ""),
            ("Select All", NSSelectorFromString("selectAll:"), "a"),
        ]
        for (index, entry) in items.enumerated() {
            if index == 2 {
                menu.addItem(.separator())
            }
            menu.addItem(item(
                title: entry.title,
                action: entry.action,
                keyEquivalent: entry.keyEquivalent
            ))
        }
        menuItem.submenu = menu
        return menuItem
    }

    // MARK: - Window menu

    private func windowMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Window")

        menu.addItem(item(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        menu.addItem(item(
            title: "Zoom",
            action: #selector(NSWindow.performZoom(_:))
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            title: "History…",
            action: #selector(showHistoryFromMenu),
            keyEquivalent: "y",
            target: self
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            title: "Bring All to Front",
            action: #selector(NSApplication.arrangeInFront(_:)),
            target: NSApp
        ))

        menuItem.submenu = menu
        NSApp.windowsMenu = menu
        return menuItem
    }

    // MARK: - Item construction

    /// Builds one menu item. A `nil` target sends the action through the
    /// responder chain, which is what text fields need for editing.
    private func item(
        title: String,
        action: Selector?,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = target
        return item
    }

    // MARK: - Actions

    @objc private func showSettingsFromMenu() {
        onShowSettings()
    }

    @objc private func showHistoryFromMenu() {
        onShowHistory()
    }
}
