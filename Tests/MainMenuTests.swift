import AppKit
import XCTest

@testable import Screenshots

/// Covers the application main menu: its structure, its shortcuts, and the
/// actions it sends. Every test saves and restores the menus it touches so the
/// hosted test runner does not inherit a main menu from a previous test.
@MainActor
final class MainMenuTests: XCTestCase {
    private var previousMainMenu: NSMenu?
    private var previousServicesMenu: NSMenu?
    private var previousWindowsMenu: NSMenu?
    private var controllers: [MainMenuController] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        previousMainMenu = NSApp.mainMenu
        previousServicesMenu = NSApp.servicesMenu
        previousWindowsMenu = NSApp.windowsMenu
    }

    override func tearDown() {
        NSApp.mainMenu = previousMainMenu
        NSApp.servicesMenu = previousServicesMenu
        NSApp.windowsMenu = previousWindowsMenu
        controllers.removeAll()
        super.tearDown()
    }

    // MARK: - App menu

    func testAppMenuItemTitleIsEmptyAndSubmenuUsesTheAppName() throws {
        let controller = makeController(appName: "Screenshots")
        let menu = controller.makeMenu()
        let appMenuItem = try XCTUnwrap(menu.items.first)

        XCTAssertEqual(appMenuItem.title, "", "the app menu item itself has no title")
        XCTAssertEqual(appMenuItem.submenu?.title, "Screenshots")
    }

    func testSettingsItemUsesCommandCommaAndInvokesSettingsExactlyOnce() throws {
        var calls = 0
        let controller = makeController(onShowSettings: { calls += 1 })
        let item = try XCTUnwrap(
            findItem(keyEquivalent: ",", modifiers: [.command], in: controller.makeMenu())
        )

        XCTAssertEqual(item.title, "Settings…")
        XCTAssertTrue(item.target === controller, "the controller handles Settings")
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(calls, 1, "the settings callback fires once")
    }

    func testQuitIsInTheAppMenuWithCommandQAndTerminate() throws {
        let controller = makeController()
        let menu = controller.makeMenu()
        let appMenu = try XCTUnwrap(menu.items.first?.submenu)
        let quit = try XCTUnwrap(findItem(titled: "Quit Screenshots", in: appMenu))

        XCTAssertEqual(quit.keyEquivalent, "q")
        XCTAssertEqual(quit.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        XCTAssertTrue(quit.target === NSApp)
    }

    // MARK: - Window menu

    func testHistoryItemUsesCommandYAndInvokesHistoryExactlyOnce() throws {
        var calls = 0
        let controller = makeController(onShowHistory: { calls += 1 })
        let item = try XCTUnwrap(
            findItem(keyEquivalent: "y", modifiers: [.command], in: controller.makeMenu())
        )

        XCTAssertEqual(item.title, "History…")
        XCTAssertTrue(item.target === controller, "the controller handles History")
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(calls, 1, "the history callback fires once")
    }

    // MARK: - Edit menu

    func testEditItemsUseTheStandardResponderChainSelectors() throws {
        let controller = makeController()
        let menu = controller.makeMenu()
        let editMenu = try XCTUnwrap(namedSubmenu("Edit", in: menu))

        let expected: [(String, Selector)] = [
            ("Undo", NSSelectorFromString("undo:")),
            ("Redo", NSSelectorFromString("redo:")),
            ("Cut", NSSelectorFromString("cut:")),
            ("Copy", NSSelectorFromString("copy:")),
            ("Paste", NSSelectorFromString("paste:")),
            ("Delete", NSSelectorFromString("delete:")),
            ("Select All", NSSelectorFromString("selectAll:")),
        ]
        for (title, selector) in expected {
            let item = try XCTUnwrap(findItem(titled: title, in: editMenu), "\(title) is present")
            XCTAssertEqual(item.action, selector, "\(title) uses \(selector)")
            XCTAssertNil(item.target, "\(title) goes through the responder chain")
        }
    }

    // MARK: - Installation

    func testInstallSetsTheApplicationMainMenu() throws {
        let controller = makeController()
        controller.install()

        let mainMenu = try XCTUnwrap(NSApp.mainMenu)
        XCTAssertNotNil(findItem(keyEquivalent: ",", modifiers: [.command], in: mainMenu))
        XCTAssertNotNil(findItem(keyEquivalent: "y", modifiers: [.command], in: mainMenu))
    }

    func testBuiltMenuRegistersTheServicesAndWindowMenus() throws {
        let controller = makeController()
        let menu = controller.makeMenu()

        let servicesItem = try XCTUnwrap(findItem(titled: "Services", in: menu))
        let servicesMenu = try XCTUnwrap(servicesItem.submenu)
        XCTAssertTrue(NSApp.servicesMenu === servicesMenu)

        let windowMenu = try XCTUnwrap(namedSubmenu("Window", in: menu))
        XCTAssertTrue(NSApp.windowsMenu === windowMenu)
        XCTAssertNotNil(findItem(keyEquivalent: "y", modifiers: [.command], in: windowMenu))
    }

    // MARK: - Helpers

    private func makeController(
        appName: String = "Screenshots",
        onShowSettings: @escaping () -> Void = {},
        onShowHistory: @escaping () -> Void = {}
    ) -> MainMenuController {
        let controller = MainMenuController(
            appName: appName,
            onShowSettings: onShowSettings,
            onShowHistory: onShowHistory
        )
        controllers.append(controller)
        return controller
    }

    private func findItem(
        keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags = [.command],
        in menu: NSMenu
    ) -> NSMenuItem? {
        for item in menu.items {
            if item.keyEquivalent == keyEquivalent, item.keyEquivalentModifierMask == modifiers {
                return item
            }
            if let submenu = item.submenu,
               let found = findItem(keyEquivalent: keyEquivalent, modifiers: modifiers, in: submenu) {
                return found
            }
        }
        return nil
    }

    private func findItem(titled title: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.title == title {
                return item
            }
            if let submenu = item.submenu, let found = findItem(titled: title, in: submenu) {
                return found
            }
        }
        return nil
    }

    private func namedSubmenu(_ title: String, in menu: NSMenu) -> NSMenu? {
        menu.items.first { $0.submenu?.title == title }?.submenu
    }
}
