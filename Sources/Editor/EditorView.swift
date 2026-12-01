import AppKit
import SwiftUI

/// The editor chrome: a floating tool pill over the AppKit canvas.
struct EditorView: View {
    @Bindable var state: EditorState

    var body: some View {
        VStack(spacing: 0) {
            toolPill
                .padding(.top, 12)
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

            Divider()
                .frame(height: 18)

            ColorPicker("", selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 28)
                .help("Colour")

            Slider(value: widthBinding, in: 1...40)
                .frame(width: 90)
                .help("Stroke width")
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
