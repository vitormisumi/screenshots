import AppKit

/// A single-line inline editor placed over the canvas for the text tool.
/// Return commits, Esc cancels, and losing focus commits.
///
/// The field is styled as the committed bubble: its frame is the glyph box
/// plus the bubble padding, its layer paints the bubble colour and corner
/// radius, and the text starts at the same inset the renderer uses.
@MainActor
final class TextEditingOverlay: NSObject, NSTextFieldDelegate {
    /// Keeps the field's text inside the bubble padding instead of the whole
    /// cell bounds. The same inset drives drawing, the field editor and the
    /// caret, so the editing glyphs sit where the committed glyphs will. The
    /// right inset is 2 pt smaller than the padding so the end-of-text caret
    /// stays inside the visible text rect.
    final class InsetTextFieldCell: NSTextFieldCell {
        var textInsets = NSEdgeInsets()

        override func drawingRect(forBounds rect: NSRect) -> NSRect {
            inset(rect)
        }

        override func titleRect(forBounds rect: NSRect) -> NSRect {
            inset(rect)
        }

        override func edit(
            withFrame rect: NSRect,
            in controlView: NSView,
            editor textObj: NSText,
            delegate: Any?,
            event: NSEvent?
        ) {
            super.edit(
                withFrame: inset(rect),
                in: controlView,
                editor: textObj,
                delegate: delegate,
                event: event
            )
        }

        override func select(
            withFrame rect: NSRect,
            in controlView: NSView,
            editor textObj: NSText,
            delegate: Any?,
            start selStart: Int,
            length selLength: Int
        ) {
            super.select(
                withFrame: inset(rect),
                in: controlView,
                editor: textObj,
                delegate: delegate,
                start: selStart,
                length: selLength
            )
        }

        private func inset(_ rect: NSRect) -> NSRect {
            NSRect(
                x: rect.minX + textInsets.left,
                y: rect.minY + textInsets.top,
                width: max(rect.width - textInsets.left - textInsets.right, 0),
                height: max(rect.height - textInsets.top - textInsets.bottom, 0)
            )
        }
    }

    private var field: NSTextField?
    /// The glyph point (`annotation.points[0]` in view points). The frame is
    /// rebuilt around it on every size change, so growth pushes the bubble
    /// outwards instead of moving the text.
    private var glyphAnchor: CGPoint?
    /// The bubble padding in force for the open field. Kept alongside
    /// `glyphAnchor` so typing resizes with the same padding the field was
    /// opened and last restyled with.
    private var padding: CGSize?
    private var onCommit: ((String) -> Void)?
    private var onCancel: (() -> Void)?
    private var finished = false

    var isEditing: Bool { field != nil }

    /// The bubble frame for `text` and `font`, with a zero origin: the glyph
    /// box plus `padding` on both sides. The single sizing source for `begin`,
    /// `update` and the tests, so the inline field and the committed bubble
    /// agree.
    static func fieldFrame(text: String, font: NSFont, padding: CGSize) -> CGRect {
        let measured = (text.isEmpty ? " " : text as NSString)
            .size(withAttributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let glyphBox = CGSize(
            width: max(ceil(measured.width), 1),
            height: max(lineHeight, ceil(measured.height))
        )
        return CGRect(
            x: 0,
            y: 0,
            width: glyphBox.width + 2 * padding.width,
            height: glyphBox.height + 2 * padding.height
        )
    }

    /// Applies a live font/colour change from the option bar. The frame is
    /// recomputed from the glyph anchor and the current text, so shrinking
    /// removes the larger size instead of retaining it, and the bubble grows
    /// left/up from the fixed glyph point.
    func update(
        font: NSFont,
        textColor: NSColor,
        background: NSColor,
        padding: CGSize,
        cornerRadius: CGFloat
    ) {
        guard let field else { return }
        field.font = font
        field.textColor = textColor
        self.padding = padding
        applyBubble(to: field, background: background, cornerRadius: cornerRadius, padding: padding)

        if let editor = field.currentEditor() as? NSTextView {
            editor.font = font
            editor.textColor = textColor
        }

        resizeToFitCurrentText()
    }

    /// The text changed in the field editor. Grow or shrink the bubble right
    /// away instead of waiting for the commit to redraw the annotation.
    func controlTextDidChange(_ obj: Notification) {
        resizeToFitCurrentText()
    }

    /// Opens the field around the glyph anchor `point` in `view`'s
    /// coordinates: `point` is the glyph box origin, so the frame starts one
    /// padding above and to its left.
    func begin(
        at point: CGPoint,
        in view: NSView,
        text: String,
        font: NSFont,
        textColor: NSColor,
        background: NSColor,
        padding: CGSize,
        cornerRadius: CGFloat,
        onCommit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        cancelPending()

        let size = Self.fieldFrame(text: text, font: font, padding: padding).size
        let frame = CGRect(
            x: point.x - padding.width,
            y: point.y - padding.height,
            width: size.width,
            height: size.height
        )
        let field = NSTextField(frame: frame)
        let cell = InsetTextFieldCell()
        cell.isBordered = false
        cell.drawsBackground = false
        cell.isEditable = true
        cell.isSelectable = true
        cell.wraps = false
        cell.isScrollable = true
        field.cell = cell
        field.stringValue = text
        field.font = font
        field.textColor = textColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.delegate = self
        applyBubble(to: field, background: background, cornerRadius: cornerRadius, padding: padding)

        self.field = field
        self.glyphAnchor = point
        self.padding = padding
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

    /// Rebuilds the field frame from the current text and the stored glyph
    /// anchor/padding, then re-homes the field editor on the new text rect.
    /// Single source for `update` and `controlTextDidChange`.
    private func resizeToFitCurrentText() {
        guard let field, let glyphAnchor, let padding else { return }
        let font = field.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let size = Self.fieldFrame(text: field.stringValue, font: font, padding: padding).size
        field.frame = CGRect(
            x: glyphAnchor.x - padding.width,
            y: glyphAnchor.y - padding.height,
            width: size.width,
            height: size.height
        )

        guard let editor = field.currentEditor() as? NSTextView else { return }
        let textRect = field.cell?.drawingRect(forBounds: field.bounds) ?? field.bounds
        if let superview = editor.superview {
            editor.frame = superview.convert(textRect, from: field)
        }
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    /// Paints the field's layer as the bubble and gives the cell the same text
    /// inset the renderer uses. The background is transparent so the layer
    /// shows through.
    private func applyBubble(
        to field: NSTextField,
        background: NSColor,
        cornerRadius: CGFloat,
        padding: CGSize
    ) {
        field.wantsLayer = true
        field.layer?.backgroundColor = background.cgColor
        field.layer?.cornerRadius = cornerRadius
        field.layer?.masksToBounds = true
        if let cell = field.cell as? InsetTextFieldCell {
            cell.textInsets = NSEdgeInsets(
                top: padding.height,
                left: padding.width,
                bottom: padding.height,
                right: max(padding.width - 2, 0)
            )
        }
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
        self.glyphAnchor = nil
        self.padding = nil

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
        glyphAnchor = nil
        padding = nil
        onCommit = nil
        onCancel = nil
    }
}
