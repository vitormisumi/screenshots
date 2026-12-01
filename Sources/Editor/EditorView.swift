import AppKit
import SwiftUI

/// The editor chrome: a floating tool pill over the AppKit canvas.
struct EditorView: View {
    @Bindable var state: EditorState

    var body: some View {
        ZStack(alignment: .top) {
            CanvasRepresentable(state: state)
            toolPill
                .padding(.top, 12)
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var toolPill: some View {
        HStack(spacing: 6) {
            ForEach(EditorTool.allCases) { tool in
                Button {
                    state.tool = tool
                    restoreCanvasFocus()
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

    /// Clicking a tool button should not leave the canvas without a first
    /// responder. The key monitor covers the colour well and slider, which must
    /// keep focus while in use.
    private func restoreCanvasFocus() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow,
                  let canvas = Self.findCanvas(in: window.contentView) else {
                return
            }
            window.makeFirstResponder(canvas)
        }
    }

    private static func findCanvas(in view: NSView?) -> CanvasView? {
        guard let view else { return nil }
        if let canvas = view as? CanvasView {
            return canvas
        }
        for subview in view.subviews {
            if let canvas = findCanvas(in: subview) {
                return canvas
            }
        }
        return nil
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
