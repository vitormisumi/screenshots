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
    static let commandShift: UInt32 = 768

    static let screenDefault = HotkeyConfig(keyCode: 18, modifiers: commandShift)
    static let areaDefault = HotkeyConfig(keyCode: 19, modifiers: commandShift)
    static let windowDefault = HotkeyConfig(keyCode: 20, modifiers: commandShift)

    static func defaultValue(for kind: CaptureKind) -> HotkeyConfig {
        switch kind {
        case .screen: return screenDefault
        case .area: return areaDefault
        case .window: return windowDefault
        }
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
