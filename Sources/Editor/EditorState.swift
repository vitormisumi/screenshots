import AppKit
import Observation

/// Observable editor model: the base image, annotations in image pixels,
/// selection, tool options, and a 100-step undo history.
@MainActor
@Observable
final class EditorState {
    static let defaultStrokeColor = NSColor(srgbRed: 1, green: 0.231, blue: 0.188, alpha: 1)
    static let highlighterColor = NSColor(srgbRed: 1, green: 0.839, blue: 0.039, alpha: 1)
    static let highlighterOpacity: CGFloat = 0.35
    static let undoLimit = 100
    static let standardStrokeWidthRange: ClosedRange<CGFloat> = 1...40
    static let highlighterWidthRange: ClosedRange<CGFloat> = 8...192

    let image: CGImage

    var annotations: [Annotation] = []
    var selectedAnnotationID: UUID? {
        didSet {
            guard oldValue != selectedAnnotationID else { return }
            // Colour and width stay as the user set them; only the matching
            // type-specific option mirrors the selected annotation.
            pendingStyleSnapshot = false
            syncOptionsFromSelection()
        }
    }

    /// Called after annotation-only style edits so the AppKit canvas repaints
    /// without making SwiftUI re-render on every colour/slider event.
    @ObservationIgnored var onAnnotationsChanged: (() -> Void)?

    /// True while an inline text field is open. Style edits must not close the
    /// text gesture, or the later commit would lose its undo snapshot.
    @ObservationIgnored var isInlineTextEditing = false

    /// Called when a style edit lands while inline text is open so the field
    /// can adopt the new font size or colour without changing commit behaviour.
    @ObservationIgnored var onInlineTextStyleChanged: (() -> Void)?

    var tool: EditorTool = .pointer {
        didSet {
            // Re-clicking the current tool must not wipe custom options.
            guard oldValue != tool else { return }
            applyToolDefaults()
        }
    }
    /// A user-chosen colour survives tool switches; tool defaults only apply
    /// while no custom colour exists.
    var color: NSColor {
        didSet {
            guard !isApplyingToolDefaults else { return }
            hasCustomColor = true
            applyColorToSelection()
        }
    }
    /// A user-chosen thickness survives tool switches and selection changes;
    /// tool defaults only apply while no custom width exists.
    var width: CGFloat = 4 {
        didSet {
            guard !isApplyingToolDefaults else { return }
            hasCustomWidth = true
            applyWidthToSelection()
        }
    }

    /// Tool option values. New annotations clamp them to the documented ranges,
    /// so the model stays valid even if a control misbehaves. Changing one
    /// applies to the selected annotation of the matching kind and stays
    /// undo-neutral; selection sync writes the option back without reapplying.
    var textSize: CGFloat = 48 {
        didSet {
            guard !isSyncingOptions else { return }
            applyTextSizeToSelection()
        }
    }
    var counterSize: CGFloat = 48 {
        didSet {
            guard !isSyncingOptions else { return }
            applyCounterSizeToSelection()
        }
    }
    var blurRadius: CGFloat = 12 {
        didSet {
            guard !isSyncingOptions else { return }
            applyBlurRadiusToSelection()
        }
    }
    var zoomFactor: CGFloat = 2 {
        didSet {
            guard !isSyncingOptions else { return }
            applyZoomFactorToSelection()
        }
    }
    var spotlightShape: SpotlightShape = .ellipse {
        didSet {
            guard !isSyncingOptions else { return }
            applySpotlightShapeToSelection()
        }
    }

    @ObservationIgnored private var undoStack: [[Annotation]] = []
    @ObservationIgnored private var redoStack: [[Annotation]] = []
    @ObservationIgnored private var gestureSnapshot: [Annotation]?
    @ObservationIgnored private var isApplyingToolDefaults = false
    @ObservationIgnored private var hasCustomColor = false
    @ObservationIgnored private var hasCustomWidth = false
    @ObservationIgnored private var pendingStyleSnapshot = false
    @ObservationIgnored private var isSyncingOptions = false

    init(image: CGImage, annotations: [Annotation] = []) {
        self.image = image
        self.annotations = annotations
        self.color = Self.defaultStrokeColor
    }

    var imageSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var selectedAnnotation: Annotation? {
        guard let selectedAnnotationID else { return nil }
        return annotations.first { $0.id == selectedAnnotationID }
    }

    /// The stroke-width slider range for the current context. A selected
    /// annotation's kind wins over the active tool, so a selected highlighter
    /// can be restyled up to 192 px while a selected arrow keeps the standard
    /// 1...40 cap even under the highlighter tool. With no selection the
    /// active tool decides.
    var widthRange: ClosedRange<CGFloat> {
        if let selected = selectedAnnotation {
            return selected.kind == .highlighter
                ? Self.highlighterWidthRange
                : Self.standardStrokeWidthRange
        }
        return tool == .highlighter ? Self.highlighterWidthRange : Self.standardStrokeWidthRange
    }

    /// The magnification encoded by the selected two-circle magnifier, or the
    /// default factor when the selection is not a magnifier with geometry.
    var magnifierFactor: CGFloat {
        guard let annotation = selectedAnnotation,
              annotation.kind == .magnifier,
              annotation.magnifierGeometry != nil else {
            return Annotation.defaultMagnifierFactor
        }
        return annotation.magnificationFactor
    }

    // MARK: - Geometry

    /// Fit scale in points per image pixel, never upscaling past 1:1 device
    /// pixels.
    func fitScale(for viewSize: CGSize, backingScale: CGFloat = 1) -> CGFloat {
        guard image.width > 0, image.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return 1
        }
        let widthScale = viewSize.width / CGFloat(image.width)
        let heightScale = viewSize.height / CGFloat(image.height)
        let maximum = 1 / max(backingScale, 1)
        return min(widthScale, heightScale, maximum)
    }

    // MARK: - Annotations

    func makeAnnotation(kind: AnnotationKind, at point: CGPoint) -> Annotation {
        switch kind {
        case .highlighter:
            return Annotation(
                kind: kind,
                points: [point],
                color: color,
                lineWidth: clampedWidth(width, to: Self.highlighterWidthRange),
                opacity: Self.highlighterOpacity
            )
        case .text:
            return Annotation(
                kind: .text,
                points: [point],
                color: color,
                fontSize: min(max(textSize, 12), 240)
            )
        case .counter:
            return Annotation(
                kind: .counter,
                points: [point],
                color: color,
                fontSize: min(max(counterSize, 24), 96),
                number: nextCounterNumber()
            )
        case .ruler:
            return Annotation(
                kind: .ruler,
                points: [point, point],
                color: color,
                lineWidth: width
            )
        case .blur:
            return Annotation(
                kind: .blur,
                points: [point, point],
                blurRadius: min(max(blurRadius, 4), 40)
            )
        case .erase:
            return Annotation(
                kind: .erase,
                points: [point, point],
                color: color
            )
        case .spotlight:
            return Annotation(
                kind: .spotlight,
                points: [point, point],
                spotlightShape: spotlightShape
            )
        case .zoom:
            return Annotation(
                kind: .zoom,
                points: [point, point],
                color: color,
                zoomFactor: min(max(zoomFactor, 1.5), 4)
            )
        case .magnifier:
            return Annotation(
                kind: .magnifier,
                color: color,
                magnifierGeometry: Annotation.defaultMagnifierGeometry(
                    sourceCenter: point,
                    imageSize: imageSize
                )
            )
        default:
            return Annotation(
                kind: kind,
                points: [point, point],
                color: color,
                lineWidth: width
            )
        }
    }

    /// Finishes an inline text edit. `commit == nil` cancels: a new annotation
    /// is removed, an existing one gets `original` back. An empty or
    /// whitespace-only commit removes the annotation. Returns whether text was
    /// kept. The surrounding gesture (`beginGesture`/`endGesture`) still owns
    /// the undo entry, so cancel branches record nothing.
    @discardableResult
    func finishTextEditing(
        id: UUID,
        commit text: String?,
        isNew: Bool,
        original: String
    ) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else {
            return false
        }
        if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                remove(id: id)
                return false
            }
            annotations[index].text = trimmed
            return true
        }
        if isNew {
            remove(id: id)
            return false
        }
        annotations[index].text = original
        return false
    }

    /// Topmost text annotation under `point`, used by the text tool and the
    /// pointer tool's double-click re-edit.
    func textAnnotation(at point: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.reversed().first {
            $0.kind == .text && $0.hitTest(point, tolerance: tolerance)
        }
    }

    /// Topmost counter under `point`, used to route drawing tools to selection
    /// instead of drawing or placing on top of a pin.
    func counterAnnotation(at point: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.reversed().first {
            $0.kind == .counter && $0.hitTest(point, tolerance: tolerance)
        }
    }

    /// The next counter number, derived at creation time from the counters
    /// currently in `annotations`: one past the highest remaining number, or 1
    /// when none remain. Deleting or undoing a counter therefore makes its
    /// number available again.
    private func nextCounterNumber() -> Int {
        let existing = annotations
            .filter { $0.kind == .counter }
            .map(\.number)
            .max() ?? 0
        return existing + 1
    }

    func add(_ annotation: Annotation) {
        annotations.append(annotation)
        selectedAnnotationID = annotation.id
    }

    func update(_ annotation: Annotation) {
        guard let index = annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
        annotations[index] = annotation
    }

    func remove(id: UUID) {
        annotations.removeAll { $0.id == id }
        if selectedAnnotationID == id {
            selectedAnnotationID = nil
        }
    }

    func deleteSelected() {
        guard let id = selectedAnnotationID else { return }
        pushUndoSnapshot()
        remove(id: id)
    }

    func nudgeSelected(by delta: CGSize) {
        guard let id = selectedAnnotationID,
              let index = annotations.firstIndex(where: { $0.id == id }) else {
            return
        }
        annotations[index] = annotations[index].moved(by: delta)
    }

    // MARK: - Undo

    /// Starts a gesture. Continuous drags snapshot once, on mouse-down.
    func beginGesture() {
        guard gestureSnapshot == nil else { return }
        gestureSnapshot = annotations
        pendingStyleSnapshot = false
    }

    /// Ends a gesture and records one undo step if anything changed. Returns
    /// whether a snapshot was actually pushed.
    @discardableResult
    func endGesture() -> Bool {
        guard let snapshot = gestureSnapshot else { return false }
        gestureSnapshot = nil
        guard snapshot != annotations else { return false }
        pushUndoSnapshot(snapshot)
        return true
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        pendingStyleSnapshot = false
        redoStack.append(annotations)
        annotations = snapshot
        pruneSelection()
        syncOptionsFromSelection()
    }

    func redo() {
        guard let snapshot = redoStack.popLast() else { return }
        pendingStyleSnapshot = false
        undoStack.append(annotations)
        if undoStack.count > Self.undoLimit {
            undoStack.removeFirst(undoStack.count - Self.undoLimit)
        }
        annotations = snapshot
        pruneSelection()
        syncOptionsFromSelection()
    }

    private func pushUndoSnapshot(_ snapshot: [Annotation]? = nil) {
        undoStack.append(snapshot ?? annotations)
        if undoStack.count > Self.undoLimit {
            undoStack.removeFirst(undoStack.count - Self.undoLimit)
        }
        redoStack.removeAll()
    }

    private func pruneSelection() {
        guard let selectedAnnotationID else { return }
        if !annotations.contains(where: { $0.id == selectedAnnotationID }) {
            self.selectedAnnotationID = nil
        }
    }

    // MARK: - Rendering

    /// Flattens the base image and annotations at native pixel size.
    func render() -> CGImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }

        let imageRect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: imageRect)

        context.saveGState()
        // Annotations use a top-left origin with y down; flip the export
        // context so the same renderer works here and on the canvas.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(annotations, in: context, image: image)
        context.restoreGState()

        return context.makeImage() ?? image
    }

    // MARK: - Tool defaults

    var isGestureActive: Bool { gestureSnapshot != nil }

    // MARK: - Option context

    /// Mirrors the selected annotation's type-specific option so the option bar
    /// shows its actual value. Colour and width intentionally stay global.
    private func syncOptionsFromSelection() {
        guard let annotation = selectedAnnotation else { return }
        isSyncingOptions = true
        defer { isSyncingOptions = false }

        switch annotation.kind {
        case .text:
            textSize = annotation.fontSize
        case .counter:
            counterSize = annotation.fontSize
        case .blur:
            blurRadius = annotation.blurRadius
        case .zoom:
            zoomFactor = annotation.zoomFactor
        case .spotlight:
            spotlightShape = annotation.spotlightShape
        default:
            break
        }
    }

    /// Applies a type-specific option edit to the selected annotation. Like
    /// colour and width it is undo-neutral and repaints the canvas directly.
    private func applyOptionToSelection(_ update: (inout Annotation) -> Void) {
        guard let id = selectedAnnotationID,
              let index = annotations.firstIndex(where: { $0.id == id }) else {
            return
        }
        if !isInlineTextEditing {
            closeOpenGestureForStyleEdit()
        }
        update(&annotations[index])
        if pendingStyleSnapshot,
           let snapshotIndex = undoStack.last?.firstIndex(where: { $0.id == id }) {
            update(&undoStack[undoStack.count - 1][snapshotIndex])
        }
        onAnnotationsChanged?()
    }

    private func applyTextSizeToSelection() {
        guard selectedAnnotation?.kind == .text else { return }
        let size = min(max(textSize, 12), 240)
        applyOptionToSelection { $0.fontSize = size }
        if isInlineTextEditing {
            onInlineTextStyleChanged?()
        }
    }

    private func applyCounterSizeToSelection() {
        guard selectedAnnotation?.kind == .counter else { return }
        let size = min(max(counterSize, 24), 96)
        applyOptionToSelection { $0.fontSize = size }
    }

    private func applyBlurRadiusToSelection() {
        guard selectedAnnotation?.kind == .blur else { return }
        let radius = min(max(blurRadius, 4), 40)
        applyOptionToSelection { $0.blurRadius = radius }
    }

    private func applyZoomFactorToSelection() {
        guard selectedAnnotation?.kind == .zoom else { return }
        let factor = min(max(zoomFactor, 1.5), 4)
        applyOptionToSelection { $0.zoomFactor = factor }
    }

    private func applySpotlightShapeToSelection() {
        guard selectedAnnotation?.kind == .spotlight else { return }
        applyOptionToSelection { $0.spotlightShape = spotlightShape }
    }

    /// Colour changes apply only to the selected annotation's colour; width is
    /// left alone. Style edits stay out of undo: a colour-panel or slider drag
    /// would otherwise flood the history.
    private func applyColorToSelection() {
        guard let id = selectedAnnotationID,
              let index = annotations.firstIndex(where: { $0.id == id }) else {
            return
        }
        if !isInlineTextEditing {
            closeOpenGestureForStyleEdit()
        }
        annotations[index].color = color
        if pendingStyleSnapshot,
           let snapshotIndex = undoStack.last?.firstIndex(where: { $0.id == id }) {
            undoStack[undoStack.count - 1][snapshotIndex].color = color
        }
        onAnnotationsChanged?()
        if isInlineTextEditing {
            onInlineTextStyleChanged?()
        }
    }

    /// Width changes apply only to the selected annotation's width.
    private func applyWidthToSelection() {
        guard let id = selectedAnnotationID,
              let index = annotations.firstIndex(where: { $0.id == id }) else {
            return
        }
        if !isInlineTextEditing {
            closeOpenGestureForStyleEdit()
        }
        let range = annotations[index].kind == .highlighter
            ? Self.highlighterWidthRange
            : Self.standardStrokeWidthRange
        let lineWidth = clampedWidth(width, to: range)
        annotations[index].lineWidth = lineWidth
        if pendingStyleSnapshot,
           let snapshotIndex = undoStack.last?.firstIndex(where: { $0.id == id }) {
            undoStack[undoStack.count - 1][snapshotIndex].lineWidth = lineWidth
        }
        onAnnotationsChanged?()
    }

    /// Style edits are undo-neutral. If a nudge gesture is still open, close it
    /// first and record whether that pushed a snapshot (the count comparison
    /// failed at the 100-entry cap). The changed channel is then copied into the
    /// snapshot, so undoing the nudge reverts geometry but keeps the style;
    /// further style edits on the same selection keep updating that snapshot
    /// until a new gesture, an undo/redo, or a selection change.
    private func closeOpenGestureForStyleEdit() {
        guard gestureSnapshot != nil else { return }
        pendingStyleSnapshot = endGesture()
    }

    /// Selection drives which annotation style edits apply to, but never
    /// changes the chosen colour or width.
    private func applyToolDefaults() {
        // Changing tools supplies defaults for the next annotation; it must not
        // restyle the annotation that happens to be selected.
        isApplyingToolDefaults = true
        defer { isApplyingToolDefaults = false }

        switch tool {
        case .pointer:
            break
        case .arrow, .line, .rectangle:
            if !hasCustomColor {
                color = Self.defaultStrokeColor
            }
            if !hasCustomWidth {
                width = 4
            }
        case .highlighter:
            if !hasCustomColor {
                color = Self.highlighterColor
            }
            if !hasCustomWidth {
                width = 18
            }
        case .text, .counter, .ruler, .blur, .erase, .spotlight, .zoom, .magnifier:
            break
        }

        // A width chosen under another tool may fall outside the new tool's
        // range (e.g. 192 px highlighter → 40 px arrow); clamp it without
        // touching the selected annotation.
        let range = tool == .highlighter
            ? Self.highlighterWidthRange
            : Self.standardStrokeWidthRange
        width = clampedWidth(width, to: range)
    }

    private func clampedWidth(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
