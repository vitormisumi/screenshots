import AppKit
import Observation

/// What a capture produces. Used for hotkeys and filename `{kind}` tokens.
enum CaptureKind: String, CaseIterable, Codable, Sendable {
    case screen
    case area
    case window
}

/// A global shortcut in Carbon terms: a virtual key code and Carbon modifier
/// flags (⌘ 256, ⇧ 512, ⌥ 2048, ⌃ 4096).
struct HotkeyConfig: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// ⌘ + ⇧
    static let commandShift: UInt32 = command | shift

    static let screenDefault = makeDefault(18)
    static let areaDefault = makeDefault(19)
    static let windowDefault = makeDefault(20)

    /// Creates a config when the modifier bits are a subset of the four Carbon
    /// modifiers and at least one of ⌘/⌥/⌃ is present. The key-code allowlist
    /// is applied by `isValid`, so an unknown key code is accepted here and
    /// rejected by validation.
    ///
    /// Lives in the type body on purpose: an initializer in an extension would
    /// collide with the synthesized memberwise initializer.
    init?(keyCode: UInt32, modifiers: UInt32) {
        guard modifiers & ~Self.allowedModifiers == 0,
              modifiers & Self.activatingModifiers != 0 else {
            return nil
        }
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    static func defaultValue(for kind: CaptureKind) -> HotkeyConfig {
        switch kind {
        case .screen: return screenDefault
        case .area: return areaDefault
        case .window: return windowDefault
        }
    }

    private static func makeDefault(_ keyCode: UInt32) -> HotkeyConfig {
        guard let config = HotkeyConfig(keyCode: keyCode, modifiers: commandShift) else {
            preconditionFailure("default hotkeys must be valid")
        }
        return config
    }
}

// MARK: - Hotkey codec (spec §1 menu, §6 Shortcuts)

extension HotkeyConfig {
    /// Carbon virtual modifier masks.
    static let command: UInt32 = 256
    static let shift: UInt32 = 512
    static let option: UInt32 = 2048
    static let control: UInt32 = 4096

    /// Every modifier bit the app understands.
    static let allowedModifiers: UInt32 = command | shift | option | control
    /// At least one of these is required; shift alone cannot make a shortcut.
    static let activatingModifiers: UInt32 = command | option | control

    private struct KeyDefinition {
        let label: String
        let menuEquivalent: String?
    }

    /// Keys the app can bind: ANSI keys plus the ISO section key `§`. Keypad
    /// keys are deliberately absent: their glyphs would be ambiguous with the
    /// main digits and a menu key equivalent cannot express them.
    private static let keys: [UInt32: KeyDefinition] = {
        var table: [UInt32: KeyDefinition] = [:]

        let letterCodes: [UInt32] = [
            0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46,
            45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
        ]
        for (offset, keyCode) in letterCodes.enumerated() {
            let letter = String(UnicodeScalar(UInt8(65 + offset)))
            table[keyCode] = KeyDefinition(label: letter, menuEquivalent: letter.lowercased())
        }

        let digitCodes: [(UInt32, String)] = [
            (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"),
            (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
        ]
        for (keyCode, digit) in digitCodes {
            table[keyCode] = KeyDefinition(label: digit, menuEquivalent: digit)
        }

        let punctuation: [(UInt32, String)] = [
            (27, "-"), (24, "="), (33, "["), (30, "]"), (42, "\\"),
            (41, ";"), (39, "'"), (43, ","), (47, "."), (44, "/"), (50, "`"),
            (10, "§"),
        ]
        for (keyCode, character) in punctuation {
            table[keyCode] = KeyDefinition(label: character, menuEquivalent: character)
        }

        let namedKeys: [(UInt32, String, String?)] = [
            (49, "Space", " "),
            (36, "↩", "\r"),
            (48, "⇥", "\t"),
            (51, "⌫", nil),
            (117, "⌦", nil),
            (53, "⎋", "\u{1b}"),
            (123, "←", nil),
            (124, "→", nil),
            (125, "↓", nil),
            (126, "↑", nil),
            (115, "↖", nil),
            (119, "↘", nil),
            (116, "⇞", nil),
            (121, "⇟", nil),
        ]
        for (keyCode, label, menuEquivalent) in namedKeys {
            table[keyCode] = KeyDefinition(label: label, menuEquivalent: menuEquivalent)
        }

        let functionKeys: [UInt32] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
            103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        ]
        for (offset, keyCode) in functionKeys.enumerated() {
            table[keyCode] = KeyDefinition(label: "F\(offset + 1)", menuEquivalent: nil)
        }

        return table
    }()

    /// Shortcuts owned by the app's own menu: ⌘Q, ⌘Y and ⌘,. A capture binding
    /// that matches one of them would shadow (or be shadowed by) the menu, so
    /// validation rejects it with `.reserved`.
    static let reservedShortcuts: [HotkeyConfig] = [
        reserved(12), // ⌘Q
        reserved(16), // ⌘Y
        reserved(43), // ⌘,
    ]

    private static func reserved(_ keyCode: UInt32) -> HotkeyConfig {
        guard let config = HotkeyConfig(keyCode: keyCode, modifiers: command) else {
            preconditionFailure("reserved shortcuts must be valid")
        }
        return config
    }

    /// Only the four Carbon modifier bits.
    var carbonModifiers: UInt32 {
        modifiers & Self.allowedModifiers
    }

    /// The Carbon modifier bits for an AppKit event's flags. Caps lock, the
    /// numeric pad, function and help are not bindable and are dropped.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= command }
        if flags.contains(.shift) { modifiers |= shift }
        if flags.contains(.option) { modifiers |= option }
        if flags.contains(.control) { modifiers |= control }
        return modifiers
    }

    /// The macOS glyphs for an event's modifiers, in `⌃⌥⇧⌘` order.
    static func modifierGlyphs(from flags: NSEvent.ModifierFlags) -> String {
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result
    }

    /// A bindable key with a supported modifier set and at least one of ⌘/⌥/⌃.
    var isValid: Bool {
        Self.keys[keyCode] != nil
            && modifiers & ~Self.allowedModifiers == 0
            && modifiers & Self.activatingModifiers != 0
    }

    /// macOS glyph order (`⌃⌥⇧⌘`) followed by the key label; unknown keys show
    /// `?` after the modifiers.
    var displayString: String {
        var result = ""
        if modifiers & Self.control != 0 { result += "⌃" }
        if modifiers & Self.option != 0 { result += "⌥" }
        if modifiers & Self.shift != 0 { result += "⇧" }
        if modifiers & Self.command != 0 { result += "⌘" }
        result += Self.keys[keyCode]?.label ?? "?"
        return result
    }

    /// The `NSMenuItem.keyEquivalent` for this shortcut, or `""` when the key
    /// cannot be expressed as a menu key equivalent or the config is invalid.
    var menuKeyEquivalent: String {
        guard isValid, let key = Self.keys[keyCode] else { return "" }
        return key.menuEquivalent ?? ""
    }

    func collides(with other: HotkeyConfig) -> Bool {
        keyCode == other.keyCode && carbonModifiers == other.carbonModifiers
    }

    enum HotkeyValidation: Equatable {
        case valid
        case missingModifier
        case unsupportedKey
        case invalidModifiers
        case duplicate
        case reserved
    }

    /// Validates a candidate shortcut for `kind`. The checks run in a fixed
    /// order: unsupported key, invalid modifier bits, missing ⌘/⌥/⌃, duplicate
    /// against another kind, then a match with the app's own menu shortcuts
    /// (`.reserved`). A binding that matches the kind's own current shortcut is
    /// not a duplicate.
    static func validate(
        _ candidate: HotkeyConfig,
        for kind: CaptureKind,
        configs: [CaptureKind: HotkeyConfig]
    ) -> HotkeyValidation {
        guard keys[candidate.keyCode] != nil else { return .unsupportedKey }
        guard candidate.modifiers & ~allowedModifiers == 0 else { return .invalidModifiers }
        guard candidate.modifiers & activatingModifiers != 0 else { return .missingModifier }
        for (otherKind, other) in configs where otherKind != kind {
            if candidate.collides(with: other) { return .duplicate }
        }
        for reserved in reservedShortcuts where candidate.collides(with: reserved) {
            return .reserved
        }
        return .valid
    }
}

/// What happens after a capture completes (spec §6).
enum AfterCaptureAction: String, CaseIterable, Codable, Sendable {
    case edit
    case copy
    case save
}

/// How a window capture is composed onto a background (spec §3).
enum WindowBackground: String, CaseIterable, Codable, Sendable {
    case transparent
    case solid
    case trim
}

/// Observable, `UserDefaults`-backed settings. Defaults follow spec §6 exactly;
/// the keys are the spec's key names.
@MainActor
@Observable
final class SettingsStore {
    enum Key: String, CaseIterable {
        case afterCaptureAction
        case saveDirectory
        case filenameTemplate
        case windowBackground
        case solidBackgroundColor
        case hotkeyScreen
        case hotkeyArea
        case hotkeyWindow
        case launchAtLogin
        case hasShownHotkeyConflictNotice
    }

    static let defaultAfterCaptureAction: AfterCaptureAction = .edit
    static let defaultFilenameTemplate = "Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}"
    static let defaultWindowBackground: WindowBackground = .transparent
    static let defaultSolidBackgroundColorHex = "#FFFFFF"

    static var defaultSaveDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
    }

    @ObservationIgnored private let defaults: UserDefaults

    var afterCaptureAction: AfterCaptureAction {
        didSet { defaults.set(afterCaptureAction.rawValue, forKey: Key.afterCaptureAction.rawValue) }
    }

    var saveDirectoryPath: String {
        didSet { defaults.set(saveDirectoryPath, forKey: Key.saveDirectory.rawValue) }
    }

    var filenameTemplate: String {
        didSet { defaults.set(filenameTemplate, forKey: Key.filenameTemplate.rawValue) }
    }

    var windowBackground: WindowBackground {
        didSet { defaults.set(windowBackground.rawValue, forKey: Key.windowBackground.rawValue) }
    }

    var solidBackgroundColorHex: String {
        didSet { defaults.set(solidBackgroundColorHex, forKey: Key.solidBackgroundColor.rawValue) }
    }

    var hotkeyScreen: HotkeyConfig {
        didSet { persist(hotkeyScreen, forKey: .hotkeyScreen) }
    }

    var hotkeyArea: HotkeyConfig {
        didSet { persist(hotkeyArea, forKey: .hotkeyArea) }
    }

    var hotkeyWindow: HotkeyConfig {
        didSet { persist(hotkeyWindow, forKey: .hotkeyWindow) }
    }

    var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin.rawValue) }
    }

    var hasShownHotkeyConflictNotice: Bool {
        didSet {
            defaults.set(hasShownHotkeyConflictNotice, forKey: Key.hasShownHotkeyConflictNotice.rawValue)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        afterCaptureAction = Self.storedEnum(
            AfterCaptureAction.self,
            defaults: defaults,
            key: .afterCaptureAction,
            fallback: Self.defaultAfterCaptureAction
        )
        saveDirectoryPath = defaults.string(forKey: Key.saveDirectory.rawValue)
            ?? Self.defaultSaveDirectory.path
        filenameTemplate = defaults.string(forKey: Key.filenameTemplate.rawValue)
            ?? Self.defaultFilenameTemplate
        windowBackground = Self.storedEnum(
            WindowBackground.self,
            defaults: defaults,
            key: .windowBackground,
            fallback: Self.defaultWindowBackground
        )
        solidBackgroundColorHex = defaults.string(forKey: Key.solidBackgroundColor.rawValue)
            ?? Self.defaultSolidBackgroundColorHex
        hotkeyScreen = Self.storedHotkey(defaults: defaults, key: .hotkeyScreen, fallback: .screenDefault)
        hotkeyArea = Self.storedHotkey(defaults: defaults, key: .hotkeyArea, fallback: .areaDefault)
        hotkeyWindow = Self.storedHotkey(defaults: defaults, key: .hotkeyWindow, fallback: .windowDefault)
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin.rawValue) == nil
            ? false
            : defaults.bool(forKey: Key.launchAtLogin.rawValue)
        hasShownHotkeyConflictNotice = defaults.object(forKey: Key.hasShownHotkeyConflictNotice.rawValue) == nil
            ? false
            : defaults.bool(forKey: Key.hasShownHotkeyConflictNotice.rawValue)
    }

    // MARK: - Derived values

    /// Hotkeys keyed by capture kind, for the hotkey manager and the status menu.
    var hotkeyConfigs: [CaptureKind: HotkeyConfig] {
        get {
            [.screen: hotkeyScreen, .area: hotkeyArea, .window: hotkeyWindow]
        }
        set {
            hotkeyScreen = newValue[.screen] ?? .screenDefault
            hotkeyArea = newValue[.area] ?? .areaDefault
            hotkeyWindow = newValue[.window] ?? .windowDefault
        }
    }

    var saveDirectory: URL {
        get { URL(fileURLWithPath: saveDirectoryPath, isDirectory: true) }
        set { saveDirectoryPath = newValue.path }
    }

    var solidBackgroundColor: NSColor {
        get { NSColor(settingsHex: solidBackgroundColorHex) ?? .white }
        set { solidBackgroundColorHex = newValue.settingsHexString }
    }

    // MARK: - Reset

    /// Restores every setting to its spec default and removes the stored values.
    func reset() {
        afterCaptureAction = Self.defaultAfterCaptureAction
        saveDirectoryPath = Self.defaultSaveDirectory.path
        filenameTemplate = Self.defaultFilenameTemplate
        windowBackground = Self.defaultWindowBackground
        solidBackgroundColorHex = Self.defaultSolidBackgroundColorHex
        hotkeyScreen = .screenDefault
        hotkeyArea = .areaDefault
        hotkeyWindow = .windowDefault
        launchAtLogin = false
        hasShownHotkeyConflictNotice = false

        // Assigning above runs each `didSet`, so remove the keys afterwards to
        // leave the defaults domain empty: the live store shows the defaults and
        // future default changes still reach a user who reset.
        for key in Key.allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
    }

    // MARK: - Storage helpers

    private func persist(_ config: HotkeyConfig, forKey key: Key) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: key.rawValue)
    }

    private static func storedEnum<Value: RawRepresentable>(
        _ type: Value.Type,
        defaults: UserDefaults,
        key: Key,
        fallback: Value
    ) -> Value where Value.RawValue == String {
        guard let raw = defaults.string(forKey: key.rawValue),
              let value = Value(rawValue: raw) else {
            return fallback
        }
        return value
    }

    private static func storedHotkey(
        defaults: UserDefaults,
        key: Key,
        fallback: HotkeyConfig
    ) -> HotkeyConfig {
        guard let data = defaults.data(forKey: key.rawValue),
              let config = try? JSONDecoder().decode(HotkeyConfig.self, from: data) else {
            return fallback
        }
        return config
    }
}

// MARK: - Hex colour bridge

private extension NSColor {
    convenience init?(settingsHex hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else {
            return nil
        }
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    var settingsHexString: String {
        guard let color = usingColorSpace(.sRGB) else {
            return "#FFFFFF"
        }
        let red = Int((color.redComponent * 255).rounded())
        let green = Int((color.greenComponent * 255).rounded())
        let blue = Int((color.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}
