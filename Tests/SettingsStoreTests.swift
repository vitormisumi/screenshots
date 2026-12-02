import XCTest

@testable import Screenshots

@MainActor
final class SettingsStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.settings.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        XCTAssertNotNil(defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Defaults (spec §6)

    func testDefaultsMatchSpec() {
        let store = SettingsStore(defaults: defaults)

        XCTAssertEqual(store.afterCaptureAction, .edit)
        XCTAssertEqual(store.saveDirectory.path, Self.expectedDesktopPath)
        XCTAssertEqual(store.filenameTemplate, "Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}")
        XCTAssertEqual(store.windowBackground, .transparent)
        XCTAssertEqual(store.solidBackgroundColorHex, "#FFFFFF")
        XCTAssertFalse(store.launchAtLogin)
        XCTAssertFalse(store.hasShownHotkeyConflictNotice)

        XCTAssertEqual(store.hotkeyConfigs.count, 3)
        XCTAssertEqual(store.hotkeyConfigs[.screen], HotkeyConfig(keyCode: 18, modifiers: 768))
        XCTAssertEqual(store.hotkeyConfigs[.area], HotkeyConfig(keyCode: 19, modifiers: 768))
        XCTAssertEqual(store.hotkeyConfigs[.window], HotkeyConfig(keyCode: 20, modifiers: 768))
    }

    func testReadingDefaultsDoesNotWriteToUserDefaults() {
        _ = SettingsStore(defaults: defaults)

        for key in SettingsStore.Key.allCases {
            XCTAssertNil(defaults.object(forKey: key.rawValue), "Unexpected persisted value for \(key.rawValue)")
        }
    }

    func testPersistsUnderSpecKeys() {
        let store = SettingsStore(defaults: defaults)

        store.afterCaptureAction = .save
        store.launchAtLogin = true

        XCTAssertEqual(defaults.string(forKey: "afterCaptureAction"), "save")
        XCTAssertEqual(defaults.bool(forKey: "launchAtLogin"), true)
    }

    // MARK: - Round trip

    func testChangesPersistAcrossInstances() {
        let store = SettingsStore(defaults: defaults)
        store.afterCaptureAction = .copy
        store.saveDirectory = URL(fileURLWithPath: "/tmp/screenshots-tests", isDirectory: true)
        store.filenameTemplate = "Shot {kind}"
        store.windowBackground = .solid
        store.solidBackgroundColorHex = "#123456"
        store.launchAtLogin = true
        store.hasShownHotkeyConflictNotice = true
        store.hotkeyConfigs[.area] = HotkeyConfig(keyCode: 12, modifiers: 256)

        let reloaded = SettingsStore(defaults: defaults)

        XCTAssertEqual(reloaded.afterCaptureAction, .copy)
        XCTAssertEqual(reloaded.saveDirectory.path, "/tmp/screenshots-tests")
        XCTAssertEqual(reloaded.filenameTemplate, "Shot {kind}")
        XCTAssertEqual(reloaded.windowBackground, .solid)
        XCTAssertEqual(reloaded.solidBackgroundColorHex, "#123456")
        XCTAssertTrue(reloaded.launchAtLogin)
        XCTAssertTrue(reloaded.hasShownHotkeyConflictNotice)
        XCTAssertEqual(reloaded.hotkeyConfigs[.area], HotkeyConfig(keyCode: 12, modifiers: 256))
    }

    func testHotkeyConfigsRoundTripThroughIndividualDefaults() {
        let store = SettingsStore(defaults: defaults)
        // Shift alone is not a valid shortcut but is still storable, so build
        // it through the valid initializer and mutate the modifier bits.
        let screen = HotkeyConfig(keyCode: 0, modifiers: 256)!
        var area = HotkeyConfig(keyCode: 1, modifiers: 256)!
        area.modifiers = 512
        let window = HotkeyConfig(keyCode: 2, modifiers: 4096)!
        store.hotkeyScreen = screen
        store.hotkeyArea = area
        store.hotkeyWindow = window

        let reloaded = SettingsStore(defaults: defaults)

        XCTAssertEqual(reloaded.hotkeyScreen, screen)
        XCTAssertEqual(reloaded.hotkeyArea, area)
        XCTAssertEqual(reloaded.hotkeyWindow, window)
        XCTAssertNotNil(defaults.data(forKey: "hotkeyScreen"))
    }

    func testSolidBackgroundColorBridgesToHex() {
        let store = SettingsStore(defaults: defaults)

        store.solidBackgroundColor = NSColor(srgbRed: 0.5, green: 0.25, blue: 1.0, alpha: 1.0)

        XCTAssertEqual(store.solidBackgroundColorHex, "#8040FF")
        XCTAssertEqual(SettingsStore(defaults: defaults).solidBackgroundColorHex, "#8040FF")
    }

    // MARK: - Reset

    func testResetRestoresDefaults() {
        let store = SettingsStore(defaults: defaults)
        store.afterCaptureAction = .save
        store.saveDirectory = URL(fileURLWithPath: "/tmp/elsewhere", isDirectory: true)
        store.filenameTemplate = "nope"
        store.windowBackground = .trim
        store.solidBackgroundColorHex = "#000000"
        store.launchAtLogin = true
        store.hasShownHotkeyConflictNotice = true
        var invalidWindow = HotkeyConfig(keyCode: 99, modifiers: 256)!
        invalidWindow.modifiers = 0
        store.hotkeyConfigs[.window] = invalidWindow

        store.reset()

        XCTAssertEqual(store.afterCaptureAction, .edit)
        XCTAssertEqual(store.saveDirectory.path, Self.expectedDesktopPath)
        XCTAssertEqual(store.filenameTemplate, "Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}")
        XCTAssertEqual(store.windowBackground, .transparent)
        XCTAssertEqual(store.solidBackgroundColorHex, "#FFFFFF")
        XCTAssertFalse(store.launchAtLogin)
        XCTAssertFalse(store.hasShownHotkeyConflictNotice)
        XCTAssertEqual(store.hotkeyConfigs[.window], HotkeyConfig(keyCode: 20, modifiers: 768))

        let reloaded = SettingsStore(defaults: defaults)

        XCTAssertEqual(reloaded.afterCaptureAction, .edit)
        XCTAssertEqual(reloaded.saveDirectory.path, Self.expectedDesktopPath)
        XCTAssertEqual(reloaded.filenameTemplate, "Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}")
        XCTAssertEqual(reloaded.windowBackground, .transparent)
        XCTAssertEqual(reloaded.solidBackgroundColorHex, "#FFFFFF")
        XCTAssertFalse(reloaded.launchAtLogin)
        XCTAssertFalse(reloaded.hasShownHotkeyConflictNotice)
        XCTAssertEqual(reloaded.hotkeyConfigs[.screen], HotkeyConfig(keyCode: 18, modifiers: 768))
        XCTAssertEqual(reloaded.hotkeyConfigs[.area], HotkeyConfig(keyCode: 19, modifiers: 768))
        XCTAssertEqual(reloaded.hotkeyConfigs[.window], HotkeyConfig(keyCode: 20, modifiers: 768))

        for key in SettingsStore.Key.allCases {
            XCTAssertNil(defaults.object(forKey: key.rawValue), "reset left \(key.rawValue) stored")
        }
    }

    // MARK: - Corrupted storage

    func testCorruptedStoredValuesFallBackToDefaults() {
        defaults.set("garbage", forKey: "windowBackground")
        defaults.set(Data("x".utf8), forKey: "hotkeyScreen")

        let store = SettingsStore(defaults: defaults)

        XCTAssertEqual(store.windowBackground, .transparent)
        XCTAssertEqual(store.hotkeyScreen, .screenDefault)
    }

    // MARK: - Codable

    func testHotkeyConfigCodableRoundTrip() throws {
        let config = HotkeyConfig(keyCode: 18, modifiers: 768)!

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(HotkeyConfig.self, from: data)

        XCTAssertEqual(decoded, config)
    }

    func testHotkeyDefaultsPerCaptureKind() {
        XCTAssertEqual(HotkeyConfig.defaultValue(for: .screen), HotkeyConfig(keyCode: 18, modifiers: 768))
        XCTAssertEqual(HotkeyConfig.defaultValue(for: .area), HotkeyConfig(keyCode: 19, modifiers: 768))
        XCTAssertEqual(HotkeyConfig.defaultValue(for: .window), HotkeyConfig(keyCode: 20, modifiers: 768))
    }

    func testCaptureKindRawValues() {
        XCTAssertEqual(CaptureKind.screen.rawValue, "screen")
        XCTAssertEqual(CaptureKind.area.rawValue, "area")
        XCTAssertEqual(CaptureKind.window.rawValue, "window")
    }

    private static var expectedDesktopPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
            .path
    }
}
