import AppKit
import SwiftUI

/// The editor chrome: a tool pill above a per-tool option bar, both stacked
/// above the AppKit canvas.
struct EditorView: View {
    @Bindable var state: EditorState

    var body: some View {
        VStack(spacing: 0) {
            toolPill
                .padding(.top, 12)
                .padding(.bottom, 6)
            optionBar
                .padding(.bottom, 8)
            CanvasRepresentable(state: state)
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var toolPill: some View {
        HStack(spacing: 6) {
            ForEach(EditorTool.allCases) { tool in
                Button {
                    state.tool = tool
                } label: {
                    Image(systemName: tool.symbolName)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(state.tool == tool ? Color.accentColor.opacity(0.22) : Color.clear)
                        )
                        .foregroundStyle(state.tool == tool ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .help(tool.displayName)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    private var optionBar: some View {
        HStack(spacing: 10) {
            ColorPicker("", selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 28)
                .help("Colour")

            Slider(value: widthBinding, in: 1...40)
                .frame(width: 90)
                .help("Stroke width")

            if hasToolOptions {
                Divider()
                    .frame(height: 18)
                toolOptions
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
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
                help: "Text size"
            )
        case .counter?:
            optionSlider(
                symbol: "number.circle",
                value: counterSizeBinding,
                range: 24...96,
                label: "\(Int(state.counterSize))",
                help: "Counter size"
            )
        case .blur?:
            optionSlider(
                symbol: "circle.dotted",
                value: blurBinding,
                range: 4...40,
                label: "\(Int(state.blurRadius))",
                help: "Blur radius"
            )
        case .zoom?, .magnifier?:
            optionSlider(
                symbol: "plus.magnifyingglass",
                value: zoomBinding,
                range: 1.5...4.0,
                label: String(format: "%.1f×", state.zoomFactor),
                help: "Zoom factor"
            )
        case .spotlight?:
            Picker("", selection: shapeBinding) {
                Text("Ellipse").tag(SpotlightShape.ellipse)
                Text("Rect").tag(SpotlightShape.rectangle)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 128)
            .help("Spotlight shape")
        default:
            EmptyView()
        }
    }

    private func optionSlider(
        symbol: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        label: String,
        help: String
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Slider(value: value, in: range)
                .frame(width: 96)
            Text(label)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .help(help)
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: state.color) },
            set: { state.color = NSColor($0) }
        )
    }

    private var widthBinding: Binding<Double> {
        Binding(
            get: { Double(state.width) },
            set: { state.width = CGFloat($0) }
        )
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

private struct CanvasRepresentable: NSViewRepresentable {
    let state: EditorState

    func makeNSView(context: Context) -> CanvasView {
        CanvasView(state: state)
    }

    func updateNSView(_ nsView: CanvasView, context: Context) {
        nsView.refresh()
    }
}
