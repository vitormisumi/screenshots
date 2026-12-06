import AppKit

/// Every annotation tool in the spec. The magnifier is both a transient cursor
/// loupe and a placed, exported lens annotation.
enum AnnotationKind: String, CaseIterable, Sendable {
    case arrow
    case line
    case rectangle
    case highlighter
    case text
    case counter
    case ruler
    case blur
    case erase
    case spotlight
    case zoom
    case magnifier
}

/// Shape used by the spotlight tool.
enum SpotlightShape: String, CaseIterable, Sendable {
    case ellipse
    case rectangle
}

/// All editor tools, in toolbar order.
enum EditorTool: String, CaseIterable, Identifiable, Sendable {
    case pointer
    case arrow
    case line
    case rectangle
    case highlighter
    case text
    case counter
    case ruler
    case blur
    case erase
    case spotlight
    case zoom
    case magnifier

    var id: String { rawValue }

    /// The control-bar groups, in toolbar order. Flattening them reproduces
    /// `allCases`.
    static var groups: [EditorToolGroup] { EditorToolGroup.allCases }

    var annotationKind: AnnotationKind? {
        switch self {
        case .pointer: return nil
        case .arrow: return .arrow
        case .line: return .line
        case .rectangle: return .rectangle
        case .highlighter: return .highlighter
        case .text: return .text
        case .counter: return .counter
        case .ruler: return .ruler
        case .blur: return .blur
        case .erase: return .erase
        case .spotlight: return .spotlight
        case .zoom: return .zoom
        case .magnifier: return .magnifier
        }
    }

    var displayName: String {
        switch self {
        case .pointer: return "Pointer"
        case .arrow: return "Arrow"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .highlighter: return "Highlighter"
        case .text: return "Text"
        case .counter: return "Counter"
        case .ruler: return "Ruler"
        case .blur: return "Blur"
        case .erase: return "Erase"
        case .spotlight: return "Spotlight"
        case .zoom: return "Zoom"
        case .magnifier: return "Magnifier"
        }
    }

    var symbolName: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .ruler: return "ruler"
        case .blur: return "circle.dotted"
        case .erase: return "eraser"
        case .spotlight: return "flashlight.off.fill"
        case .zoom: return "plus.magnifyingglass"
        case .magnifier: return "magnifyingglass"
        }
    }
}

/// Related editor tools shown together in the control bar, in toolbar order.
enum EditorToolGroup: CaseIterable, Sendable {
    case select
    case draw
    case markup
    case redact
    case focus

    var tools: [EditorTool] {
        switch self {
        case .select: return [.pointer]
        case .draw: return [.arrow, .line, .rectangle]
        case .markup: return [.highlighter, .text, .counter, .ruler]
        case .redact: return [.blur, .erase]
        case .focus: return [.spotlight, .zoom, .magnifier]
        }
    }
}

/// One annotation, stored in image pixels with a top-left origin and y down.
struct Annotation: Identifiable, Equatable {
    let id: UUID
    var kind: AnnotationKind
    var points: [CGPoint]
    var color: NSColor
    var lineWidth: CGFloat
    var opacity: CGFloat
    var fontSize: CGFloat
    var text: String
    var number: Int
    var blurRadius: CGFloat
    var zoomFactor: CGFloat
    var spotlightShape: SpotlightShape

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        points: [CGPoint] = [],
        color: NSColor = .systemRed,
        lineWidth: CGFloat = 4,
        opacity: CGFloat = 1,
        fontSize: CGFloat = 48,
        text: String = "",
        number: Int = 0,
        blurRadius: CGFloat = 12,
        zoomFactor: CGFloat = 2,
        spotlightShape: SpotlightShape = .ellipse
    ) {
        self.id = id
        self.kind = kind
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.opacity = opacity
        self.fontSize = fontSize
        self.text = text
        self.number = number
        self.blurRadius = blurRadius
        self.zoomFactor = zoomFactor
        self.spotlightShape = spotlightShape
    }

    // MARK: - Geometry

    /// Default diameter of a placed magnifier lens, in image pixels.
    static let defaultMagnifierDiameter: CGFloat = 160

    /// The default click-created lens rect, centred on the click point.
    static func magnifierRect(
        centeredAt point: CGPoint,
        diameter: CGFloat = Annotation.defaultMagnifierDiameter
    ) -> CGRect {
        CGRect(
            x: point.x - diameter / 2,
            y: point.y - diameter / 2,
            width: diameter,
            height: diameter
        )
    }

    /// The annotation's untrimmed bounds in image pixels.
    var bounds: CGRect {
        switch kind {
        case .highlighter:
            return Self.polylineBounds(points, padding: lineWidth / 2)
        case .text:
            return textBubbleBounds
        case .counter:
            return counterBounds
        case .line, .arrow, .ruler:
            guard points.count >= 2 else { return .zero }
            return Self.rect(from: points[0], to: points[1])
        default:
            guard points.count >= 2 else { return .zero }
            return Self.rect(from: points[0], to: points[1])
        }
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .line, .arrow, .ruler:
            guard points.count >= 2 else { return false }
            return Self.distance(from: point, toSegment: points[0], points[1])
                <= tolerance + lineWidth / 2
        case .highlighter:
            guard let first = points.first else { return false }
            guard points.count > 1 else {
                return hypot(point.x - first.x, point.y - first.y) <= tolerance + lineWidth / 2
            }
            for index in 1..<points.count {
                let distance = Self.distance(from: point, toSegment: points[index - 1], points[index])
                if distance <= tolerance + lineWidth / 2 {
                    return true
                }
            }
            return false
        case .text:
            guard !text.isEmpty else { return false }
            if textBubbleRect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                return true
            }
            let tail = textTailPoints
            if Self.triangle(tail, contains: point) {
                return true
            }
            return (0..<tail.count).contains { index in
                Self.distance(from: point, toSegment: tail[index], tail[(index + 1) % tail.count])
                    <= tolerance
            }
        case .counter:
            let radius = counterDiameter / 2
            let circle = counterBounds
            let center = CGPoint(x: circle.midX, y: circle.midY)
            if hypot(point.x - center.x, point.y - center.y) <= radius + tolerance {
                return true
            }
            let tail = counterTail
            if Self.triangle(tail, contains: point) {
                return true
            }
            return (0..<tail.count).contains { index in
                Self.distance(from: point, toSegment: tail[index], tail[(index + 1) % tail.count])
                    <= tolerance
            }
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    /// Resize handles: 8 for rectangle-like tools (including the placed
    /// magnifier lens), 2 endpoints for lines, arrows and rulers, none for text
    /// or counters.
    var handlePoints: [CGPoint] {
        switch kind {
        case .line, .arrow, .ruler:
            return Array(points.prefix(2))
        case .rectangle, .blur, .erase, .spotlight, .zoom, .magnifier:
            let bounds = bounds
            guard bounds.width > 0 || bounds.height > 0 else { return [] }
            return [
                CGPoint(x: bounds.minX, y: bounds.minY),
                CGPoint(x: bounds.midX, y: bounds.minY),
                CGPoint(x: bounds.maxX, y: bounds.minY),
                CGPoint(x: bounds.maxX, y: bounds.midY),
                CGPoint(x: bounds.maxX, y: bounds.maxY),
                CGPoint(x: bounds.midX, y: bounds.maxY),
                CGPoint(x: bounds.minX, y: bounds.maxY),
                CGPoint(x: bounds.minX, y: bounds.midY),
            ]
        default:
            return []
        }
    }

    func moved(by delta: CGSize) -> Annotation {
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        return copy
    }

    func resized(handleIndex: Int, to point: CGPoint) -> Annotation {
        switch kind {
        case .line, .arrow, .ruler:
            guard points.indices.contains(handleIndex) else { return self }
            var copy = self
            copy.points[handleIndex] = point
            return copy
        case .rectangle, .blur, .erase, .spotlight, .zoom, .magnifier:
            guard handleIndex >= 0, handleIndex < 8, points.count >= 2 else { return self }
            let rect = bounds
            var minX = rect.minX
            var maxX = rect.maxX
            var minY = rect.minY
            var maxY = rect.maxY

            switch handleIndex {
            case 0: minX = point.x; minY = point.y
            case 1: minY = point.y
            case 2: maxX = point.x; minY = point.y
            case 3: maxX = point.x
            case 4: maxX = point.x; maxY = point.y
            case 5: maxY = point.y
            case 6: minX = point.x; maxY = point.y
            case 7: minX = point.x
            default: break
            }

            var copy = self
            copy.points = [
                CGPoint(x: min(minX, maxX), y: min(minY, maxY)),
                CGPoint(x: max(minX, maxX), y: max(minY, maxY)),
            ]
            return copy
        default:
            return self
        }
    }

    // MARK: - Tool-specific geometry

    var textFont: NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    /// Measured single-line text size; empty text still has a line height so the
    /// inline editor has a usable frame.
    var textMeasurement: CGSize {
        let font = textFont
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard !text.isEmpty else {
            return CGSize(width: 0, height: lineHeight)
        }
        let measured = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(measured.width), height: max(ceil(measured.height), lineHeight))
    }

    /// The measured glyph box, not the annotation bounds: `textBubbleBounds`
    /// adds the bubble padding and the tail.
    var textBounds: CGRect {
        CGRect(origin: textGlyphOrigin, size: textGlyphSize)
    }

    /// The measured glyph box size: at least one point wide, at least a line
    /// height tall so empty text still has a usable frame.
    var textGlyphSize: CGSize {
        let measurement = textMeasurement
        return CGSize(width: max(measurement.width, 1), height: measurement.height)
    }

    /// The bubble behind the glyphs, centred on `points[0]` (the click point):
    /// the glyph box grown by the approved padding of 0.4 × the font size
    /// horizontally and 0.25 × vertically.
    var textBubbleRect: CGRect {
        let size = textGlyphSize
        let center = points.first ?? .zero
        let width = size.width + fontSize * 0.8
        let height = size.height + fontSize * 0.5
        return CGRect(
            x: center.x - width / 2,
            y: center.y - height / 2,
            width: width,
            height: height
        )
    }

    /// The top-left corner the renderer draws the glyphs at: the bubble's
    /// top-left plus the padding, so the glyphs stay centred as the text
    /// changes width.
    var textGlyphOrigin: CGPoint {
        let bubble = textBubbleRect
        return CGPoint(
            x: bubble.minX + fontSize * 0.4,
            y: bubble.minY + fontSize * 0.25
        )
    }

    /// The bubble's corner radius: 0.35 × the font size.
    var textBubbleCornerRadius: CGFloat {
        fontSize * 0.35
    }

    /// The bubble's corner radius at `scale` (points per image pixel), so the
    /// live editor's background matches the committed bubble.
    func textBubbleCornerRadius(scaledBy scale: CGFloat) -> CGFloat {
        textBubbleCornerRadius * scale
    }

    /// The bubble padding in view points at `scale` (points per image pixel):
    /// 0.4 × the font size horizontally, 0.25 × vertically. The inline field
    /// uses the same ratios so its text inset matches the committed bubble.
    func textBubblePadding(scaledBy scale: CGFloat) -> CGSize {
        CGSize(width: fontSize * 0.4 * scale, height: fontSize * 0.25 * scale)
    }

    /// The tail's half-base and height at `scale` (points per image pixel): the
    /// live editor's background uses these so its tail matches the committed
    /// one exactly.
    func textTailMetrics(scaledBy scale: CGFloat) -> (halfBase: CGFloat, height: CGFloat) {
        (fontSize * 0.22 * scale, fontSize * 0.35 * scale)
    }

    /// The tail below the bubble: its base sits on the bubble's bottom edge,
    /// centred, half-width 0.22 × the font size, and its tip hangs 0.35 × the
    /// font size below the edge. Drawn with the bubble's fill.
    var textTailPoints: [CGPoint] {
        let bubble = textBubbleRect
        let tail = textTailMetrics(scaledBy: 1)
        return [
            CGPoint(x: bubble.midX - tail.halfBase, y: bubble.maxY),
            CGPoint(x: bubble.midX + tail.halfBase, y: bubble.maxY),
            CGPoint(x: bubble.midX, y: bubble.maxY + tail.height),
        ]
    }

    /// Everything a text annotation draws: the bubble plus its tail, so
    /// selection and drag bounds include the tail.
    var textBubbleBounds: CGRect {
        let tail = textTailPoints
        guard let first = tail.first else { return textBubbleRect }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in tail.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return textBubbleRect.union(CGRect(
            x: minX,
            y: minY,
            width: maxX - minX,
            height: maxY - minY
        ))
    }

    /// Counter diameter is stored in `fontSize` so the option bar and selection
    /// sync use one size channel. The numeral is about 55% of the badge.
    var counterDiameter: CGFloat {
        max(fontSize, 1)
    }

    var counterFontSize: CGFloat {
        counterDiameter * 0.55
    }

    /// The click point the counter pin hangs from: `points[0]`. The badge
    /// extends up and to the right of it, so the pin's bounds are not centred
    /// on the anchor.
    var counterAnchor: CGPoint {
        points.first ?? .zero
    }

    /// The badge circle: a `counterDiameter` circle whose bottom-left corner is
    /// the anchor. The tail lies inside this rect.
    var counterBounds: CGRect {
        let anchor = counterAnchor
        return CGRect(
            x: anchor.x,
            y: anchor.y - counterDiameter,
            width: counterDiameter,
            height: counterDiameter
        )
    }

    /// The pin tail: a triangle from the anchor to the circle's leftmost point
    /// and the circle's bottommost point, so it meets the badge without a seam.
    var counterTail: [CGPoint] {
        let anchor = counterAnchor
        let radius = counterDiameter / 2
        return [
            anchor,
            CGPoint(x: anchor.x, y: anchor.y - radius),
            CGPoint(x: anchor.x + radius, y: anchor.y),
        ]
    }

    var rulerLength: CGFloat {
        guard points.count >= 2 else { return 0 }
        return hypot(points[1].x - points[0].x, points[1].y - points[0].y)
    }

    var rulerLabel: String {
        "\(Int(rulerLength.rounded())) px"
    }

    /// Axis-aligned origin for the ruler's "N px" label. The label is offset
    /// perpendicular to the line (above a horizontal ruler, beside a vertical
    /// one) so it never sits across the stroke, and is drawn upright by mapping
    /// the box to the image's y-down space.
    func rulerLabelOrigin(labelSize: CGSize) -> CGPoint? {
        guard points.count >= 2 else { return nil }
        let start = points[0]
        let end = points[1]
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return nil }

        let ux = dx / length
        let uy = dy / length
        // The upper side of a horizontal line; the right side of a vertical one.
        let nx = uy
        let ny = -ux
        let halfExtent = (abs(nx) * labelSize.width + abs(ny) * labelSize.height) / 2
        let offset = max(lineWidth / 2, 1) + 6 + halfExtent
        let center = CGPoint(
            x: (start.x + end.x) / 2 + nx * offset,
            y: (start.y + end.y) / 2 + ny * offset
        )
        return CGPoint(
            x: center.x - labelSize.width / 2,
            y: center.y - labelSize.height / 2
        )
    }

    /// Rect-like tools constrain Shift-drag to a square rather than snapping
    /// the drag vector to 15°.
    var usesSquareConstraint: Bool {
        switch kind {
        case .rectangle, .blur, .erase, .spotlight, .zoom, .magnifier: return true
        default: return false
        }
    }

    /// The inscribed circle used by the zoom lens.
    var zoomCircleRect: CGRect {
        let rect = bounds
        let diameter = min(rect.width, rect.height)
        return CGRect(
            x: rect.midX - diameter / 2,
            y: rect.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
    }

    // MARK: - Drawing constraints

    /// Snaps the vector from `origin` to a 15° increment, keeping its length.
    static func snapped(_ point: CGPoint, from origin: CGPoint) -> CGPoint {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        let length = hypot(dx, dy)
        guard length > 0 else { return point }

        let step = CGFloat.pi / 12
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
    }

    /// Makes the drag square: both extents take the larger magnitude.
    static func squared(_ point: CGPoint, from origin: CGPoint) -> CGPoint {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        let size = max(abs(dx), abs(dy))
        return CGPoint(
            x: origin.x + (dx < 0 ? -size : size),
            y: origin.y + (dy < 0 ? -size : size)
        )
    }

    /// Mirrors the point through the origin so a rectangle is centred on it.
    static func centeredPoint(for point: CGPoint, around origin: CGPoint) -> CGPoint {
        CGPoint(x: 2 * origin.x - point.x, y: 2 * origin.y - point.y)
    }

    /// Default number of Chaikin passes when smoothing a committed or exported
    /// highlighter stroke.
    static let defaultHighlighterSmoothingIterations = 4

    /// Chaikin-smoothed copy of a freehand highlighter path, for drawing only:
    /// bounds and hit testing stay on the raw input. Each pass keeps the first
    /// and last points and replaces every corner with two points a quarter and
    /// three quarters along its segments, so a sharp corner is cut off on the
    /// inside. Paths of two points or fewer have no corner to round and come
    /// back unchanged.
    static func smoothedHighlighterPoints(
        _ points: [CGPoint],
        iterations: Int = Annotation.defaultHighlighterSmoothingIterations
    ) -> [CGPoint] {
        guard points.count > 2, iterations > 0 else { return points }

        var result = points
        for _ in 0..<iterations {
            guard result.count > 2 else { break }
            var smoothed: [CGPoint] = [result[0]]
            smoothed.reserveCapacity(result.count * 2)
            for index in 1..<result.count {
                let previous = result[index - 1]
                let current = result[index]
                smoothed.append(CGPoint(
                    x: 0.75 * previous.x + 0.25 * current.x,
                    y: 0.75 * previous.y + 0.25 * current.y
                ))
                smoothed.append(CGPoint(
                    x: 0.25 * previous.x + 0.75 * current.x,
                    y: 0.25 * previous.y + 0.75 * current.y
                ))
            }
            smoothed.append(result[result.count - 1])
            result = smoothed
        }
        return result
    }

    // MARK: - Utility

    static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let projection = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
        return hypot(point.x - projection.x, point.y - projection.y)
    }

    /// True when the point lies inside or on the boundary of the triangle.
    static func triangle(_ vertices: [CGPoint], contains point: CGPoint) -> Bool {
        guard vertices.count == 3 else { return false }
        func cross(_ origin: CGPoint, _ first: CGPoint, _ second: CGPoint) -> CGFloat {
            (first.x - origin.x) * (second.y - origin.y)
                - (first.y - origin.y) * (second.x - origin.x)
        }
        let first = cross(vertices[0], vertices[1], point)
        let second = cross(vertices[1], vertices[2], point)
        let third = cross(vertices[2], vertices[0], point)
        let hasNegative = first < 0 || second < 0 || third < 0
        let hasPositive = first > 0 || second > 0 || third > 0
        return !(hasNegative && hasPositive)
    }

    static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private static func polylineBounds(_ points: [CGPoint], padding: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(
            x: minX - padding,
            y: minY - padding,
            width: maxX - minX + padding * 2,
            height: maxY - minY + padding * 2
        )
    }
}
