import AppKit
import SwiftUI
import XCTest

@testable import Screenshots

@MainActor
final class SettingsWindowTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var controllers: [SettingsWindowController] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.settings-window.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        XCTAssertNotNil(defaults)
    }

    override func tearDown() {
        for controller in controllers {
            controller.close()
        }
        controllers.removeAll()
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Window configuration

    func testWindowIsTitledSettingsAt560By680() {
        let controller = makeController()

        XCTAssertEqual(controller.window?.title, "Settings")
        XCTAssertEqual(
            controller.window?.contentView?.frame.size,
            NSSize(width: 560, height: 680)
        )
        XCTAssertEqual(controller.window?.contentMinSize, NSSize(width: 520, height: 560))
        XCTAssertEqual(controller.window?.isReleasedWhenClosed, false)
        let expectedStyle: NSWindow.StyleMask = [.titled, .closable]
        XCTAssertEqual(controller.window?.styleMask.intersection(expectedStyle) ?? [], expectedStyle)
    }

    func testControllerHostsTheSettingsViewWithoutShowingOrActivating() {
        let controller = makeController()

        XCTAssertTrue(controller.window?.contentView is NSHostingView<SettingsView>)
        XCTAssertFalse(controller.window?.isVisible ?? true, "constructing does not show the window")
    }

    // MARK: - Filename preview

    func testFilenamePreviewMatchesTheTemplateRenderer() {
        let date = Date(timeIntervalSince1970: 1_765_210_925)
        let template = "Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss} {kind}"

        XCTAssertEqual(
            SettingsView.filenamePreview(template: template, date: date),
            FilenameTemplate.preview(template: template, kind: .screen, date: date)
        )
    }

    func testFilenamePreviewSanitizesPathSeparatorsAndAppendsPNG() {
        let date = Date(timeIntervalSince1970: 1_765_210_925)

        XCTAssertEqual(
            SettingsView.filenamePreview(template: "a/b {kind}", date: date),
            "a-b Screen.png"
        )
    }

    // MARK: - Shortcut warnings

    func testShortcutWarningIsNilWithoutAnyFailure() {
        XCTAssertNil(
            SettingsView.shortcutWarning(validation: nil, registrationError: nil, handlerFailed: false)
        )
        XCTAssertNil(
            SettingsView.shortcutWarning(validation: .valid, registrationError: nil, handlerFailed: false)
        )
    }

    func testShortcutWarningExplainsEachValidationCase() {
        let cases: [(HotkeyConfig.HotkeyValidation, String)] = [
            (.missingModifier, "Include ⌘, ⌥ or ⌃"),
            (.unsupportedKey, "Unsupported key"),
            (.invalidModifiers, "Unsupported modifiers"),
            (.duplicate, "Already used by another capture"),
            (.reserved, "Reserved by the app"),
        ]

        for (validation, expected) in cases {
            XCTAssertEqual(
                SettingsView.shortcutWarning(
                    validation: validation,
                    registrationError: nil,
                    handlerFailed: false
                ),
                expected,
                "\(validation) has its own message"
            )
        }
    }

    func testShortcutWarningExplainsCarbonRegistrationAndHandlerFailures() {
        let carbon: OSStatus = -9868

        XCTAssertEqual(
            SettingsView.shortcutWarning(
                validation: nil,
                registrationError: carbon,
                handlerFailed: false
            ),
            "This shortcut is already in use by macOS or another app."
        )
        XCTAssertEqual(
            SettingsView.shortcutWarning(
                validation: nil,
                registrationError: nil,
                handlerFailed: true
            ),
            "This shortcut is already in use by macOS or another app."
        )
    }

    func testValidationMessageWinsOverACarbonFailure() {
        XCTAssertEqual(
            SettingsView.shortcutWarning(
                validation: .duplicate,
                registrationError: -9868,
                handlerFailed: true
            ),
            "Already used by another capture"
        )
    }

    // MARK: - About

    func testVersionTextReadsTheBundleDictionary() {
        let info: [String: Any] = [
            "CFBundleShortVersionString": "2.3.4",
            "CFBundleVersion": "56",
        ]

        XCTAssertEqual(SettingsView.versionText(info: info), "2.3.4 (56)")
    }

    func testVersionTextFallsBackWhenTheDictionaryIsMissingOrIncomplete() {
        XCTAssertEqual(SettingsView.versionText(info: nil), "0.1.0 (1)")
        XCTAssertEqual(SettingsView.versionText(info: [:]), "0.1.0 (1)")
        XCTAssertEqual(
            SettingsView.versionText(info: ["CFBundleShortVersionString": "9.9"]),
            "9.9 (1)"
        )
    }

    // MARK: - Helpers

    private func makeController() -> SettingsWindowController {
        let settings = SettingsStore(defaults: defaults)
        let loginItem = LoginItemController(
            settings: settings,
            service: FakeLoginItemService(status: .disabled)
        )
        let controller = SettingsWindowController(
            settings: settings,
            loginItem: loginItem,
            hotkeyManager: nil
        )
        controllers.append(controller)
        return controller
    }
}

@MainActor
private final class FakeLoginItemService: LoginItemService {
    var status: LoginItemStatus

    init(status: LoginItemStatus) {
        self.status = status
    }

    func register() throws {
        status = .enabled
    }

    func unregister() throws {
        status = .disabled
    }

    func openLoginItemsSettings() {}
}
