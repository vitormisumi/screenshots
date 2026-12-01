import AppKit

/// A single-line inline editor placed over the canvas for the text tool.
/// Return commits, Esc cancels, and losing focus commits.
@MainActor
final class TextEditingOverlay: NSObject, NSTextFieldDelegate {
    private var field: NSTextField?
    private var onCommit: ((String) -> Void)?
    private var onCancel: (() -> Void)?
    private var finished = false

    var isEditing: Bool { field != nil }

    /// The field frame for `text` and `font`, with a zero origin. The width has
    /// a 40 pt minimum plus 10 pt padding; the height always fits the line.
    static func fieldFrame(text: String, font: NSFont) -> CGRect {
        let measured = (text.isEmpty ? " " : text as NSString)
            .size(withAttributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        return CGRect(
            x: 0,
            y: 0,
            width: max(ceil(measured.width), 40) + 10,
            height: max(lineHeight, ceil(measured.height)) + 4
        )
    }

    /// Applies a live font/colour change from the option bar. The frame is
    /// recomputed from the current text and font, so shrinking removes the
    /// larger size instead of retaining it.
    func update(font: NSFont, color: NSColor? = nil) {
        guard let field else { return }
        field.font = font
        if let color {
            field.textColor = color
        }
        if let editor = field.currentEditor() as? NSTextView {
            editor.font = font
            if let color {
                editor.textColor = color
            }
        }

        let frame = Self.fieldFrame(text: field.stringValue, font: font)
        field.frame = CGRect(origin: field.frame.origin, size: frame.size)
    }

    /// Opens the field with its top-left at `point` in `view`'s coordinates.
    func begin(
        at point: CGPoint,
        in view: NSView,
        text: String,
        font: NSFont,
        color: NSColor,
        onCommit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        cancelPending()

        let size = Self.fieldFrame(text: text, font: font).size
        let frame = CGRect(
            x: point.x - 2,
            y: point.y - 1,
            width: size.width,
            height: size.height
        )
        let field = NSTextField(frame: frame)
        field.stringValue = text
        field.font = font
        field.textColor = color
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self

        self.field = field
        self.onCommit = onCommit
        self.onCancel = onCancel
        finished = false

        view.addSubview(field)
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: text.count, length: 0)
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finish(commit: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finish(commit: false)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        finish(commit: true)
    }

    private func finish(commit: Bool) {
        guard !finished, let field else { return }
        finished = true

        let text = field.stringValue
        let onCommit = self.onCommit
        let onCancel = self.onCancel
        self.onCommit = nil
        self.onCancel = nil
        self.field = nil

        field.delegate = nil
        field.removeFromSuperview()

        if commit {
            onCommit?(text)
        } else {
            onCancel?()
        }
    }

    private func cancelPending() {
        guard let field else { return }
        field.delegate = nil
        field.removeFromSuperview()
        self.field = nil
        onCommit = nil
        onCancel = nil
    }
}
