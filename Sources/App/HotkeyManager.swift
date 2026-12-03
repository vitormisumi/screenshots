import AppKit
import Carbon.HIToolbox
import Observation

/// The Carbon signature shared by the app's hot keys: `'SSAP'`.
private let hotkeySignature: OSType = 0x53534150

/// The C callback Carbon invokes for the one keyboard event handler the manager
/// installs. `userData` is the unretained manager pointer; the manager is
/// resolved here, while it is guaranteed alive, and captured by the main-queue
/// hop so it cannot be deallocated before the trigger runs.
private func hotkeyEventCallback(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotkeyID
    )
    guard status == noErr,
          hotkeyID.signature == hotkeySignature,
          let kind = HotkeyManager.kind(forHotkeyID: hotkeyID.id) else {
        return OSStatus(eventNotHandledErr)
    }

    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            manager.handleHotkey(kind)
        }
    }
    return noErr
}

/// Registers the three capture shortcuts with Carbon, re-registers them when a
/// setting changes and reports each registration failure. Menu actions and
/// hotkeys both enter `CaptureCoordinator`, whose `isCapturing` guard dedupes
/// overlapping requests.
@MainActor
@Observable
final class HotkeyManager {
    typealias HotkeyValidation = HotkeyConfig.HotkeyValidation

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let onTrigger: (CaptureKind) -> Void

    @ObservationIgnored private var handlerRef: EventHandlerRef?
    @ObservationIgnored private var hotkeyRefs: [CaptureKind: EventHotKeyRef] = [:]
    @ObservationIgnored private var isObservingSettings = false
    /// Whether `register()` currently owns the bindings. `unregister()` closes
    /// this gate so the observation that stays armed cannot silently rebind.
    @ObservationIgnored private var isRegistered = false

    /// Carbon failures keyed by kind; a successful registration clears the
    /// kind's entry.
    private(set) var registrationErrors: [CaptureKind: OSStatus] = [:]
    /// Configs skipped before reaching Carbon, with the validation reason.
    private(set) var validationErrors: [CaptureKind: HotkeyValidation] = [:]
    /// A failed `InstallEventHandler`, if any.
    private(set) var handlerError: OSStatus?

    init(settings: SettingsStore, onTrigger: @escaping (CaptureKind) -> Void) {
        self.settings = settings
        self.onTrigger = onTrigger
    }

    deinit {
        for ref in hotkeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    // MARK: - Registration

    /// Installs the shared event handler, binds every valid shortcut and starts
    /// following settings changes. Calling it again does not duplicate either
    /// the handler or its observation.
    func register() {
        isRegistered = true
        installHandlerIfNeeded()
        registerHotkeys()
        installObservationIfNeeded()
    }

    /// Unbinds and rebinds every shortcut after settings change, keeping the
    /// existing event handler. Does nothing once `unregister()` closed the gate.
    func reregister() {
        guard isRegistered else { return }
        installHandlerIfNeeded()
        registerHotkeys()
    }

    /// Releases every hot key and the event handler. The settings observation
    /// stays installed but its rebind gate is closed.
    func unregister() {
        isRegistered = false
        removeHandler()
        unregisterHotkeys()
    }

    /// Whether a settings change would still rebind. `unregister()` closes the
    /// gate even though the observation remains armed.
    var shouldRebindOnSettingsChange: Bool {
        isRegistered
    }

    // MARK: - Carbon

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            hotkeyEventCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
        handlerError = Self.handlerError(for: status)
        if status == noErr {
            handlerRef = handler
        }
    }

    /// The handler error to record for an `InstallEventHandler` result: `nil`
    /// on success, the status otherwise.
    static func handlerError(for status: OSStatus) -> OSStatus? {
        status == noErr ? nil : status
    }

    private func removeHandler() {
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
        handlerRef = nil
        handlerError = nil
    }

    /// Replaces every registration. Validation runs first so invalid,
    /// duplicate or reserved bindings never reach Carbon.
    private func registerHotkeys() {
        // Without the event handler no hot key could ever fire. The error stays
        // recorded so `reregister()` retries the install on the next attempt.
        guard handlerError == nil else { return }
        unregisterHotkeys()

        let configs = settings.hotkeyConfigs
        for kind in CaptureKind.allCases {
            guard let config = configs[kind] else { continue }
            let validation = HotkeyConfig.validate(config, for: kind, configs: configs)
            guard validation == .valid else {
                validationErrors[kind] = validation
                continue
            }

            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                config.keyCode,
                config.carbonModifiers,
                EventHotKeyID(signature: hotkeySignature, id: Self.id(for: kind)),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            guard status == noErr, let ref else {
                registrationErrors[kind] = status == noErr ? OSStatus(paramErr) : status
                continue
            }
            hotkeyRefs[kind] = ref
        }
    }

    private func unregisterHotkeys() {
        for ref in hotkeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotkeyRefs.removeAll()
        registrationErrors.removeAll()
        validationErrors.removeAll()
    }

    // MARK: - Settings observation

    private func installObservationIfNeeded() {
        guard !isObservingSettings else { return }
        isObservingSettings = true
        observeHotkeys()
    }

    /// Observation fires before the mutation lands, so the rebind is hopped to
    /// the main queue and the tracking is re-armed afterwards. The closure
    /// captures `self` weakly, so observation does not keep the manager alive.
    private func observeHotkeys() {
        withObservationTracking {
            _ = settings.hotkeyScreen
            _ = settings.hotkeyArea
            _ = settings.hotkeyWindow
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.reregister()
                    self.observeHotkeys()
                }
            }
        }
    }

    // MARK: - Dispatch

    fileprivate func handleHotkey(_ kind: CaptureKind) {
        onTrigger(kind)
    }

    static func id(for kind: CaptureKind) -> UInt32 {
        switch kind {
        case .screen: return 1
        case .area: return 2
        case .window: return 3
        }
    }

    /// Maps the numeric Carbon hot key id back to its capture kind. Ids outside
    /// 1–3 belong to another handler and are ignored.
    nonisolated static func kind(forHotkeyID id: UInt32) -> CaptureKind? {
        switch id {
        case 1: return .screen
        case 2: return .area
        case 3: return .window
        default: return nil
        }
    }
}

// MARK: - macOS shortcut conflict (spec §1, §6)

/// Explains once that macOS owns `⇧⌘3`. The default binding stays; the user can
/// open the Keyboard settings pane and rebind Capture Window later.
@MainActor
enum HotkeyConflictNotice {
    static let keyboardSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    )!

    /// Only a first launch that still has the default Capture Window shortcut
    /// needs the notice.
    static func shouldPresent(settings: SettingsStore) -> Bool {
        !settings.hasShownHotkeyConflictNotice && settings.hotkeyWindow == .windowDefault
    }

    /// Records that the notice was shown, then presents it. The flag is written
    /// first so a crash before dismissal cannot repeat the notice forever.
    static func presentIfNeeded(settings: SettingsStore) {
        guard shouldPresent(settings: settings) else { return }
        settings.hasShownHotkeyConflictNotice = true

        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "⇧⌘3 is reserved by macOS"
        alert.informativeText = """
            macOS uses ⇧⌘3 for its own screenshots, so Capture Window may not \
            receive it while the system shortcut is enabled. You can rebind \
            Capture Window later in Settings › Shortcuts.
            """
        alert.addButton(withTitle: "Open Keyboard Settings")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(keyboardSettingsURL)
        }
    }
}
