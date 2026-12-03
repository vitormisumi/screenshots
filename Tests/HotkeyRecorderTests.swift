import AppKit
import XCTest

@testable import Screenshots

/// The recorder's pure decision table and the `NSEvent` → Carbon/glyph
/// conversions. The view's focus and monitor plumbing is manual.
@MainActor
final class HotkeyRecorderTests: XCTestCase {
    private typealias Validation = HotkeyConfig.HotkeyValidation

    // MARK: - Helpers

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

    private func decide(
        _ keyCode: UInt16,
        _ flags: NSEvent.ModifierFlags,
        defaultConfig: HotkeyConfig = HotkeyConfig.screenDefault,
        validation: Validation = .valid
    ) -> HotkeyRecorderDecision {
        HotkeyRecorderView.decision(
            keyCode: keyCode,
            modifierFlags: flags,
            defaultConfig: defaultConfig
        ) { _ in validation }
    }

    // MARK: - Carbon modifier conversion

    func testCarbonModifiersMapsEachCarbonModifier() {
        XCTAssertEqual(HotkeyConfig.carbonModifiers(from: [.command]), 256)
        XCTAssertEqual(HotkeyConfig.carbonModifiers(from: [.shift]), 512)
        XCTAssertEqual(HotkeyConfig.carbonModifiers(from: [.option]), 2048)
        XCTAssertEqual(HotkeyConfig.carbonModifiers(from: [.control]), 4096)
    }

    func testCarbonModifiersCombinesFlags() {
        XCTAssertEqual(
            HotkeyConfig.carbonModifiers(from: [.command, .shift]),
            768
        )
        XCTAssertEqual(
            HotkeyConfig.carbonModifiers(from: [.command, .shift, .option, .control]),
            6912
        )
    }

    func testCarbonModifiersIgnoresCapsLockNumericPadFunctionAndHelp() {
        XCTAssertEqual(
            HotkeyConfig.carbonModifiers(from: [.capsLock, .numericPad, .function, .help]),
            0
        )
        XCTAssertEqual(
            HotkeyConfig.carbonModifiers(
                from: [.command, .capsLock, .numericPad, .function, .help]
            ),
            256,
            "only the four Carbon modifiers survive"
        )
    }

    // MARK: - Modifier glyphs

    func testModifierGlyphsMapsEachCarbonModifier() {
        XCTAssertEqual(HotkeyConfig.modifierGlyphs(from: [.control]), "⌃")
        XCTAssertEqual(HotkeyConfig.modifierGlyphs(from: [.option]), "⌥")
        XCTAssertEqual(HotkeyConfig.modifierGlyphs(from: [.shift]), "⇧")
        XCTAssertEqual(HotkeyConfig.modifierGlyphs(from: [.command]), "⌘")
    }

    func testModifierGlyphsUseControlOptionShiftCommandOrder() {
        XCTAssertEqual(
            HotkeyConfig.modifierGlyphs(from: [.command, .shift]),
            "⇧⌘"
        )
        XCTAssertEqual(
            HotkeyConfig.modifierGlyphs(from: [.control, .option, .shift, .command]),
            "⌃⌥⇧⌘"
        )
    }

    func testModifierGlyphsAreEmptyWithoutCarbonModifiers() {
        XCTAssertEqual(HotkeyConfig.modifierGlyphs(from: []), "")
        XCTAssertEqual(
            HotkeyConfig.modifierGlyphs(from: [.capsLock, .numericPad, .function, .help]),
            ""
        )
    }

    // MARK: - End of recording

    func testEscapeCancelsAndDoesNotValidate() {
        let decision = HotkeyRecorderView.decision(
            keyCode: 53,
            modifierFlags: [.command],
            defaultConfig: HotkeyConfig.screenDefault
        ) { _ in
            XCTFail("Esc must not reach validation")
            return .valid
        }

        XCTAssertEqual(decision, .cancel)
    }

    func testPlainDeleteRestoresAValidDefault() {
        var validated: HotkeyConfig?
        let decision = HotkeyRecorderView.decision(
            keyCode: 51,
            modifierFlags: [],
            defaultConfig: config(18, 768)
        ) { candidate in
            validated = candidate
            return .valid
        }

        XCTAssertEqual(decision, .restoreDefault)
        XCTAssertEqual(
            validated,
            config(18, 768),
            "Delete validates the default it is about to restore"
        )
    }

    func testForwardDeleteRestoresTheDefault() {
        XCTAssertEqual(decide(117, []), .restoreDefault)
    }

    func testShiftDeleteRestoresTheDefault() {
        XCTAssertEqual(
            decide(51, [.shift]),
            .restoreDefault,
            "only ⌘/⌥/⌃ turn Delete into a candidate"
        )
    }

    func testDeleteRestoresTheDefaultWhenItIsFree() {
        XCTAssertEqual(
            decide(51, [], defaultConfig: config(18, 768)),
            .restoreDefault
        )
    }

    func testDeleteRejectsWhenAnotherKindUsesTheDefault() {
        XCTAssertEqual(
            decide(51, [], defaultConfig: config(18, 768), validation: .duplicate),
            .reject(.duplicate)
        )
    }

    func testDeleteRejectsWhenTheDefaultIsReserved() {
        XCTAssertEqual(
            decide(51, [], defaultConfig: config(12), validation: .reserved),
            .reject(.reserved)
        )
    }

    func testCommandDeleteIsANormalCandidate() {
        var validated: HotkeyConfig?
        let decision = HotkeyRecorderView.decision(
            keyCode: 51,
            modifierFlags: [.command],
            defaultConfig: HotkeyConfig.screenDefault
        ) { candidate in
            validated = candidate
            return .valid
        }

        XCTAssertEqual(decision, .accept(config(51, HotkeyConfig.command)))
        XCTAssertEqual(validated, config(51, HotkeyConfig.command))
    }

    // MARK: - Candidates

    func testCommandShiftOneAcceptsKeyCodeEighteenWithModifiers768() {
        var validated: HotkeyConfig?
        let decision = HotkeyRecorderView.decision(
            keyCode: 18,
            modifierFlags: [.command, .shift],
            defaultConfig: HotkeyConfig.screenDefault
        ) { candidate in
            validated = candidate
            return .valid
        }

        XCTAssertEqual(decision, .accept(config(18, 768)))
        XCTAssertEqual(validated, config(18, 768))
    }

    func testIgnoredFlagsDoNotReachTheCandidate() {
        XCTAssertEqual(
            decide(18, [.command, .capsLock, .function, .numericPad, .help]),
            .accept(config(18, HotkeyConfig.command))
        )
    }

    func testNoModifierRejectsMissingModifier() {
        let decision = HotkeyRecorderView.decision(
            keyCode: 0,
            modifierFlags: [],
            defaultConfig: HotkeyConfig.screenDefault
        ) { _ in
            XCTFail("a missing modifier is rejected before validation")
            return .valid
        }

        XCTAssertEqual(decision, .reject(.missingModifier))
    }

    func testShiftOnlyRejectsMissingModifier() {
        XCTAssertEqual(decide(0, [.shift]), .reject(.missingModifier))
    }

    func testModifierOnlyKeyCodesAreIgnored() {
        for keyCode in UInt16(54)...UInt16(63) {
            XCTAssertEqual(
                decide(keyCode, [.command]),
                .ignore,
                "key code \(keyCode) is a modifier key; flagsChanged handles the preview"
            )
        }
    }

    func testValidatorRejectionIsReturnedForEveryValidationCase() {
        let rejections: [Validation] = [
            .duplicate, .reserved, .unsupportedKey, .invalidModifiers,
        ]

        for rejection in rejections {
            XCTAssertEqual(
                decide(18, [.command, .shift], validation: rejection),
                .reject(rejection)
            )
        }
    }

    func testValidatorCanRejectAValidLookingCandidateWithMissingModifier() {
        XCTAssertEqual(
            decide(18, [.command], validation: .missingModifier),
            .reject(.missingModifier)
        )
    }

    // MARK: - Messages

    func testMessageMapsEveryValidationCase() {
        XCTAssertEqual(
            HotkeyRecorderView.message(for: .missingModifier),
            "Include ⌘, ⌥ or ⌃"
        )
        XCTAssertEqual(
            HotkeyRecorderView.message(for: .duplicate),
            "Already used by another capture"
        )
        XCTAssertEqual(HotkeyRecorderView.message(for: .reserved), "Reserved by the app")
        XCTAssertEqual(HotkeyRecorderView.message(for: .unsupportedKey), "Unsupported key")
        XCTAssertEqual(
            HotkeyRecorderView.message(for: .invalidModifiers),
            "Unsupported modifiers"
        )
        XCTAssertNil(HotkeyRecorderView.message(for: .valid))
    }
}
