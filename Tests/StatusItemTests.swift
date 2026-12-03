import AppKit
import XCTest

@testable import Screenshots

@MainActor
final class StatusItemTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var controllers: [StatusItemController] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.status-item.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        // Releasing the controllers removes their status items from the system
        // status bar.
        controllers.removeAll()
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - History item

    func testHistoryItemIsEnabledAndKeyedToCommandYWithAnAction() throws {
        let controller = makeController()
        let item = try XCTUnwrap(menuItem(titled: "History…", in: controller.menu))

        XCTAssertTrue(item.isEnabled, "History… is enabled")
        XCTAssertEqual(item.keyEquivalent, "y")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command], "⌘Y opens history")
        XCTAssertNotNil(item.action, "History… has an action")
        XCTAssertTrue(item.target === controller, "the controller handles its own action")
    }

    func testPerformingTheHistoryItemInvokesOnShowHistoryExactlyOnce() throws {
        let controller = makeController()
        let shown = expectation(description: "onShowHistory")
        shown.assertForOverFulfill = true
        var calls = 0
        controller.onShowHistory = {
            calls += 1
            shown.fulfill()
        }
        let item = try XCTUnwrap(menuItem(titled: "History…", in: controller.menu))
        let action = try XCTUnwrap(item.action)

        _ = (item.target as? NSObject)?.perform(action)

        wait(for: [shown], timeout: 2)
        XCTAssertEqual(calls, 1, "the main-queue hop fires the callback once")
    }

    // MARK: - Settings item

    func testSettingsItemIsEnabledAndKeyedToCommandCommaWithAnAction() throws {
        let controller = makeController()
        let item = try XCTUnwrap(menuItem(titled: "Settings…", in: controller.menu))

        XCTAssertTrue(item.isEnabled, "Settings… opens the settings window")
        XCTAssertEqual(item.keyEquivalent, ",")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command], "⌘, opens settings")
        XCTAssertNotNil(item.action, "Settings… has an action")
        XCTAssertTrue(item.target === controller, "the controller handles its own action")
    }

    func testPerformingTheSettingsItemInvokesOnShowSettingsExactlyOnce() throws {
        let controller = makeController()
        let shown = expectation(description: "onShowSettings")
        shown.assertForOverFulfill = true
        var calls = 0
        controller.onShowSettings = {
            calls += 1
            shown.fulfill()
        }
        let item = try XCTUnwrap(menuItem(titled: "Settings…", in: controller.menu))
        let action = try XCTUnwrap(item.action)

        _ = (item.target as? NSObject)?.perform(action)

        wait(for: [shown], timeout: 2)
        XCTAssertEqual(calls, 1, "the main-queue hop fires the callback once")
    }

    // MARK: - Capture items

    func testMenuStillContainsTheThreeCaptureItems() throws {
        let controller = makeController()

        for title in ["Capture Screen", "Capture Area", "Capture Window"] {
            let item = try XCTUnwrap(menuItem(titled: title, in: controller.menu), "\(title) is present")
            XCTAssertTrue(item.isEnabled, "\(title) is enabled")
            XCTAssertNotNil(item.action, "\(title) has an action")
            XCTAssertTrue(item.target === controller, "\(title) targets the controller")
        }
    }

    // MARK: - Helpers

    private func makeController() -> StatusItemController {
        let controller = StatusItemController(settings: SettingsStore(defaults: defaults))
        controllers.append(controller)
        return controller
    }

    private func menuItem(titled title: String, in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title == title }
    }
}
