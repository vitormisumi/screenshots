import AppKit

/// The live bubble behind the inline text field: the rounded bubble rect plus
/// the tail below it, drawn with the same helper as the committed annotation.
/// It extends past the field's bottom edge for the tail and never takes a
/// click, so the canvas still commits the edit as before.
final class BubbleBackgroundView: NSView {
    var fillColor: NSColor = .clear { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var tailHalfBase: CGFloat = 0 { didSet { needsDisplay = true } }
    var tailHeight: CGFloat = 0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    /// The tail hangs below the field in canvas space, so a click there
    /// belongs to the canvas (which commits the open field), not to the bubble.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let bubble = CGRect(
            x: 0,
            y: 0,
            width: bounds.width,
            height: max(bounds.height - tailHeight, 0)
        )
        let tail = [
            CGPoint(x: bubble.midX - tailHalfBase, y: bubble.maxY),
            CGPoint(x: bubble.midX + tailHalfBase, y: bubble.maxY),
            CGPoint(x: bubble.midX, y: bubble.maxY + tailHeight),
        ]
        AnnotationRenderer.drawTextBubble(
            bubble: bubble,
            tail: tail,
            color: fillColor,
            cornerRadius: cornerRadius,
            in: context
        )
    }
}

/// A single-line inline editor placed over the canvas for the text tool.
/// Return commits, Esc cancels, and losing focus commits.
///
/// The field is centred on the bubble anchor (`annotation.points[0]`): its
/// frame is the glyph box plus the bubble padding, symmetric around the click,
/// and typing re-derives the origin from the fixed centre so growth is equal
/// left and right. A `BubbleBackgroundView` behind it paints the bubble and
/// tail with the renderer's own shape code; the field itself is transparent and
/// starts its glyphs at the same inset the renderer uses.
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
    private var backgroundView: BubbleBackgroundView?
    /// The bubble centre (`annotation.points[0]` in view points). The frame is
    /// rebuilt around it on every size change, so growth is symmetric instead
    /// of moving the text.
    private var bubbleCentre: CGPoint?
    /// The bubble padding in force for the open field. Kept alongside
    /// `bubbleCentre` so typing resizes with the same padding the field was
    /// opened and last restyled with.
    private var padding: CGSize?
    /// The tail height in force for the open field, so the background frame is
    /// re-derived along with the field on every resize.
    private var tailHeight: CGFloat = 0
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

    /// The background view's frame: the field frame grown downwards by the
    /// tail, so the bubble occupies the background's top part and the tail
    /// hangs below it.
    static func backgroundFrame(for fieldFrame: CGRect, tailHeight: CGFloat) -> CGRect {
        CGRect(
            x: fieldFrame.minX,
            y: fieldFrame.minY,
            width: fieldFrame.width,
            height: fieldFrame.height + tailHeight
        )
    }

    /// Applies a live font/colour change from the option bar. The frame is
    /// recomputed from the bubble centre and the current text, so shrinking
    /// removes the larger size instead of retaining it, and the bubble grows
    /// equally left and right of the fixed centre.
    func update(
        font: NSFont,
        textColor: NSColor,
        background: NSColor,
        padding: CGSize,
        cornerRadius: CGFloat,
        tailHalfBase: CGFloat,
        tailHeight: CGFloat
    ) {
        guard let field else { return }
        field.font = font
        self.padding = padding
        self.tailHeight = tailHeight
        applyTextInsets(to: field, textColor: textColor, padding: padding)

        backgroundView?.fillColor = background
        backgroundView?.cornerRadius = cornerRadius
        backgroundView?.tailHalfBase = tailHalfBase
        backgroundView?.tailHeight = tailHeight

        if let editor = field.currentEditor() as? NSTextView {
            editor.font = font
            editor.textColor = textColor
        }

        resizeToFitCurrentText()
    }

    /// Re-anchors the open field after the canvas or window resizes: adopts the
    /// new bubble centre and the style derived from the new fit, rebuilds both
    /// frames around the new centre and re-homes the field editor. The
    /// in-progress string and selection are preserved; this never commits.
    func reposition(
        center: CGPoint,
        font: NSFont,
        padding: CGSize,
        cornerRadius: CGFloat,
        tailHalfBase: CGFloat,
        tailHeight: CGFloat
    ) {
        guard let field else { return }
        bubbleCentre = center
        self.padding = padding
        self.tailHeight = tailHeight

        field.font = font
        applyTextInsets(to: field, textColor: field.textColor ?? .white, padding: padding)
        backgroundView?.cornerRadius = cornerRadius
        backgroundView?.tailHalfBase = tailHalfBase
        backgroundView?.tailHeight = tailHeight

        if let editor = field.currentEditor() as? NSTextView {
            editor.font = font
        }

        resizeToFitCurrentText()
    }

    /// The text changed in the field editor. Grow or shrink the bubble right
    /// away instead of waiting for the commit to redraw the annotation.
    func controlTextDidChange(_ obj: Notification) {
        resizeToFitCurrentText()
    }

    /// Opens the field around the bubble centre `centre` in `view`'s
    /// coordinates. The frame is centred on it on both axes; the tail hangs
    /// below from a transparent background behind the field.
    func begin(
        at centre: CGPoint,
        in view: NSView,
        text: String,
        font: NSFont,
        textColor: NSColor,
        background: NSColor,
        padding: CGSize,
        cornerRadius: CGFloat,
        tailHalfBase: CGFloat,
        tailHeight: CGFloat,
        onCommit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        cancelPending()

        let size = Self.fieldFrame(text: text, font: font, padding: padding).size
        let frame = CGRect(
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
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
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.delegate = self
        applyTextInsets(to: field, textColor: textColor, padding: padding)

        let backgroundView = BubbleBackgroundView(
            frame: Self.backgroundFrame(for: frame, tailHeight: tailHeight)
        )
        backgroundView.fillColor = background
        backgroundView.cornerRadius = cornerRadius
        backgroundView.tailHalfBase = tailHalfBase
        backgroundView.tailHeight = tailHeight

        self.field = field
        self.backgroundView = backgroundView
        self.bubbleCentre = centre
        self.padding = padding
        self.tailHeight = tailHeight
        self.onCommit = onCommit
        self.onCancel = onCancel
        finished = false

        view.addSubview(backgroundView)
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

    /// Commits the open field through the same path as Return or losing focus.
    /// A no-op once the field has already committed or been cancelled, so an
    /// export that resigned the field first cannot commit it twice.
    func commitPending() {
        finish(commit: true)
    }

    /// Rebuilds the field frame from the current text and the stored bubble
    /// centre/padding, re-derives the background frame from it, then re-homes
    /// the field editor on the new text rect. Single source for `update` and
    /// `controlTextDidChange`.
    private func resizeToFitCurrentText() {
        guard let field, let centre = bubbleCentre, let padding else { return }
        let font = field.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let size = Self.fieldFrame(text: field.stringValue, font: font, padding: padding).size
        let frame = CGRect(
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        field.frame = frame
        backgroundView?.frame = Self.backgroundFrame(for: frame, tailHeight: tailHeight)

        guard let editor = field.currentEditor() as? NSTextView else { return }
        let textRect = field.cell?.drawingRect(forBounds: field.bounds) ?? field.bounds
        if let superview = editor.superview {
            editor.frame = superview.convert(textRect, from: field)
        }
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    /// Gives the cell the same text inset the renderer uses and keeps the field
    /// itself transparent so the bubble background shows through.
    private func applyTextInsets(
        to field: NSTextField,
        textColor: NSColor,
        padding: CGSize
    ) {
        field.textColor = textColor
        field.drawsBackground = false
        field.backgroundColor = .clear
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
        removeViews()

        if commit {
            onCommit?(text)
        } else {
            onCancel?()
        }
    }

    private func cancelPending() {
        guard field != nil else { return }
        removeViews()
    }

    /// Tears down the field and its bubble background together; every finish
    /// and cancel path goes through here so neither view can outlive the edit.
    private func removeViews() {
        field?.delegate = nil
        field?.removeFromSuperview()
        backgroundView?.removeFromSuperview()
        field = nil
        backgroundView = nil
        bubbleCentre = nil
        padding = nil
        tailHeight = 0
        onCommit = nil
        onCancel = nil
    }
}
