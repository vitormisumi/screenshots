import Carbon.HIToolbox
import XCTest

@testable import Screenshots

@MainActor
final class HotkeyManagerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.hotkeymanager.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Hotkey id mapping

    func testKindMapsTheThreeRegisteredIDs() {
        XCTAssertEqual(HotkeyManager.kind(forHotkeyID: 1), .screen)
        XCTAssertEqual(HotkeyManager.kind(forHotkeyID: 2), .area)
        XCTAssertEqual(HotkeyManager.kind(forHotkeyID: 3), .window)
    }

    func testKindRejectsUnknownIDs() {
        XCTAssertNil(HotkeyManager.kind(forHotkeyID: 0))
        XCTAssertNil(HotkeyManager.kind(forHotkeyID: 4))
    }

    func testIdForKindIsTheRegisteredLiteral() {
        XCTAssertEqual(HotkeyManager.id(for: .screen), 1)
        XCTAssertEqual(HotkeyManager.id(for: .area), 2)
        XCTAssertEqual(HotkeyManager.id(for: .window), 3)
    }

    func testIdAndKindRoundTripForEveryCaptureKind() {
        for kind in CaptureKind.allCases {
            XCTAssertEqual(
                HotkeyManager.kind(forHotkeyID: HotkeyManager.id(for: kind)),
                kind,
                "round trip failed for \(kind)"
            )
        }
    }

    // MARK: - Handler install result

    func testHandlerErrorIsNilForSuccess() {
        XCTAssertNil(HotkeyManager.handlerError(for: noErr))
    }

    func testHandlerErrorKeepsAFailureStatus() {
        XCTAssertEqual(HotkeyManager.handlerError(for: -50), -50)
    }

    // MARK: - Rebinding gate

    func testRebindGateIsClosedUntilRegistered() {
        let store = SettingsStore(defaults: defaults)
        let manager = HotkeyManager(settings: store) { _ in }

        XCTAssertFalse(manager.shouldRebindOnSettingsChange)
    }

    // MARK: - Test host

    func testRunningTestsIsDetectedInTheTestHost() {
        XCTAssertTrue(AppEnvironment.isRunningTests)
    }

    // MARK: - Conflict notice

    func testConflictNoticeShowsOnFirstLaunchWithTheDefaultWindowShortcut() {
        let store = SettingsStore(defaults: defaults)

        XCTAssertEqual(store.hotkeyWindow, .windowDefault)
        XCTAssertFalse(store.hasShownHotkeyConflictNotice)
        XCTAssertTrue(HotkeyConflictNotice.shouldPresent(settings: store))
    }

    func testConflictNoticeStaysHiddenAfterItWasShown() {
        let store = SettingsStore(defaults: defaults)
        store.hasShownHotkeyConflictNotice = true

        XCTAssertFalse(HotkeyConflictNotice.shouldPresent(settings: store))
    }

    func testConflictNoticeStaysHiddenWhenCaptureWindowIsRebound() throws {
        let store = SettingsStore(defaults: defaults)
        store.hotkeyWindow = try XCTUnwrap(
            HotkeyConfig(keyCode: 0, modifiers: HotkeyConfig.command)
        )

        XCTAssertFalse(store.hasShownHotkeyConflictNotice)
        XCTAssertFalse(HotkeyConflictNotice.shouldPresent(settings: store))
    }

    func testConflictNoticeStaysHiddenWhenReboundAndAlreadyShown() throws {
        let store = SettingsStore(defaults: defaults)
        store.hasShownHotkeyConflictNotice = true
        store.hotkeyWindow = try XCTUnwrap(
            HotkeyConfig(keyCode: 0, modifiers: HotkeyConfig.command)
        )

        XCTAssertFalse(HotkeyConflictNotice.shouldPresent(settings: store))
    }
}
