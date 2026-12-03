import AppKit
import XCTest

@testable import Screenshots

@MainActor
final class HotkeyConfigTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var controllers: [StatusItemController] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.hotkey.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        controllers.removeAll()
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Configuration helpers

    /// A valid config built through the failable initializer.
    private func config(
        _ keyCode: UInt32,
        _ modifiers: UInt32 = HotkeyConfig.command
    ) -> HotkeyConfig {
        guard let config = HotkeyConfig(keyCode: keyCode, modifiers: modifiers) else {
            preconditionFailure("test expected a valid config")
        }
        return config
    }

    // MARK: - Display glyphs

    func testDefaultShortcutsDisplayCommandShiftAndTheirDigit() {
        XCTAssertEqual(HotkeyConfig.screenDefault.displayString, "⇧⌘1")
        XCTAssertEqual(HotkeyConfig.areaDefault.displayString, "⇧⌘2")
        XCTAssertEqual(HotkeyConfig.windowDefault.displayString, "⇧⌘3")
    }

    func testDisplayStringOrdersGlyphsControlOptionShiftCommand() {
        let all = config(
            0,
            HotkeyConfig.command | HotkeyConfig.shift | HotkeyConfig.option | HotkeyConfig.control
        )

        XCTAssertEqual(all.displayString, "⌃⌥⇧⌘A")
    }

    func testDisplayStringShowsLettersAndDigits() {
        XCTAssertEqual(config(0).displayString, "⌘A")
        XCTAssertEqual(config(18).displayString, "⌘1")
        XCTAssertEqual(config(29).displayString, "⌘0")
    }

    func testDisplayStringShowsFunctionKeys() {
        XCTAssertEqual(config(122).displayString, "⌘F1")
        XCTAssertEqual(config(90).displayString, "⌘F20")
    }

    func testDisplayStringShowsArrowGlyphs() {
        XCTAssertEqual(config(123).displayString, "⌘←")
        XCTAssertEqual(config(124).displayString, "⌘→")
        XCTAssertEqual(config(125).displayString, "⌘↓")
        XCTAssertEqual(config(126).displayString, "⌘↑")
    }

    func testDisplayStringShowsNamedKeys() {
        XCTAssertEqual(config(49).displayString, "⌘Space")
        XCTAssertEqual(config(36).displayString, "⌘↩")
        XCTAssertEqual(config(51).displayString, "⌘⌫")
        XCTAssertEqual(config(53).displayString, "⌘⎋")
    }

    func testDisplayStringShowsOptionOnlyAndControlOnly() {
        XCTAssertEqual(config(0, HotkeyConfig.option).displayString, "⌥A")
        XCTAssertEqual(config(0, HotkeyConfig.control).displayString, "⌃A")
    }

    func testDisplayStringShowsTheSectionSignForKeyCodeTen() {
        XCTAssertEqual(config(10).displayString, "⌘§")
    }

    func testDisplayStringUsesQuestionMarkForAnUnknownKey() {
        XCTAssertEqual(config(82).displayString, "⌘?")
    }

    // MARK: - Carbon modifiers

    func testModifierConstantsMatchTheCarbonValues() {
        XCTAssertEqual(
            [HotkeyConfig.command, HotkeyConfig.shift, HotkeyConfig.option, HotkeyConfig.control],
            [256, 512, 2048, 4096]
        )
        XCTAssertEqual(HotkeyConfig.commandShift, HotkeyConfig.command | HotkeyConfig.shift)
    }

    func testCarbonModifiersKeepsOnlyTheFourCarbonBits() {
        var striped = config(18, HotkeyConfig.command)
        striped.modifiers = 0xFFFF

        XCTAssertEqual(striped.carbonModifiers, 0x1B00)
        XCTAssertFalse(striped.isValid, "extra bits are not a supported modifier set")
    }

    // MARK: - Validity

    func testIsValidAcceptsAnActivatingModifier() {
        XCTAssertTrue(config(18, HotkeyConfig.command).isValid)
        XCTAssertTrue(config(18, HotkeyConfig.option).isValid)
        XCTAssertTrue(config(18, HotkeyConfig.control | HotkeyConfig.shift).isValid)
    }

    func testIsValidRejectsMissingOrShiftOnlyModifiers() {
        var none = config(18)
        none.modifiers = 0
        var shiftOnly = config(18)
        shiftOnly.modifiers = HotkeyConfig.shift

        XCTAssertFalse(none.isValid)
        XCTAssertFalse(shiftOnly.isValid)
    }

    func testIsValidRejectsAnUnknownKeyCode() {
        XCTAssertFalse(config(82).isValid)
    }

    func testIsValidRejectsUnsupportedModifierBits() {
        var extraBit = config(18)
        extraBit.modifiers |= 0x2000

        XCTAssertFalse(extraBit.isValid)
    }

    // MARK: - Failable initializer

    func testFailableInitRejectsMissingModifierCombinations() {
        XCTAssertNil(HotkeyConfig(keyCode: 18, modifiers: 0))
        XCTAssertNil(HotkeyConfig(keyCode: 18, modifiers: HotkeyConfig.shift))
        XCTAssertNil(HotkeyConfig(keyCode: 18, modifiers: HotkeyConfig.command | 0x2000))
    }

    func testFailableInitAcceptsAnUnknownKeyAndLeavesRejectionToValidation() {
        let unknown = HotkeyConfig(keyCode: 82, modifiers: HotkeyConfig.command)

        XCTAssertNotNil(unknown, "the initializer only gates modifiers")
        XCTAssertFalse(unknown!.isValid, "isValid applies the key allowlist")
    }

    // MARK: - Collisions

    func testCollidesOnSameKeyAndModifiers() {
        XCTAssertTrue(config(18, 768).collides(with: config(18, 768)))
    }

    func testDoesNotCollideOnADifferentKeyOrModifiers() {
        XCTAssertFalse(config(18, 768).collides(with: config(19, 768)))
        XCTAssertFalse(config(18, 768).collides(with: config(18, 256)))
    }

    func testCollisionIgnoresExtraNonModifierBits() {
        var withExtraBits = config(18, 768)
        withExtraBits.modifiers |= 0x2000

        XCTAssertTrue(config(18, 768).collides(with: withExtraBits))
    }

    // MARK: - Validation

    func testValidateAcceptsAFreeShortcut() {
        let candidate = config(0)
        let configs: [CaptureKind: HotkeyConfig] = [.screen: config(18, 768)]

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .area, configs: configs),
            .valid
        )
    }

    func testValidateReportsAMissingModifier() {
        var candidate = config(0)
        candidate.modifiers = HotkeyConfig.shift

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: [:]),
            .missingModifier
        )
    }

    func testValidateReportsAnUnsupportedKeyBeforeAnythingElse() {
        var candidate = config(82, HotkeyConfig.command)
        candidate.modifiers = 0

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: [:]),
            .unsupportedKey
        )
    }

    func testValidateReportsInvalidModifierBits() {
        var candidate = config(0)
        candidate.modifiers |= 0x2000

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: [:]),
            .invalidModifiers
        )
    }

    func testValidateReportsADuplicateAgainstAnotherKind() {
        let candidate = config(0)
        let configs: [CaptureKind: HotkeyConfig] = [.window: candidate]

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: configs),
            .duplicate
        )
    }

    func testValidateAcceptsADuplicateOfItsOwnKind() {
        let candidate = config(0)
        let configs: [CaptureKind: HotkeyConfig] = [.screen: candidate]

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: configs),
            .valid,
            "the current binding of the kind is not a conflict"
        )
    }

    // MARK: - Reserved shortcuts

    func testReservedShortcutsAreTheThreeCommandOnlyMenuShortcuts() {
        XCTAssertEqual(HotkeyConfig.reservedShortcuts.map(\.keyCode), [12, 16, 43])
        XCTAssertEqual(HotkeyConfig.reservedShortcuts.map(\.displayString), ["⌘Q", "⌘Y", "⌘,"])
        XCTAssertTrue(
            HotkeyConfig.reservedShortcuts.allSatisfy { $0.modifiers == HotkeyConfig.command },
            "the app's own menu shortcuts are command-only"
        )
    }

    func testValidateRejectsTheMenuBarShortcutsForEveryKind() {
        let reserved = [config(12), config(16), config(43)]

        for kind in CaptureKind.allCases {
            for shortcut in reserved {
                XCTAssertEqual(
                    HotkeyConfig.validate(shortcut, for: kind, configs: [:]),
                    .reserved,
                    "\(shortcut.displayString) is reserved for the app's menu"
                )
            }
        }
    }

    func testReservedCheckDoesNotAffectNormalBindings() {
        let shifted = config(12, HotkeyConfig.command | HotkeyConfig.shift)
        let option = config(12, HotkeyConfig.option)

        XCTAssertEqual(HotkeyConfig.validate(config(0), for: .screen, configs: [:]), .valid)
        XCTAssertEqual(HotkeyConfig.validate(shifted, for: .screen, configs: [:]), .valid)
        XCTAssertEqual(HotkeyConfig.validate(option, for: .screen, configs: [:]), .valid)
    }

    func testReservedCheckRunsAfterDuplicateDetection() {
        let candidate = config(12)
        let configs: [CaptureKind: HotkeyConfig] = [.window: candidate]

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: configs),
            .duplicate,
            "a collision with another capture kind is reported first"
        )
    }

    func testReservedCheckRunsAfterInvalidModifierBits() {
        var candidate = config(12)
        candidate.modifiers |= 0x2000

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: [:]),
            .invalidModifiers
        )
    }

    func testReservedCheckRunsAfterMissingModifier() {
        var candidate = config(12)
        candidate.modifiers = HotkeyConfig.shift

        XCTAssertEqual(
            HotkeyConfig.validate(candidate, for: .screen, configs: [:]),
            .missingModifier
        )
    }

    // MARK: - Codable

    func testHotkeyConfigRoundTripsThroughJSON() throws {
        let original = config(0, 6912)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(HotkeyConfig.self, from: data)

        XCTAssertEqual(decoded, original)
    }

    // MARK: - Menu key equivalents

    func testMenuKeyEquivalentUsesTheMenuItemCharacters() {
        XCTAssertEqual(config(18).menuKeyEquivalent, "1")
        XCTAssertEqual(config(0).menuKeyEquivalent, "a")
        XCTAssertEqual(config(36).menuKeyEquivalent, "\r")
        XCTAssertEqual(config(48).menuKeyEquivalent, "\t")
        XCTAssertEqual(config(49).menuKeyEquivalent, " ")
        XCTAssertEqual(config(53).menuKeyEquivalent, "\u{1b}")
        XCTAssertEqual(config(10).menuKeyEquivalent, "§")
    }

    func testMenuKeyEquivalentIsEmptyForKeysAMenuCannotExpress() {
        XCTAssertEqual(config(122).menuKeyEquivalent, "")
        XCTAssertEqual(config(123).menuKeyEquivalent, "")
    }

    func testMenuKeyEquivalentIsEmptyForAnUnknownKeyCode() {
        XCTAssertEqual(config(82).menuKeyEquivalent, "")
    }

    func testMenuKeyEquivalentIsEmptyForAnInvalidConfig() {
        var invalid = config(18)
        invalid.modifiers = HotkeyConfig.shift

        XCTAssertEqual(invalid.menuKeyEquivalent, "")
    }

    // MARK: - Status menu glyphs

    func testCaptureScreenItemUsesTheConfiguredShortcut() throws {
        let store = SettingsStore(defaults: defaults)
        store.hotkeyScreen = config(
            0,
            HotkeyConfig.command | HotkeyConfig.shift | HotkeyConfig.option | HotkeyConfig.control
        )
        let controller = makeController(settings: store)

        controller.refresh()

        let item = try XCTUnwrap(menuItem(titled: "Capture Screen", in: controller.menu))
        XCTAssertEqual(item.keyEquivalent, "a")
        XCTAssertEqual(
            item.keyEquivalentModifierMask,
            [.command, .shift, .option, .control]
        )
    }

    func testCaptureItemTranslatesOptionAndControlMasks() throws {
        let store = SettingsStore(defaults: defaults)
        let controller = makeController(settings: store)

        store.hotkeyScreen = config(0, HotkeyConfig.option)
        controller.refresh()
        var item = try XCTUnwrap(menuItem(titled: "Capture Screen", in: controller.menu))
        XCTAssertEqual(item.keyEquivalentModifierMask, [.option])

        store.hotkeyScreen = config(0, HotkeyConfig.control)
        controller.refresh()
        item = try XCTUnwrap(menuItem(titled: "Capture Screen", in: controller.menu))
        XCTAssertEqual(item.keyEquivalentModifierMask, [.control])
    }

    func testCaptureItemHasNoKeyEquivalentForAnInvalidConfig() throws {
        let store = SettingsStore(defaults: defaults)
        var invalid = config(18)
        invalid.modifiers = 0
        store.hotkeyScreen = invalid
        let controller = makeController(settings: store)

        controller.refresh()

        let item = try XCTUnwrap(menuItem(titled: "Capture Screen", in: controller.menu))
        XCTAssertEqual(item.keyEquivalent, "")
    }

    func testMenuRefreshesWhenAHotkeyChanges() throws {
        let store = SettingsStore(defaults: defaults)
        let controller = makeController(settings: store)
        controller.refresh()

        store.hotkeyArea = config(29)

        drainMainRunLoop {
            self.menuItem(titled: "Capture Area", in: controller.menu)?.keyEquivalent == "0"
        }

        let item = try XCTUnwrap(menuItem(titled: "Capture Area", in: controller.menu))
        XCTAssertEqual(item.keyEquivalent, "0")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command])

        store.hotkeyWindow = config(18)

        drainMainRunLoop {
            self.menuItem(titled: "Capture Window", in: controller.menu)?.keyEquivalent == "1"
        }

        let windowItem = try XCTUnwrap(menuItem(titled: "Capture Window", in: controller.menu))
        XCTAssertEqual(windowItem.keyEquivalent, "1")
        XCTAssertEqual(windowItem.keyEquivalentModifierMask, [.command])
    }

    // MARK: - Helpers

    private func makeController(settings: SettingsStore) -> StatusItemController {
        let controller = StatusItemController(settings: settings)
        controllers.append(controller)
        return controller
    }

    private func menuItem(titled title: String, in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title == title }
    }

    /// Lets queued main-queue work (the observation re-arm) run until the
    /// condition holds or two seconds pass.
    private func drainMainRunLoop(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !condition() && Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }
}
