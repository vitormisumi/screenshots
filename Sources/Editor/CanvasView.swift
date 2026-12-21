import AppKit

/// `NSEvent` is not `Sendable`. Local event monitors only ever run on the main
/// thread, so the box lets the event cross the `assumeIsolated` boundary
/// without a global `NSEvent` conformance.
fileprivate struct KeyEventBox: @unchecked Sendable {
    let event: NSEvent
}

/// Arrow-key repeat bookkeeping: a direction change, a non-repeat press or a
/// burst reset returns the repeat count to zero.
struct NudgeBurst {
    private(set) var direction: CGPoint?
    private(set) var repeatCount = 0

    /// Returns the repeat count used by `NudgeAcceleration.step`.
    mutating func advance(dx: CGFloat, dy: CGFloat, isRepeat: Bool) -> Int {
        let sameDirection = direction.map { $0.x == dx && $0.y == dy } ?? false
        if isRepeat && sameDirection {
            repeatCount += 1
        } else {
            repeatCount = 0
        }
        direction = CGPoint(x: dx, y: dy)
        return repeatCount
    }

    mutating func reset() {
        direction = nil
        repeatCount = 0
    }
}

/// Arrow-key hold-to-accelerate steps, in image pixels.
enum NudgeAcceleration {
    static let steps: [CGFloat] = [1, 2, 3, 5, 8, 12, 18, 26, 36, 48, 64]

    /// - Parameter repeatCount: 0 for the initial press, 1 for the first key
    ///   repeat, and so on. Shift multiplies the current step by ten.
    static func step(repeatCount: Int, shift: Bool) -> CGFloat {
        let index = min(max(repeatCount, 0), steps.count - 1)
        let base = steps[index]
        return shift ? base * 10 : base
    }
}

/// Transient magnifier preview: the cursor in image pixels, the base image it
/// samples and whether the loupe should be drawn. Placed lenses are ordinary
/// `.magnifier` annotations; this struct never enters the annotation list.
struct MagnifierState {
    var cursor: CGPoint?
    var image: CGImage
    var isActive = false
}

/// The editor canvas: checkerboard, fitted image, live annotations, selection
/// outline and handles. A flipped view, so view y increases downwards like the
/// image-pixel annotation space.
@MainActor
final class CanvasView: NSView {
    let state: EditorState

    private enum DragMode {
        case none
        case drawing
        case moving
        case movingMagnifierSource
        case movingMagnifierTarget
        case resizing(Int)
    }

    private var dragMode: DragMode = .none
    private var dragOrigin: CGPoint = .zero
    private var originalAnnotation: Annotation?
    private var currentAnnotationID: UUID?
    private var nudgeGestureActive = false
    private var nudgeEndWorkItem: DispatchWorkItem?
    private var nudgeBurst = NudgeBurst()
    private var trackingArea: NSTrackingArea?
    private var keyMonitor: Any?
    private let textOverlay = TextEditingOverlay()
    /// Copy and save are owned by the window controller; the canvas only
    /// resolves the shortcut or button press and calls back.
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var editingTextID: UUID?
    private var editingTextIsNew = false
    private var editingTextOriginal = ""
    private var magnifier: MagnifierState
    private var hoveredCounterID: UUID?
    /// The layout state and bubble anchor the live field was last presented or
    /// repositioned with. Resize callbacks compare against it so a redundant
    /// pass - including the one a reposition's own frame changes may trigger -
    /// does no work and cannot recurse.
    private var inlineEditorAnchor: InlineEditorAnchor?

    private struct InlineEditorAnchor: Equatable {
        var centre: CGPoint
        var scale: CGFloat
        var fontSize: CGFloat
    }

    init(state: EditorState) {
        self.state = state
        self.magnifier = MagnifierState(image: state.image)
        super.init(frame: .zero)
        state.onAnnotationsChanged = { [weak self] in
            guard let self else { return }
            self.needsDisplay = true
            self.window?.invalidateCursorRects(for: self)
        }
        state.onInlineTextStyleChanged = { [weak self] in
            self?.syncInlineTextEditorStyle()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    /// Whether the live loupe would be drawn at the tracked cursor.
    var isMagnifierPreviewActive: Bool { magnifier.isActive }

    func refresh() {
        // Tool switches and other SwiftUI refreshes must derive the loupe from
        // the last cursor position, not switch it on unconditionally.
        refreshHoverState()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        window?.makeFirstResponder(self)
        installKeyMonitor()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            removeKeyMonitor()
        }
        // The tracked point belongs to the window being left, so any window
        // change - to another window or to none - drops it. Re-deriving from an
        // empty cursor keeps a re-shown or re-parented canvas from restoring a
        // stale hover, loupe or cursor.
        magnifier.cursor = nil
        refreshHoverState()
        super.viewWillMove(toWindow: newWindow)
    }

    /// Stops the local key monitor. Called when the editor window closes,
    /// because a closed window keeps its content view attached.
    func stop() {
        removeKeyMonitor()
    }

    /// Commits an open inline text field before an export renders, so a pill
    /// click exports what is on screen instead of the last committed value.
    /// Returns whether a field was open when called; a field the keyboard path
    /// already committed is no longer open, so exports never commit twice.
    @discardableResult
    func commitInlineTextForExport() -> Bool {
        guard state.isInlineTextEditing || textOverlay.isEditing else { return false }
        // Resigning ends the field editor and commits synchronously through
        // controlTextDidEndEditing when the field owns first responder. The
        // overlay commit covers a field that is open without focus; it is a
        // no-op once the resign has already committed.
        window?.makeFirstResponder(self)
        textOverlay.commitPending()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Layout

    /// Keeps an open inline field anchored to its image point when the canvas
    /// or window changes size. `setFrameSize` covers direct canvas resizes and
    /// `layout` covers passes driven by constraint or window changes; the
    /// anchor guard makes the second call a no-op.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        repositionInlineTextEditorIfNeeded()
    }

    override func layout() {
        super.layout()
        repositionInlineTextEditorIfNeeded()
    }

    private struct CanvasLayout {
        let scale: CGFloat
        let origin: CGPoint
        let imageSize: CGSize
    }

    private var canvasLayout: CanvasLayout {
        let imageSize = state.imageSize
        let scale = state.fitScale(for: bounds.size, backingScale: window?.backingScaleFactor ?? 1)
        let display = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CanvasLayout(
            scale: scale,
            origin: CGPoint(
                x: (bounds.width - display.width) / 2,
                y: (bounds.height - display.height) / 2
            ),
            imageSize: imageSize
        )
    }

    /// Maps a point in image pixels to canvas view points for a fitted layout
    /// with `scale` points per pixel and `origin` at the image's top-left.
    static func viewPoint(forImagePoint point: CGPoint, scale: CGFloat, origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    private func imagePoint(for event: NSEvent) -> CGPoint {
        let viewPoint = convert(event.locationInWindow, from: nil)
        let layout = canvasLayout
        return CGPoint(
            x: (viewPoint.x - layout.origin.x) / layout.scale,
            y: (viewPoint.y - layout.origin.y) / layout.scale
        )
    }

    private func clampedImagePoint(for event: NSEvent) -> CGPoint {
        let point = imagePoint(for: event)
        return CGPoint(
            x: min(max(point.x, 0), state.imageSize.width),
            y: min(max(point.y, 0), state.imageSize.height)
        )
    }

    private var hitTolerance: CGFloat {
        4 / max(canvasLayout.scale, 0.0001)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        drawCheckerboard()

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let layout = canvasLayout
        let imageRect = CGRect(
            origin: layout.origin,
            size: CGSize(
                width: layout.imageSize.width * layout.scale,
                height: layout.imageSize.height * layout.scale
            )
        )

        context.saveGState()
        context.translateBy(x: imageRect.minX, y: imageRect.minY)
        context.scaleBy(x: layout.scale, y: layout.scale)

        // The view is flipped; flip again while drawing the bitmap so the image
        // is upright, then restore to the y-down annotation space.
        context.saveGState()
        context.translateBy(x: 0, y: layout.imageSize.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(state.image, in: CGRect(origin: .zero, size: layout.imageSize))
        context.restoreGState()

        AnnotationRenderer.draw(
            Self.annotationsToDraw(state.annotations, editingID: editingTextID),
            in: context,
            image: state.image,
            liveAnnotationID: currentAnnotationID
        )
        drawSelection(
            in: context,
            scale: layout.scale,
            backingScale: window?.backingScaleFactor ?? 1
        )

        if magnifier.isActive,
           let point = magnifier.cursor,
           point.x >= 0, point.y >= 0,
           point.x <= layout.imageSize.width,
           point.y <= layout.imageSize.height {
            AnnotationRenderer.drawMagnifierPreview(
                at: point,
                image: magnifier.image,
                in: context
            )
        }

        context.restoreGState()
    }

    private func drawCheckerboard() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let base = isDark
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
            : NSColor(white: 0.925, alpha: 1)
        let alternate = isDark
            ? NSColor(srgbRed: 0.149, green: 0.149, blue: 0.149, alpha: 1)
            : NSColor(white: 0.961, alpha: 1)

        base.setFill()
        bounds.fill()

        alternate.setFill()
        let square: CGFloat = 12
        var row = 0
        var y: CGFloat = 0
        while y < bounds.height {
            var column = 0
            var x: CGFloat = 0
            while x < bounds.width {
                if (row + column) % 2 == 1 {
                    NSRect(x: x, y: y, width: square, height: square).fill()
                }
                x += square
                column += 1
            }
            y += square
            row += 1
        }
    }

    /// The annotations the canvas draws: everything except the one being
    /// edited, whose committed bubble and glyphs would otherwise sit under the
    /// shrinking live field and its stale bounds.
    static func annotationsToDraw(_ annotations: [Annotation], editingID: UUID?) -> [Annotation] {
        guard let editingID else { return annotations }
        return annotations.filter { $0.id != editingID }
    }

    /// Whether the selection chrome belongs on screen. The annotation being
    /// edited is hidden from the canvas and its committed bounds are stale, so
    /// the outline and handles must hide with it; every other selection keeps
    /// its normal chrome.
    static func selectionVisible(selectedID: UUID?, editingID: UUID?) -> Bool {
        guard let selectedID else { return false }
        return selectedID != editingID
    }

    private func drawSelection(in context: CGContext, scale: CGFloat, backingScale: CGFloat) {
        guard Self.selectionVisible(
            selectedID: state.selectedAnnotationID,
            editingID: editingTextID
        ), let annotation = state.selectedAnnotation else {
            return
        }
        Self.drawSelection(for: annotation, in: context, scale: scale, backingScale: backingScale)
    }

    /// Draws the selection chrome for one annotation. Counters get no accent
    /// outline and no handles: the chrome is a small white rounded square on
    /// the click anchor. A magnifier gets one accent ring per circle instead of
    /// its union bounds, plus a handle for each of the 16 handle points.
    /// Exposed so a bitmap-context test can exercise the same path the canvas
    /// uses; the return value is the number of handles visited.
    @discardableResult
    static func drawSelection(
        for annotation: Annotation,
        in context: CGContext,
        scale: CGFloat,
        backingScale: CGFloat
    ) -> Int {
        if !drawsSelectionOutline(for: annotation.kind) {
            drawCounterAnchorMarker(
                anchor: annotation.counterAnchor,
                scale: scale,
                backingScale: backingScale,
                in: context
            )
            return 0
        }

        let bounds = annotation.bounds
        guard bounds.width > 0 || bounds.height > 0 else { return 0 }

        context.saveGState()
        let accent = NSColor.controlAccentColor
        let pixel = 1 / (scale * max(backingScale, 1))
        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(pixel)
        if annotation.kind == .magnifier, annotation.magnifierGeometry != nil {
            context.strokeEllipse(in: annotation.magnifierSourceRect)
            context.strokeEllipse(in: annotation.magnifierTargetRect)
        } else {
            context.stroke(bounds)
        }

        let handleSize = 7 / scale
        context.setFillColor(NSColor.white.cgColor)
        var drawnHandles = 0
        for handle in annotation.handlePoints {
            let rect = CGRect(
                x: handle.x - handleSize / 2,
                y: handle.y - handleSize / 2,
                width: handleSize,
                height: handleSize
            )
            context.fill(rect)
            context.stroke(rect)
            drawnHandles += 1
        }
        context.restoreGState()
        return drawnHandles
    }

    /// A white rounded square with a hairline accent border, centred on the
    /// counter's click anchor.
    static func drawCounterAnchorMarker(
        anchor: CGPoint,
        scale: CGFloat,
        backingScale: CGFloat,
        in context: CGContext
    ) {
        let rect = counterAnchorMarkerRect(anchor: anchor, scale: scale)
        let radius = rect.width * 0.3
        let path = CGPath(
            roundedRect: rect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
        context.saveGState()
        context.addPath(path)
        context.setFillColor(NSColor.white.cgColor)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1 / (scale * max(backingScale, 1)))
        context.strokePath()
        context.restoreGState()
    }

    /// Selection chrome for a counter: a small white rounded square centred on
    /// the pin's click anchor. `scale` is points per image pixel, so the marker
    /// keeps the same size on screen at any zoom.
    static func counterAnchorMarkerRect(anchor: CGPoint, scale: CGFloat) -> CGRect {
        let size = 9 / max(scale, 0.0001)
        return CGRect(
            x: anchor.x - size / 2,
            y: anchor.y - size / 2,
            width: size,
            height: size
        )
    }

    /// Counters draw their own anchor marker instead of the accent outline and
    /// resize handles every other kind gets.
    static func drawsSelectionOutline(for kind: AnnotationKind) -> Bool {
        kind != .counter
    }

    /// Cursor a hovered drawing tool maps to. `nil` means the pointer tool keeps
    /// its handle-aware cursor, which `mouseMoved` resolves itself.
    enum HoverCursor: Equatable {
        case arrow
        case crosshair
        case iBeam
        case resize(Int)

        @MainActor
        var nsCursor: NSCursor {
            switch self {
            case .arrow: return .arrow
            case .crosshair: return .crosshair
            case .iBeam: return .iBeam
            case .resize(let index): return CanvasView.cursor(forHandle: index)
            }
        }
    }

    /// A counter under a drawing tool gets selected, not drawn on, so the arrow
    /// wins over the tool's crosshair. Text keeps its I-beam and the pointer
    /// tool keeps its own behaviour.
    static func hoverCursor(for tool: EditorTool, overCounter: Bool) -> HoverCursor? {
        switch tool {
        case .pointer: return nil
        case .text: return .iBeam
        default: return overCounter ? .arrow : .crosshair
        }
    }

    /// True when a press with `tool` must pick up the counter under it instead
    /// of starting a new annotation. Text keeps re-edit/placement; the pointer
    /// tool already selects on its own path.
    static func selectsCounterBeforeDrawing(tool: EditorTool, counterHit: Bool) -> Bool {
        guard counterHit else { return false }
        return tool != .text && tool != .pointer
    }

    /// Cursor for the current hover. Drawing tools own the cursor over the
    /// canvas; the pointer tool falls back to the selected annotation's handle
    /// cursor. Re-resolving this from the last cursor position keeps the arrow
    /// from going stale after a delete or a tool switch.
    static func resolvedHoverCursor(
        for tool: EditorTool,
        overCounter: Bool,
        handleIndex: Int?
    ) -> HoverCursor {
        if let cursor = hoverCursor(for: tool, overCounter: overCounter) {
            return cursor
        }
        if let handleIndex {
            return .resize(handleIndex)
        }
        return .arrow
    }

    /// Re-derives the hovered pin, the live loupe and the cursor from the last
    /// cursor position. One source of truth for pointer moves and for state
    /// changes that happen without the mouse moving (refresh, delete, tool
    /// switch, window detach).
    private func refreshHoverState() {
        if let point = magnifier.cursor {
            hoveredCounterID = state.counterAnnotation(at: point, tolerance: hitTolerance)?.id
        } else {
            hoveredCounterID = nil
        }

        let wasActive = magnifier.isActive
        updateMagnifierPreview()
        if magnifier.isActive != wasActive {
            needsDisplay = true
        }

        guard let point = magnifier.cursor else { return }
        let selectedHandleIndex = state.selectedAnnotation.flatMap {
            handleIndex(at: point, of: $0)
        }
        Self.resolvedHoverCursor(
            for: state.tool,
            overCounter: hoveredCounterID != nil,
            handleIndex: selectedHandleIndex
        ).nsCursor.set()
    }

    /// The live loupe is only honest where a magnifier press would place a
    /// lens, so it stays hidden while the cursor is over a counter.
    private func updateMagnifierPreview() {
        guard let point = magnifier.cursor else {
            magnifier.isActive = false
            return
        }
        magnifier.isActive = state.tool == .magnifier
            && state.counterAnnotation(at: point, tolerance: hitTolerance) == nil
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        finishNudgeBurst()
        // A click outside an open inline editor commits it first; that click
        // must not also create or select something new.
        let wasEditingText = textOverlay.isEditing
        window?.makeFirstResponder(self)
        if wasEditingText {
            needsDisplay = true
            return
        }

        let point = clampedImagePoint(for: event)
        switch state.tool {
        case .pointer:
            if event.clickCount == 2,
               let text = state.textAnnotation(at: imagePoint(for: event), tolerance: hitTolerance) {
                beginTextEditing(text)
                return
            }
            pointerDown(at: imagePoint(for: event))
        case .text:
            // Re-edit an existing text annotation instead of stacking a new
            // empty one on top of it. The press switches to the pointer tool
            // once the field is presented, so the editing focus is kept and
            // Pointer behaviour (and its no-op option defaults) takes over.
            if let text = state.textAnnotation(
                at: imagePoint(for: event),
                tolerance: hitTolerance
            ) {
                beginTextEditing(text)
                state.tool = .pointer
                return
            }
            addTextAnnotation(at: point)
            state.tool = .pointer
            return
        default:
            // Every drawing tool picks up a counter under the press instead of
            // drawing or placing on top of it; the counter tool included, so a
            // click on an existing pin selects it rather than adding a new one.
            let hitPoint = imagePoint(for: event)
            if let counter = state.counterAnnotation(at: hitPoint, tolerance: hitTolerance),
               Self.selectsCounterBeforeDrawing(tool: state.tool, counterHit: true) {
                // Pick up this exact counter. `pointerDown` would first resize
                // a selected handle or grab the topmost annotation, which may
                // be a line or text stacked over the pin.
                beginMoving(counter, at: hitPoint)
                needsDisplay = true
                return
            }
            if state.tool == .counter {
                addCounterAnnotation(at: point)
                return
            }
            // Includes the magnifier: the live preview keeps following the
            // cursor while the placed lens is drawn like any rect tool.
            beginDrawing(at: point)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = clampedImagePoint(for: event)
        // The drag point is the current cursor position.
        magnifier.cursor = point
        switch dragMode {
        case .none:
            break
        case .moving:
            guard let originalAnnotation else { break }
            let delta = CGSize(
                width: point.x - dragOrigin.x,
                height: point.y - dragOrigin.y
            )
            state.update(originalAnnotation.moved(by: delta))
        case .movingMagnifierSource:
            guard let originalAnnotation else { break }
            let delta = CGSize(
                width: point.x - dragOrigin.x,
                height: point.y - dragOrigin.y
            )
            state.update(originalAnnotation.movedMagnifierSource(by: delta))
        case .movingMagnifierTarget:
            guard let originalAnnotation else { break }
            let delta = CGSize(
                width: point.x - dragOrigin.x,
                height: point.y - dragOrigin.y
            )
            state.update(originalAnnotation.movedMagnifierTarget(by: delta))
        case .resizing(let handle):
            guard let originalAnnotation else { break }
            state.update(originalAnnotation.resized(handleIndex: handle, to: point))
        case .drawing:
            updateDrawing(
                at: point,
                shift: event.modifierFlags.contains(.shift),
                option: event.modifierFlags.contains(.option)
            )
        }
        // Resolve hover after the annotation moved, so a counter under the
        // pointer keeps the loupe hidden for the whole drag.
        refreshHoverState()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        var placedKind: AnnotationKind?
        if case .drawing = dragMode {
            placedKind = finalizeDrawing()
        }
        dragMode = .none
        originalAnnotation = nil
        currentAnnotationID = nil
        // An open inline text editor owns its gesture until it commits or
        // cancels; closing it here would drop the commit's undo snapshot.
        if Self.shouldEndGestureOnMouseUp(editingTextID: editingTextID) {
            state.endGesture()
        }
        if placedKind == .magnifier {
            // Like the text tool, placing a magnifier hands over to the
            // pointer so a second press selects or moves the new lens instead
            // of adding another. Re-derive the hover now: the live preview is
            // hidden and the cursor must follow the pointer tool.
            state.tool = .pointer
            refreshHoverState()
            window?.invalidateCursorRects(for: self)
        }
        needsDisplay = true
    }

    /// Drawing and move gestures end on mouse-up, but an inline text gesture
    /// must survive the click that opened the editor.
    static func shouldEndGestureOnMouseUp(editingTextID: UUID?) -> Bool {
        editingTextID == nil
    }

    override func mouseMoved(with event: NSEvent) {
        magnifier.cursor = imagePoint(for: event)
        refreshHoverState()
        if state.tool == .magnifier {
            // The lens follows the cursor, so repaint on every move.
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        magnifier.cursor = nil
        refreshHoverState()
    }

    private func pointerDown(at point: CGPoint) {
        if let selected = state.selectedAnnotation,
           let index = handleIndex(at: point, of: selected) {
            state.beginGesture()
            originalAnnotation = selected
            dragMode = .resizing(index)
            return
        }

        if let hit = state.annotations.reversed().first(where: { $0.hitTest(point, tolerance: hitTolerance) }) {
            if hit.kind == .magnifier {
                beginMovingMagnifier(hit, at: point)
            } else {
                beginMoving(hit, at: point)
            }
        } else {
            state.selectedAnnotationID = nil
            dragMode = .none
        }
    }

    /// Which part of a two-circle magnifier a body press grabs. The target is
    /// tested first because it draws on top where the circles overlap; a press
    /// on either rim within `tolerance` (the canvas hit slop) grabs that
    /// circle, and anything else moves the pair.
    enum MagnifierDragTarget: Equatable {
        case both
        case source
        case target
    }

    static func magnifierDragTarget(
        at point: CGPoint,
        in annotation: Annotation,
        tolerance: CGFloat = 0
    ) -> MagnifierDragTarget {
        guard let geometry = annotation.magnifierGeometry else { return .both }
        let targetDistance = hypot(
            point.x - geometry.targetCenter.x,
            point.y - geometry.targetCenter.y
        )
        if targetDistance <= geometry.targetRadius + tolerance {
            return .target
        }
        let sourceDistance = hypot(
            point.x - geometry.sourceCenter.x,
            point.y - geometry.sourceCenter.y
        )
        if sourceDistance <= geometry.sourceRadius + tolerance {
            return .source
        }
        return .both
    }

    /// Starts moving the part of a magnifier under the press: the target, the
    /// source, or both circles together.
    private func beginMovingMagnifier(_ annotation: Annotation, at point: CGPoint) {
        state.selectedAnnotationID = annotation.id
        state.beginGesture()
        originalAnnotation = annotation
        dragOrigin = point
        switch Self.magnifierDragTarget(at: point, in: annotation, tolerance: hitTolerance) {
        case .both:
            dragMode = .moving
        case .source:
            dragMode = .movingMagnifierSource
        case .target:
            dragMode = .movingMagnifierTarget
        }
    }

    /// Starts a move on `annotation` exactly, without considering handles or
    /// annotations stacked above it.
    private func beginMoving(_ annotation: Annotation, at point: CGPoint) {
        state.selectedAnnotationID = annotation.id
        state.beginGesture()
        originalAnnotation = annotation
        dragOrigin = point
        dragMode = .moving
    }

    private func handleIndex(at point: CGPoint, of annotation: Annotation) -> Int? {
        let tolerance = hitTolerance
        for (index, handle) in annotation.handlePoints.enumerated()
        where hypot(point.x - handle.x, point.y - handle.y) <= tolerance {
            return index
        }
        return nil
    }

    // MARK: - Drawing gestures

    private func beginDrawing(at point: CGPoint) {
        guard let kind = state.tool.annotationKind else { return }
        let annotation = state.makeAnnotation(kind: kind, at: point)
        state.beginGesture()
        state.add(annotation)
        currentAnnotationID = annotation.id
        dragOrigin = point
        dragMode = .drawing
    }

    private func updateDrawing(at point: CGPoint, shift: Bool, option: Bool) {
        guard let id = currentAnnotationID,
              let annotation = state.annotations.first(where: { $0.id == id }) else {
            return
        }
        var updated = annotation

        if annotation.kind == .highlighter {
            guard Self.shouldAppendHighlighterPoint(last: annotation.points.last, next: point)
            else { return }
            updated.points.append(point)
        } else if annotation.kind == .magnifier {
            // The drag rect defines the source circle: the midpoint is its
            // centre and the shortest side its diameter. A sub-4 px drag keeps
            // the default 160 px source centred on the press point. The target
            // is rebuilt so it stays at 2x and clamped inside the image.
            let rect = Annotation.rect(from: dragOrigin, to: point)
            if Self.shouldUseDefaultMagnifierRect(for: rect) {
                updated.magnifierGeometry = Annotation.defaultMagnifierGeometry(
                    sourceCenter: dragOrigin,
                    imageSize: state.imageSize
                )
            } else {
                updated.magnifierGeometry = Annotation.defaultMagnifierGeometry(
                    sourceCenter: CGPoint(x: rect.midX, y: rect.midY),
                    sourceDiameter: min(rect.width, rect.height),
                    imageSize: state.imageSize
                )
            }
            updated.points = []
        } else {
            var end = point
            if shift {
                end = annotation.usesSquareConstraint
                    ? Annotation.squared(point, from: dragOrigin)
                    : Annotation.snapped(point, from: dragOrigin)
            }
            if option, annotation.kind == .rectangle || annotation.kind == .spotlight {
                updated.points = [Annotation.centeredPoint(for: end, around: dragOrigin), end]
            } else {
                updated.points = [dragOrigin, end]
            }
        }

        state.update(updated)
    }

    /// Uses the shortest side so a 200×2 drag cannot leave an invisible 2 px
    /// circle; the fallback is the default 160 px lens.
    static func shouldUseDefaultMagnifierRect(for bounds: CGRect) -> Bool {
        min(bounds.width, bounds.height) < 4
    }

    /// Minimum spacing, in image pixels, between captured highlighter points.
    /// Four-pass smoothing expands each input point 16×, so decimating the raw
    /// input keeps long gestures within the frame budget; bounds and hit
    /// testing still use the raw points.
    static let highlighterMinimumPointSpacing: CGFloat = 2

    /// Whether a captured highlighter point is far enough from the last one to
    /// be kept. The first point is always kept.
    static func shouldAppendHighlighterPoint(last: CGPoint?, next: CGPoint) -> Bool {
        guard let last else { return true }
        return hypot(next.x - last.x, next.y - last.y) >= highlighterMinimumPointSpacing
    }

    /// Finalizes the in-progress drawing. Returns the kind of the annotation
    /// that was kept, or nil when it was discarded (highlighter left as a dot,
    /// empty bounds). Callers use the kind to hand over to the pointer tool
    /// after a placed magnifier.
    @discardableResult
    private func finalizeDrawing() -> AnnotationKind? {
        guard let id = currentAnnotationID,
              let annotation = state.annotations.first(where: { $0.id == id }) else {
            return nil
        }
        let bounds = annotation.bounds
        if annotation.kind == .highlighter {
            if annotation.points.count < 2 {
                state.remove(id: id)
                return nil
            }
        } else if bounds.width < 1 && bounds.height < 1 {
            state.remove(id: id)
            return nil
        }
        return annotation.kind
    }

    // MARK: - Text and counter

    private func addTextAnnotation(at point: CGPoint) {
        let annotation = state.makeAnnotation(kind: .text, at: point)
        state.beginGesture()
        state.add(annotation)
        editingTextID = annotation.id
        editingTextIsNew = true
        editingTextOriginal = ""
        presentTextEditor(for: annotation)
    }

    /// Re-opens inline editing for an existing text annotation (double-click).
    private func beginTextEditing(_ annotation: Annotation) {
        state.beginGesture()
        state.selectedAnnotationID = annotation.id
        editingTextID = annotation.id
        editingTextIsNew = false
        editingTextOriginal = annotation.text
        presentTextEditor(for: annotation)
    }

    struct InlineTextStyle {
        let font: NSFont
        let padding: CGSize
        let cornerRadius: CGFloat
        let tailHalfBase: CGFloat
        let tailHeight: CGFloat
    }

    /// Live editor style for `annotation` at `scale` points per image pixel.
    /// The font keeps its 9 pt floor, and padding, corner radius and tail use
    /// the same clamped `liveScale` rather than the raw scale, so the bubble
    /// stays consistent around the enlarged glyphs instead of hugging them.
    ///
    /// At extreme zoom (a 6K image fitted to ~1000 pt maps 48 px to ~8 pt) the
    /// floored field is larger than the committed bubble; committing snaps the
    /// bubble back to the true scaled size. That shrink on commit is the
    /// documented limitation of the 9 pt floor.
    static func inlineTextStyle(for annotation: Annotation, scale: CGFloat) -> InlineTextStyle {
        let fontSize = max(annotation.fontSize, 0.0001)
        let liveScale = max(fontSize * scale, 9) / fontSize
        let tail = annotation.textTailMetrics(scaledBy: liveScale)
        return InlineTextStyle(
            font: NSFont.systemFont(ofSize: fontSize * liveScale),
            padding: annotation.textBubblePadding(scaledBy: liveScale),
            cornerRadius: annotation.textBubbleCornerRadius(scaledBy: liveScale),
            tailHalfBase: tail.halfBase,
            tailHeight: tail.height
        )
    }

    private func presentTextEditor(for annotation: Annotation) {
        state.isInlineTextEditing = true
        let layout = canvasLayout
        let scale = max(layout.scale, 0.0001)
        let style = Self.inlineTextStyle(for: annotation, scale: scale)
        let centre = Self.viewPoint(
            forImagePoint: annotation.points.first ?? .zero,
            scale: scale,
            origin: layout.origin
        )
        textOverlay.begin(
            at: centre,
            in: self,
            text: annotation.text,
            font: style.font,
            textColor: .white,
            background: annotation.color,
            padding: style.padding,
            cornerRadius: style.cornerRadius,
            tailHalfBase: style.tailHalfBase,
            tailHeight: style.tailHeight,
            onCommit: { [weak self] text in
                self?.finishTextEditing(commit: text)
            },
            onCancel: { [weak self] in
                self?.finishTextEditing(commit: nil)
            }
        )
        inlineEditorAnchor = InlineEditorAnchor(
            centre: centre,
            scale: scale,
            fontSize: annotation.fontSize
        )
        needsDisplay = true
    }

    /// Keeps the open field in step with the selected text's font size and
    /// colour; the commit path is unchanged.
    private func syncInlineTextEditorStyle() {
        guard state.isInlineTextEditing,
              let id = editingTextID,
              let annotation = state.annotations.first(where: { $0.id == id }) else {
            return
        }
        let style = Self.inlineTextStyle(
            for: annotation,
            scale: max(canvasLayout.scale, 0.0001)
        )
        textOverlay.update(
            font: style.font,
            textColor: .white,
            background: annotation.color,
            padding: style.padding,
            cornerRadius: style.cornerRadius,
            tailHalfBase: style.tailHalfBase,
            tailHeight: style.tailHeight
        )
    }

    /// Re-derives the live field's view anchor from its image point and the
    /// current fit, then re-centres, re-scales and re-homes the open field.
    /// Runs on canvas/window size changes; the stored anchor makes an
    /// unchanged layout a no-op, so it cannot recurse.
    private func repositionInlineTextEditorIfNeeded() {
        guard let id = editingTextID,
              textOverlay.isEditing,
              let annotation = state.annotations.first(where: { $0.id == id }) else {
            return
        }
        let layout = canvasLayout
        let scale = max(layout.scale, 0.0001)
        let centre = Self.viewPoint(
            forImagePoint: annotation.points.first ?? .zero,
            scale: scale,
            origin: layout.origin
        )
        let anchor = InlineEditorAnchor(
            centre: centre,
            scale: scale,
            fontSize: annotation.fontSize
        )
        guard anchor != inlineEditorAnchor else { return }

        let style = Self.inlineTextStyle(for: annotation, scale: scale)
        textOverlay.reposition(
            center: centre,
            font: style.font,
            padding: style.padding,
            cornerRadius: style.cornerRadius,
            tailHalfBase: style.tailHalfBase,
            tailHeight: style.tailHeight
        )
        inlineEditorAnchor = anchor
        needsDisplay = true
    }

    /// One undo step per commit. Cancelling a new, empty annotation removes it;
    /// cancelling an existing one restores its original text.
    private func finishTextEditing(commit text: String?) {
        guard let id = editingTextID else { return }
        let isNew = editingTextIsNew
        let original = editingTextOriginal
        editingTextID = nil
        editingTextIsNew = false
        editingTextOriginal = ""
        inlineEditorAnchor = nil
        state.isInlineTextEditing = false
        state.finishTextEditing(id: id, commit: text, isNew: isNew, original: original)
        state.endGesture()
        needsDisplay = true
    }

    private func addCounterAnnotation(at point: CGPoint) {
        let annotation = state.makeAnnotation(kind: .counter, at: point)
        state.beginGesture()
        state.add(annotation)
        state.endGesture()
        needsDisplay = true
    }

    // MARK: - Keyboard

    /// An editing or export shortcut resolved without side effects. `pass`
    /// keeps the event on its existing path (undo, delete, nudges, tool
    /// letters, or the inline text field).
    enum EditorCommand: Equatable {
        case copy
        case save
        case deselect
        case pass
    }

    /// Arrow keys only nudge a selected annotation. With nothing selected they
    /// belong to whatever control has focus (a slider, for example), so the
    /// canvas must let them through instead of swallowing them.
    static func isNudgeKey(_ keyCode: UInt16, hasSelection: Bool) -> Bool {
        guard hasSelection else { return false }
        return (123...126).contains(keyCode)
    }

    /// Esc deselects a selected annotation without copying, copies the image
    /// when idle with nothing selected, and cancels inline text while editing;
    /// ⌘C copies the image when idle and stays with the field while editing; ⌘S
    /// saves in both states (the caller commits the field first). Every other
    /// key passes.
    static func editorCommand(
        keyCode: UInt16,
        characters: String?,
        modifiers: NSEvent.ModifierFlags,
        isEditingText: Bool,
        hasSelection: Bool
    ) -> EditorCommand {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let blocked = flags.intersection([.option, .control]).isEmpty
        let plain = !command && blocked
        let commandOnly = command && !shift && blocked
        let key = characters?.lowercased()

        if keyCode == 53, plain {
            if isEditingText { return .pass }
            return hasSelection ? .deselect : .copy
        }
        if commandOnly, key == "c" {
            return isEditingText ? .pass : .copy
        }
        if commandOnly, key == "s" {
            return .save
        }
        return .pass
    }

    override func keyDown(with event: NSEvent) {
        if handleKeyDown(event) {
            return
        }
        super.keyDown(with: event)
    }

    /// Shared by the canvas's own `keyDown` and the window-scoped monitor, so
    /// shortcuts still work when the colour well, slider or a button has focus.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers?.lowercased()

        // Export shortcuts win over the editing shortcuts, but the decision
        // already defers to the inline field for Esc and ⌘C.
        switch Self.editorCommand(
            keyCode: event.keyCode,
            characters: characters,
            modifiers: modifiers,
            isEditingText: textOverlay.isEditing,
            hasSelection: state.selectedAnnotation != nil
        ) {
        case .copy:
            onCopy?()
            return true
        case .save:
            if textOverlay.isEditing {
                // Commits the field synchronously through
                // controlTextDidEndEditing before the export renders.
                window?.makeFirstResponder(self)
            }
            onSave?()
            return true
        case .deselect:
            finishNudgeBurst()
            state.selectedAnnotationID = nil
            refreshHoverState()
            needsDisplay = true
            return true
        case .pass:
            break
        }

        let command = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
        let blocked = modifiers.intersection([.option, .control]).isEmpty
        let commandOnly = command && !shift && blocked
        let commandShift = command && shift && blocked
        let plain = !command && blocked

        if commandOnly, characters == "z" {
            finishNudgeBurst()
            state.undo()
            needsDisplay = true
            return true
        }
        if commandShift, characters == "z" {
            finishNudgeBurst()
            state.redo()
            needsDisplay = true
            return true
        }

        guard plain else { return false }

        switch event.keyCode {
        case 51, 117:
            finishNudgeBurst()
            state.deleteSelected()
            // The selected handle may have vanished under a stationary cursor.
            refreshHoverState()
            needsDisplay = true
            return true
        default:
            break
        }

        if Self.isNudgeKey(event.keyCode, hasSelection: state.selectedAnnotation != nil) {
            switch event.keyCode {
            case 123:
                nudge(dx: -1, dy: 0, shift: shift, isRepeat: event.isARepeat)
            case 124:
                nudge(dx: 1, dy: 0, shift: shift, isRepeat: event.isARepeat)
            case 125:
                nudge(dx: 0, dy: 1, shift: shift, isRepeat: event.isARepeat)
            default:
                nudge(dx: 0, dy: -1, shift: shift, isRepeat: event.isARepeat)
            }
            needsDisplay = true
            return true
        }

        finishNudgeBurst()
        switch characters {
        case "v": state.tool = .pointer
        case "a": state.tool = .arrow
        case "l": state.tool = .line
        case "r": state.tool = .rectangle
        case "h": state.tool = .highlighter
        case "t": state.tool = .text
        case "n": state.tool = .counter
        case "m": state.tool = .ruler
        case "b": state.tool = .blur
        case "e": state.tool = .erase
        case "s": state.tool = .spotlight
        case "z": state.tool = .zoom
        case "g": state.tool = .magnifier
        default: return false
        }
        refreshHoverState()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        return true
    }

    // MARK: - Key monitor

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let box = KeyEventBox(event: event)
            let handled = MainActor.assumeIsolated {
                self.handleMonitoredKeyDown(box.event) == nil
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    /// Local monitors see every key event in the app. Only act for this
    /// canvas's key window, and never while a text editor is first responder
    /// (Task 5's inline text relies on that) - except ⌘S, which must commit the
    /// inline field and save.
    private func handleMonitoredKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window, window.isKeyWindow else { return event }
        if window.firstResponder is NSTextView || window.firstResponder is NSText {
            if textOverlay.isEditing,
               Self.editorCommand(
                   keyCode: event.keyCode,
                   characters: event.charactersIgnoringModifiers,
                   modifiers: event.modifierFlags,
                   isEditingText: true,
                   hasSelection: state.selectedAnnotation != nil
               ) == .save {
                return handleKeyDown(event) ? nil : event
            }
            return event
        }
        return handleKeyDown(event) ? nil : event
    }

    /// Ends an arrow-key nudge burst before another gesture starts, so gestures
    /// never nest.
    private func finishNudgeBurst() {
        guard nudgeGestureActive else { return }
        nudgeEndWorkItem?.cancel()
        nudgeEndWorkItem = nil
        nudgeGestureActive = false
        nudgeBurst.reset()
        state.endGesture()
    }

    private func nudge(dx: CGFloat, dy: CGFloat, shift: Bool, isRepeat: Bool) {
        guard state.selectedAnnotation != nil else { return }

        let repeatCount = nudgeBurst.advance(dx: dx, dy: dy, isRepeat: isRepeat)
        if !nudgeGestureActive || !state.isGestureActive {
            nudgeGestureActive = true
            state.beginGesture()
        }
        let step = NudgeAcceleration.step(repeatCount: repeatCount, shift: shift)
        state.nudgeSelected(by: CGSize(width: dx * step, height: dy * step))

        nudgeEndWorkItem?.cancel()
        let deadline = max(0.6, NSEvent.keyRepeatDelay + 0.25)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.state.endGesture()
                self.nudgeGestureActive = false
                self.nudgeBurst.reset()
                self.nudgeEndWorkItem = nil
            }
        }
        nudgeEndWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline, execute: work)
    }

    // MARK: - Cursors

    override func resetCursorRects() {
        let cursor: NSCursor
        switch state.tool {
        case .pointer: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    /// Resize position for a handle index, normalised to the 8 positions of one
    /// circle so the magnifier's target handles (8-15) map like the source's
    /// (0-7).
    static func resizePosition(forHandle index: Int) -> NSCursor.FrameResizePosition {
        switch ((index % 8) + 8) % 8 {
        case 0: return .topLeft
        case 1: return .top
        case 2: return .topRight
        case 3: return .right
        case 4: return .bottomRight
        case 5: return .bottom
        case 6: return .bottomLeft
        default: return .left
        }
    }

    private static func cursor(forHandle index: Int) -> NSCursor {
        NSCursor.frameResize(position: resizePosition(forHandle: index), directions: .all)
    }
}
