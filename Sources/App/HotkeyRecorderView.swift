import AppKit
import SwiftUI

/// What a key press means while a `HotkeyRecorderView` is recording.
enum HotkeyRecorderDecision: Equatable {
    case cancel
    case restoreDefault
    case accept(HotkeyConfig)
    case reject(HotkeyConfig.HotkeyValidation)
    case ignore
}

/// The notification posted when a recorder starts. Every recorder stops when it
/// sees another view's identity, so only one field records at a time.
private let hotkeyRecorderRecordingStarted = Notification.Name(
    "HotkeyRecorderView.recordingStarted"
)

/// A compact shortcut field for a Settings form row: click to record, `Esc`
/// cancels, `Delete` restores the default, and the candidate updates live.
struct HotkeyRecorderView: View {
    var config: HotkeyConfig
    var defaultConfig: HotkeyConfig
    /// `validate` and `onChange` must capture stable state (the settings
    /// store), not a value that changes underneath the view: the recorder
    /// copies them only on appearance and when `config`/`defaultConfig`
    /// change, so a closure over a transient value would go stale while
    /// recording.
    var validate: (HotkeyConfig) -> HotkeyConfig.HotkeyValidation
    var onChange: (HotkeyConfig) -> Void

    @StateObject private var controller: HotkeyRecorderController

    init(
        config: HotkeyConfig,
        defaultConfig: HotkeyConfig,
        validate: @escaping (HotkeyConfig) -> HotkeyConfig.HotkeyValidation,
        onChange: @escaping (HotkeyConfig) -> Void
    ) {
        self.config = config
        self.defaultConfig = defaultConfig
        self.validate = validate
        self.onChange = onChange
        let controller = HotkeyRecorderController()
        controller.defaultConfig = defaultConfig
        controller.validate = validate
        controller.onChange = onChange
        _controller = StateObject(wrappedValue: controller)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: toggleRecording) {
                Text(label)
                    .font(.callout)
                    .lineLimit(1)
                    .frame(minWidth: 96)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                controller.isRecording
                                    ? Color.accentColor
                                    : Color(nsColor: .separatorColor),
                                lineWidth: controller.isRecording ? 2 : 1
                            )
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to record a shortcut. Esc cancels; Delete restores the default.")
            .accessibilityLabel(accessibilityLabel)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear(perform: configure)
        .onChange(of: config) { _, _ in configure() }
        .onChange(of: defaultConfig) { _, _ in configure() }
        .onDisappear { controller.stopRecording() }
    }

    // MARK: - Labels

    private var label: String {
        guard controller.isRecording else { return config.displayString }
        let glyphs = HotkeyConfig.modifierGlyphs(from: controller.liveModifiers)
        return glyphs.isEmpty ? "Press shortcut…" : glyphs + "…"
    }

    private var message: String? {
        guard let rejection = controller.rejection else { return nil }
        return Self.message(for: rejection)
    }

    private var accessibilityLabel: String {
        controller.isRecording
            ? "Recording a new shortcut"
            : "Shortcut \(config.displayString). Click to record a new shortcut."
    }

    private func configure() {
        controller.defaultConfig = defaultConfig
        controller.validate = validate
        controller.onChange = onChange
    }

    private func toggleRecording() {
        if controller.isRecording {
            controller.stopRecording()
        } else {
            controller.startRecording()
        }
    }

    // MARK: - Pure decision table

    /// Delete is only honored while the default is currently valid: restoring
    /// a default another capture kind has since taken (or a reserved shortcut)
    /// would leave two rows identical and one failing Carbon registration, so
    /// that case is rejected and recording stays active with the message.
    static func decision(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        defaultConfig: HotkeyConfig,
        validate: (HotkeyConfig) -> HotkeyConfig.HotkeyValidation
    ) -> HotkeyRecorderDecision {
        if keyCode == 53 { return .cancel }

        let modifiers = HotkeyConfig.carbonModifiers(from: modifierFlags)
        let deleting = keyCode == 51 || keyCode == 117
        if deleting, modifiers & HotkeyConfig.activatingModifiers == 0 {
            let validation = validate(defaultConfig)
            return validation == .valid ? .restoreDefault : .reject(validation)
        }

        // Modifier keys arrive through `flagsChanged`; a key-down for one is
        // not a shortcut candidate.
        if (54...63).contains(keyCode) { return .ignore }

        guard modifiers & HotkeyConfig.activatingModifiers != 0,
              let candidate = HotkeyConfig(
                keyCode: UInt32(keyCode),
                modifiers: modifiers
              ) else {
            return .reject(.missingModifier)
        }

        let validation = validate(candidate)
        return validation == .valid ? .accept(candidate) : .reject(validation)
    }

    static func message(for validation: HotkeyConfig.HotkeyValidation) -> String? {
        switch validation {
        case .valid: return nil
        case .missingModifier: return "Include ⌘, ⌥ or ⌃"
        case .duplicate: return "Already used by another capture"
        case .reserved: return "Reserved by the app"
        case .unsupportedKey: return "Unsupported key"
        case .invalidModifiers: return "Unsupported modifiers"
        }
    }
}

/// Owns the local event monitor and the single-recorder coordination so the
/// view struct stays declarative.
private final class HotkeyRecorderController: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var liveModifiers: NSEvent.ModifierFlags = []
    @Published private(set) var rejection: HotkeyConfig.HotkeyValidation?

    var defaultConfig = HotkeyConfig.screenDefault
    var validate: (HotkeyConfig) -> HotkeyConfig.HotkeyValidation = { _ in .valid }
    var onChange: (HotkeyConfig) -> Void = { _ in }

    private let identity = UUID()
    private var monitor: Any?
    private var startObserver: NSObjectProtocol?

    init() {
        startObserver = NotificationCenter.default.addObserver(
            forName: hotkeyRecorderRecordingStarted,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  self.isRecording,
                  (notification.object as? UUID) != self.identity else {
                return
            }
            self.stopRecording()
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
    }

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        rejection = nil
        liveModifiers = []
        NotificationCenter.default.post(
            name: hotkeyRecorderRecordingStarted,
            object: identity
        )
        installMonitor()
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        rejection = nil
        liveModifiers = []
        removeMonitor()
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        liveModifiers = event.modifierFlags

        guard event.type == .keyDown else {
            return event
        }

        let decision = HotkeyRecorderView.decision(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            defaultConfig: defaultConfig,
            validate: validate
        )
        apply(decision)
        return nil
    }

    private func apply(_ decision: HotkeyRecorderDecision) {
        switch decision {
        case .cancel:
            stopRecording()
        case .restoreDefault:
            let fallback = defaultConfig
            stopRecording()
            onChange(fallback)
        case .accept(let candidate):
            stopRecording()
            onChange(candidate)
        case .reject(let validation):
            rejection = validation
        case .ignore:
            break
        }
    }
}
