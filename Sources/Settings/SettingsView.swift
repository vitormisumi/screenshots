import AppKit
import SwiftUI

/// The settings form from spec §6: General, Window captures, Filename,
/// Shortcuts and About in one scrolling `Form`. Values are edited in place
/// through `SettingsStore`, so changes apply and persist immediately.
struct SettingsView: View {
    @Bindable var settings: SettingsStore
    let loginItem: LoginItemController
    let hotkeyManager: HotkeyManager?
    let chooseDirectory: () -> Void

    /// Tokens the filename field can append (spec §6).
    private static let filenameTokens = [
        "{yyyy}", "{MM}", "{dd}", "{HH}", "{mm}", "{ss}", "{kind}",
    ]

    init(
        settings: SettingsStore,
        loginItem: LoginItemController,
        hotkeyManager: HotkeyManager?,
        chooseDirectory: @escaping () -> Void
    ) {
        self.settings = settings
        self.loginItem = loginItem
        self.hotkeyManager = hotkeyManager
        self.chooseDirectory = chooseDirectory
    }

    var body: some View {
        Form {
            generalSection
            windowSection
            filenameSection
            shortcutsSection
            aboutSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 560)
    }

    // MARK: - General

    private var generalSection: some View {
        Section("General") {
            Picker("After capture", selection: $settings.afterCaptureAction) {
                Text("Edit").tag(AfterCaptureAction.edit)
                Text("Copy").tag(AfterCaptureAction.copy)
                Text("Save").tag(AfterCaptureAction.save)
            }
            .pickerStyle(.segmented)

            Text("Edit opens the capture in the editor, Copy puts it on the clipboard, and Save writes it to the folder below.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle(
                "Launch at login",
                isOn: Binding(
                    get: { loginItem.isOn },
                    set: { loginItem.setEnabled($0) }
                )
            )

            if loginItem.requiresApproval {
                Text("Approval required in System Settings › General › Login Items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Login Items") {
                    loginItem.openLoginItemsSettings()
                }
                .controlSize(.small)
            }

            if case .unavailable(let reason) = loginItem.status {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let error = loginItem.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("Screenshots must stay in /Applications to launch at login.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Window captures

    private var windowSection: some View {
        Section("Window captures") {
            Picker("Background", selection: $settings.windowBackground) {
                Text("Transparent").tag(WindowBackground.transparent)
                Text("Solid colour").tag(WindowBackground.solid)
                Text("Trim").tag(WindowBackground.trim)
            }
            .pickerStyle(.segmented)

            HStack(alignment: .center, spacing: 12) {
                ColorPicker("Solid colour", selection: solidColorBinding)
                    .disabled(settings.windowBackground != .solid)

                Spacer(minLength: 0)

                WindowBackgroundPreview(
                    background: settings.windowBackground,
                    color: settings.solidBackgroundColor
                )
            }

            Text("Transparent keeps the window's shadow and alpha; Solid colour fills every transparent pixel; Trim crops to the window's visible edges.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var solidColorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: settings.solidBackgroundColor) },
            set: { settings.solidBackgroundColor = NSColor($0) }
        )
    }

    // MARK: - Filename

    private var filenameSection: some View {
        Section("Filename") {
            TextField("Template", text: $settings.filenameTemplate)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 56), spacing: 6)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(Self.filenameTokens, id: \.self) { token in
                    Button(token) {
                        settings.filenameTemplate += token
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Insert \(token)")
                }
            }

            LabeledContent("Preview") {
                Text(Self.filenamePreview(template: settings.filenameTemplate, date: Date()))
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            LabeledContent("Folder") {
                HStack(spacing: 8) {
                    Text(settings.saveDirectory.path)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.saveDirectory.path)

                    Button("Choose…", action: chooseDirectory)
                        .controlSize(.small)
                }
            }

            Text("`/` and `:` become `-`, surrounding spaces are trimmed, and an existing name gains ` 2`, ` 3`, … before `.png`.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        Section("Shortcuts") {
            ForEach(CaptureKind.allCases, id: \.self) { kind in
                LabeledContent(Self.title(for: kind)) {
                    HotkeyRecorderView(
                        config: settings.hotkeyConfigs[kind] ?? .defaultValue(for: kind),
                        defaultConfig: .defaultValue(for: kind),
                        validate: { candidate in
                            HotkeyConfig.validate(
                                candidate,
                                for: kind,
                                configs: settings.hotkeyConfigs
                            )
                        },
                        onChange: { config in
                            switch kind {
                            case .screen: settings.hotkeyScreen = config
                            case .area: settings.hotkeyArea = config
                            case .window: settings.hotkeyWindow = config
                            }
                        }
                    )
                }

                if let warning = warning(for: kind) {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Text("macOS also owns ⇧⌘3; if Capture Window does not work, rebind it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func warning(for kind: CaptureKind) -> String? {
        Self.shortcutWarning(
            validation: hotkeyManager?.validationErrors[kind],
            registrationError: hotkeyManager?.registrationErrors[kind],
            handlerFailed: hotkeyManager?.handlerError != nil
        )
    }

    // MARK: - About

    private var aboutSection: some View {
        Section("About") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Screenshots")
                    .font(.headline)
                Text(Self.versionText(info: Bundle.main.infoDictionary))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Screen Recording and Accessibility permissions are managed in System Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Testable helpers

    /// The filename a screen capture would get from `template` at `date`.
    static func filenamePreview(template: String, date: Date) -> String {
        FilenameTemplate.preview(template: template, kind: .screen, date: date)
    }

    /// The warning shown under a shortcut row. A validation message wins over a
    /// Carbon failure, because it is the actionable cause; `handlerFailed`
    /// covers a shared Carbon handler that never installed.
    static func shortcutWarning(
        validation: HotkeyConfig.HotkeyValidation?,
        registrationError: OSStatus?,
        handlerFailed: Bool
    ) -> String? {
        if let validation, let message = HotkeyRecorderView.message(for: validation) {
            return message
        }
        if registrationError != nil || handlerFailed {
            return "This shortcut is already in use by macOS or another app."
        }
        return nil
    }

    /// "version (build)" from an info dictionary, with the project's version
    /// numbers as the fallback.
    static func versionText(info: [String: Any]?) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    private static func title(for kind: CaptureKind) -> String {
        switch kind {
        case .screen: return "Capture Screen"
        case .area: return "Capture Area"
        case .window: return "Capture Window"
        }
    }
}

// MARK: - Window background preview

/// A compact window-shaped swatch: a checkerboard for transparent and trim,
/// the chosen fill for solid.
private struct WindowBackgroundPreview: View {
    let background: WindowBackground
    let color: NSColor

    var body: some View {
        ZStack {
            switch background {
            case .transparent, .trim:
                Checkerboard()
            case .solid:
                Color(nsColor: color)
            }

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(Color(nsColor: .tertiaryLabelColor))
                            .frame(width: 5, height: 5)
                    }
                    Spacer()
                }
                .padding(6)
                Spacer()
            }
        }
        .frame(width: 160, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor))
        )
        .accessibilityHidden(true)
    }
}

/// Alternating squares that make transparency visible without a custom image.
private struct Checkerboard: View {
    private let square: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            let columns = Int(ceil(size.width / square))
            let rows = Int(ceil(size.height / square))
            let light = Color(nsColor: .controlBackgroundColor)
            let dark = Color(nsColor: .separatorColor)

            for row in 0..<rows {
                for column in 0..<columns {
                    let rect = CGRect(
                        x: CGFloat(column) * square,
                        y: CGFloat(row) * square,
                        width: square,
                        height: square
                    )
                    let isLight = (row + column).isMultiple(of: 2)
                    context.fill(Path(rect), with: .color(isLight ? light : dark))
                }
            }
        }
    }
}
