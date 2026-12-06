import AppKit
import SwiftUI

/// The editor chrome: one control bar (tools | colour + width | tool options)
/// above the AppKit canvas.
struct EditorView: View {
    @Bindable var state: EditorState
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            controlBar
                .padding(.top, 12)
                .padding(.bottom, 8)
            CanvasRepresentable(state: state, onCopy: onCopy, onSave: onSave)
                .overlay(alignment: .bottomTrailing) {
                    exportButtons
                        .padding(14)
                }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    /// Bottom-right export pills. The overlay only covers its own content, so
    /// canvas clicks outside the pills still reach the canvas.
    private var exportButtons: some View {
        HStack(spacing: 8) {
            exportButton(
                title: "Copy",
                symbol: "doc.on.doc",
                hint: "Esc",
                help: "Copy image (Esc)",
                action: onCopy
            )
            exportButton(
                title: "Save",
                symbol: "square.and.arrow.down",
                hint: "⌘S",
                help: "Save image (⌘S)",
                action: onSave
            )
        }
    }

    private func exportButton(
        title: String,
        symbol: String,
        hint: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(hint)
                    .font(.system(size: 10, weight: .medium).monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.08))
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08))
            )
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// A control-bar separator with enough contrast to read against the
    /// ultra-thin material in both appearances.
    private var controlBarSeparator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.30))
            .frame(width: 1, height: 20)
    }

    private var controlBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(EditorTool.groups.indices, id: \.self) { index in
                    if index > 0 {
                        controlBarSeparator
                    }
                    ForEach(EditorTool.groups[index].tools) { tool in
                        toolButton(tool)
                    }
                }
            }

            controlBarSeparator

            Button {
                ColorPanelController.shared.present(color: state.color) { [weak state] color in
                    state?.color = color
                }
            } label: {
                Circle()
                    .fill(Color(nsColor: state.color))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .help("Colour")
            .accessibilityLabel("Colour")
            .accessibilityValue(Self.hexString(for: state.color))

            Slider(value: widthBinding, in: widthRange)
                .frame(minWidth: 44, idealWidth: 90, maxWidth: 110)
                .help("Stroke width")
                .accessibilityLabel("Stroke width")

            HStack(spacing: 6) {
                if hasToolOptions {
                    controlBarSeparator
                    toolOptions
                }
            }
            .frame(minWidth: 135, idealWidth: 150, maxWidth: 150, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        Button {
            state.tool = tool
        } label: {
            Image(systemName: tool.symbolName)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(state.tool == tool ? Color.accentColor.opacity(0.22) : Color.clear)
                )
                .foregroundStyle(state.tool == tool ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(tool.displayName)
        .accessibilityLabel(tool.displayName)
        .accessibilityAddTraits(state.tool == tool ? .isSelected : [])
    }

    /// A selected annotation drives the type-specific control only when its
    /// kind has one; otherwise fall back to the active tool. Selecting an arrow
    /// and then pressing T still shows the text-size control.
    private var optionKind: AnnotationKind? {
        Self.preferredOptionKind(
            selected: state.selectedAnnotation?.kind,
            tool: state.tool.annotationKind
        )
    }

    private static let supportedKinds: Set<AnnotationKind> = [
        .text, .counter, .blur, .zoom, .magnifier, .spotlight,
    ]

    static func preferredOptionKind(
        selected: AnnotationKind?,
        tool: AnnotationKind?
    ) -> AnnotationKind? {
        if let selected, supportedKinds.contains(selected) {
            return selected
        }
        if let tool, supportedKinds.contains(tool) {
            return tool
        }
        return nil
    }

    private var hasToolOptions: Bool {
        switch optionKind {
        case .text?, .counter?, .blur?, .zoom?, .magnifier?, .spotlight?:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var toolOptions: some View {
        switch optionKind {
        case .text?:
            optionSlider(
                symbol: "textformat.size",
                value: textSizeBinding,
                range: 12...240,
                label: "\(Int(state.textSize))",
                spokenValue: Self.spokenOptionValue("\(Int(state.textSize))", unit: "points"),
                help: "Text size"
            )
        case .counter?:
            optionSlider(
                symbol: "1.circle",
                value: counterSizeBinding,
                range: 24...96,
                label: "\(Int(state.counterSize))",
                spokenValue: Self.spokenOptionValue("\(Int(state.counterSize))", unit: "points"),
                help: "Counter size"
            )
        case .blur?:
            optionSlider(
                symbol: "circle.dotted",
                value: blurBinding,
                range: 4...40,
                label: "\(Int(state.blurRadius))",
                spokenValue: Self.spokenOptionValue("\(Int(state.blurRadius))", unit: "pixels"),
                help: "Blur radius"
            )
        case .zoom?:
            optionSlider(
                symbol: "plus.magnifyingglass",
                value: zoomBinding,
                range: 1.5...4.0,
                label: String(format: "%.1f×", state.zoomFactor),
                spokenValue: Self.spokenOptionValue(
                    String(format: "%.1f", state.zoomFactor),
                    unit: "times"
                ),
                help: "Zoom factor"
            )
        case .magnifier?:
            magnifierFactorReadout
        case .spotlight?:
            Picker("", selection: shapeBinding) {
                Text("Ellipse").tag(SpotlightShape.ellipse)
                Text("Rect").tag(SpotlightShape.rectangle)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 128)
            .help("Spotlight shape")
            .accessibilityLabel("Spotlight shape")
        default:
            EmptyView()
        }
    }

    /// The accessibility value for a tool option: the visible value plus its
    /// unit, e.g. "24 points" or "1.5 times".
    static func spokenOptionValue(_ value: String, unit: String) -> String {
        "\(value) \(unit)"
    }

    /// The derived magnification a two-circle magnifier encodes, shown to one
    /// decimal, e.g. "2.0×" or "1.8×".
    static func magnifierFactorLabel(_ factor: CGFloat) -> String {
        String(format: "%.1f×", factor)
    }

    /// A read-only factor for the two-circle magnifier: the ratio is derived from
    /// the circle geometry, so there is no slider to edit it.
    private var magnifierFactorReadout: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus.magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(Self.magnifierFactorLabel(state.magnifierFactor))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Magnification (read-only)")
                .accessibilityValue(Self.spokenOptionValue(
                    String(format: "%.1f", state.magnifierFactor),
                    unit: "times"
                ))
        }
        .help("Magnification (read-only)")
    }

    private func optionSlider(
        symbol: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        label: String,
        spokenValue: String? = nil,
        help: String
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(value: value, in: range)
                .frame(minWidth: 44, idealWidth: 96, maxWidth: 110)
                .accessibilityLabel(help)
                .accessibilityValue(spokenValue ?? label)
            Text(label)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .help(help)
    }

    static func hexString(for color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        let red = min(max(Int((srgb.redComponent * 255).rounded()), 0), 255)
        let green = min(max(Int((srgb.greenComponent * 255).rounded()), 0), 255)
        let blue = min(max(Int((srgb.blueComponent * 255).rounded()), 0), 255)
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    private var widthBinding: Binding<Double> {
        Binding(
            get: { Double(state.width) },
            set: { state.width = CGFloat($0) }
        )
    }

    private var widthRange: ClosedRange<Double> {
        let range = state.widthRange
        return Double(range.lowerBound)...Double(range.upperBound)
    }

    private var textSizeBinding: Binding<Double> {
        Binding(
            get: { Double(state.textSize) },
            set: { state.textSize = CGFloat($0) }
        )
    }

    private var counterSizeBinding: Binding<Double> {
        Binding(
            get: { Double(state.counterSize) },
            set: { state.counterSize = CGFloat($0) }
        )
    }

    private var blurBinding: Binding<Double> {
        Binding(
            get: { Double(state.blurRadius) },
            set: { state.blurRadius = CGFloat($0) }
        )
    }

    private var zoomBinding: Binding<Double> {
        Binding(
            get: { Double(state.zoomFactor) },
            set: { state.zoomFactor = CGFloat($0) }
        )
    }

    private var shapeBinding: Binding<SpotlightShape> {
        Binding(
            get: { state.spotlightShape },
            set: { state.spotlightShape = $0 }
        )
    }
}

/// Drives the shared system colour panel for the control-bar swatch.
/// The panel holds its target unretained, so the controller lives for the
/// app lifetime.
@MainActor
private final class ColorPanelController: NSObject {
    static let shared = ColorPanelController()

    private var onChange: ((NSColor) -> Void)?
    private var previousShowsAlpha: Bool?
    private var previousIsContinuous: Bool?

    func present(color: NSColor, onChange: @escaping (NSColor) -> Void) {
        self.onChange = onChange

        let panel = NSColorPanel.shared
        if previousShowsAlpha == nil {
            previousShowsAlpha = panel.showsAlpha
        }
        if previousIsContinuous == nil {
            previousIsContinuous = panel.isContinuous
        }
        panel.isContinuous = true
        panel.showsAlpha = false
        panel.color = color
        panel.setTarget(self)
        panel.setAction(#selector(handleColorChange(_:)))

        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: nil
        )
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(hostWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: window
            )
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hostWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: panel
        )

        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        guard previousShowsAlpha != nil || previousIsContinuous != nil else { return }

        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: nil
        )
        onChange = nil

        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        if let previousShowsAlpha {
            panel.showsAlpha = previousShowsAlpha
            self.previousShowsAlpha = nil
        }
        if let previousIsContinuous {
            panel.isContinuous = previousIsContinuous
            self.previousIsContinuous = nil
        }
        panel.orderOut(nil)
    }

    @objc private func hostWindowWillClose(_ notification: Notification) {
        dismiss()
    }

    @objc private func handleColorChange(_ sender: NSColorPanel) {
        onChange?(sender.color)
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    let state: EditorState
    let onCopy: () -> Void
    let onSave: () -> Void

    func makeNSView(context: Context) -> CanvasView {
        let canvas = CanvasView(state: state)
        canvas.onCopy = onCopy
        canvas.onSave = onSave
        return canvas
    }

    func updateNSView(_ nsView: CanvasView, context: Context) {
        nsView.onCopy = onCopy
        nsView.onSave = onSave
        nsView.refresh()
    }
}
