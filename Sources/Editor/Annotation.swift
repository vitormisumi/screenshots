import AppKit

/// Every annotation tool in the spec. The magnifier is both a transient cursor
/// loupe and a placed, exported lens annotation.
enum AnnotationKind: String, CaseIterable, Codable, Sendable {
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
enum SpotlightShape: String, CaseIterable, Codable, Sendable {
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
struct Annotation: Identifiable, Equatable, Codable {
    /// Two linked circles: the source marks the area to magnify and the target
    /// shows that same area at `targetRadius / sourceRadius`.
    struct MagnifierGeometry: Equatable, Codable {
        var sourceCenter: CGPoint
        var sourceRadius: CGFloat
        var targetCenter: CGPoint
        var targetRadius: CGFloat
    }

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
    var magnifierGeometry: MagnifierGeometry?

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
        spotlightShape: SpotlightShape = .ellipse,
        magnifierGeometry: MagnifierGeometry? = nil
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
        self.magnifierGeometry = magnifierGeometry
    }

    // MARK: - Coding

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case points
        case color
        case lineWidth
        case opacity
        case fontSize
        case text
        case number
        case blurRadius
        case zoomFactor
        case spotlightShape
        case magnifierGeometry
    }

    /// Colors are persisted as sRGB RGBA components so the sidecar does not
    /// depend on NSColor's keyed-archive representation.
    private struct ColorComponents: Codable {
        var red: Double
        var green: Double
        var blue: Double
        var alpha: Double
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(AnnotationKind.self, forKey: .kind)
        points = try container.decode([CGPoint].self, forKey: .points)
        let components = try container.decode(ColorComponents.self, forKey: .color)
        color = NSColor(
            srgbRed: CGFloat(components.red),
            green: CGFloat(components.green),
            blue: CGFloat(components.blue),
            alpha: CGFloat(components.alpha)
        )
        lineWidth = try container.decode(CGFloat.self, forKey: .lineWidth)
        opacity = try container.decode(CGFloat.self, forKey: .opacity)
        fontSize = try container.decode(CGFloat.self, forKey: .fontSize)
        text = try container.decode(String.self, forKey: .text)
        number = try container.decode(Int.self, forKey: .number)
        blurRadius = try container.decode(CGFloat.self, forKey: .blurRadius)
        zoomFactor = try container.decode(CGFloat.self, forKey: .zoomFactor)
        spotlightShape = try container.decode(SpotlightShape.self, forKey: .spotlightShape)
        magnifierGeometry = try container.decodeIfPresent(
            MagnifierGeometry.self,
            forKey: .magnifierGeometry
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(points, forKey: .points)
        guard let srgb = color.usingColorSpace(.sRGB) else {
            throw EncodingError.invalidValue(
                color,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Annotation color cannot be converted to sRGB"
                )
            )
        }
        try container.encode(
            ColorComponents(
                red: Double(srgb.redComponent),
                green: Double(srgb.greenComponent),
                blue: Double(srgb.blueComponent),
                alpha: Double(srgb.alphaComponent)
            ),
            forKey: .color
        )
        try container.encode(lineWidth, forKey: .lineWidth)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(text, forKey: .text)
        try container.encode(number, forKey: .number)
        try container.encode(blurRadius, forKey: .blurRadius)
        try container.encode(zoomFactor, forKey: .zoomFactor)
        try container.encode(spotlightShape, forKey: .spotlightShape)
        try container.encodeIfPresent(magnifierGeometry, forKey: .magnifierGeometry)
    }

    // MARK: - Geometry

    /// Default diameter of a placed magnifier lens, in image pixels.
    static let defaultMagnifierDiameter: CGFloat = 160

    /// Default magnification of a placed two-circle magnifier.
    static let defaultMagnifierFactor: CGFloat = 2

    /// Space between the source and target circles' nearest edges.
    static let defaultMagnifierGap: CGFloat = 24

    /// Smallest radius a magnifier circle may be resized to.
    static let minimumMagnifierRadius: CGFloat = 4

    /// Stroke width shared by both magnifier rings and the connector.
    static let magnifierStrokeWidth: CGFloat = 3

    /// The default two-circle geometry: a source circle centred on the click
    /// point and a target circle of `factor` times its radius placed to the
    /// right, clamped inside `imageSize` where it fits.
    static func defaultMagnifierGeometry(
        sourceCenter: CGPoint,
        sourceDiameter: CGFloat = Annotation.defaultMagnifierDiameter,
        factor: CGFloat = Annotation.defaultMagnifierFactor,
        imageSize: CGSize? = nil
    ) -> MagnifierGeometry {
        let sourceRadius = max(sourceDiameter / 2, minimumMagnifierRadius)
        let targetRadius = sourceRadius * max(factor, 0.1)
        var targetX = sourceCenter.x + sourceRadius + defaultMagnifierGap + targetRadius
        var targetY = sourceCenter.y

        if let imageSize {
            targetX = min(
                max(targetX, targetRadius),
                max(imageSize.width - targetRadius, targetRadius)
            )
            targetY = min(
                max(targetY, targetRadius),
                max(imageSize.height - targetRadius, targetRadius)
            )
        }

        return MagnifierGeometry(
            sourceCenter: sourceCenter,
            sourceRadius: sourceRadius,
            targetCenter: CGPoint(x: targetX, y: targetY),
            targetRadius: targetRadius
        )
    }

    /// The source circle's square bounding rect.
    var magnifierSourceRect: CGRect {
        guard let geometry = magnifierGeometry else { return .zero }
        return CGRect(
            x: geometry.sourceCenter.x - geometry.sourceRadius,
            y: geometry.sourceCenter.y - geometry.sourceRadius,
            width: geometry.sourceRadius * 2,
            height: geometry.sourceRadius * 2
        )
    }

    /// The target circle's square bounding rect.
    var magnifierTargetRect: CGRect {
        guard let geometry = magnifierGeometry else { return .zero }
        return CGRect(
            x: geometry.targetCenter.x - geometry.targetRadius,
            y: geometry.targetCenter.y - geometry.targetRadius,
            width: geometry.targetRadius * 2,
            height: geometry.targetRadius * 2
        )
    }

    /// The magnification the radii encode, or 1 without geometry.
    var magnificationFactor: CGFloat {
        guard let geometry = magnifierGeometry else { return 1 }
        return geometry.targetRadius / max(geometry.sourceRadius, 0.1)
    }

    /// The two points where the centre-to-centre line crosses the circles,
    /// i.e. the visible connector segment between their nearest edges.
    var magnifierConnectorEndpoints: (start: CGPoint, end: CGPoint)? {
        guard let geometry = magnifierGeometry else { return nil }
        return Self.magnifierConnectorEndpoints(for: geometry)
    }

    /// Connector endpoints for a bare geometry, so the renderer's cursor
    /// preview can share the same derivation. Returns nil when the circles
    /// overlap or touch, where there is no visible connector segment.
    static func magnifierConnectorEndpoints(
        for geometry: MagnifierGeometry
    ) -> (start: CGPoint, end: CGPoint)? {
        let dx = geometry.targetCenter.x - geometry.sourceCenter.x
        let dy = geometry.targetCenter.y - geometry.sourceCenter.y
        let length = hypot(dx, dy)
        guard length > geometry.sourceRadius + geometry.targetRadius else { return nil }
        let ux = dx / length
        let uy = dy / length
        return (
            start: CGPoint(
                x: geometry.sourceCenter.x + ux * geometry.sourceRadius,
                y: geometry.sourceCenter.y + uy * geometry.sourceRadius
            ),
            end: CGPoint(
                x: geometry.targetCenter.x - ux * geometry.targetRadius,
                y: geometry.targetCenter.y - uy * geometry.targetRadius
            )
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
        case .magnifier:
            guard magnifierGeometry != nil else { return .zero }
            return magnifierSourceRect.union(magnifierTargetRect)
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
        case .magnifier:
            guard let geometry = magnifierGeometry else { return false }
            let sourceDistance = hypot(
                point.x - geometry.sourceCenter.x,
                point.y - geometry.sourceCenter.y
            )
            if sourceDistance <= geometry.sourceRadius + tolerance {
                return true
            }
            let targetDistance = hypot(
                point.x - geometry.targetCenter.x,
                point.y - geometry.targetCenter.y
            )
            if targetDistance <= geometry.targetRadius + tolerance {
                return true
            }
            guard let endpoints = magnifierConnectorEndpoints else { return false }
            return Self.distance(from: point, toSegment: endpoints.start, endpoints.end)
                <= tolerance + Self.magnifierStrokeWidth / 2
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    /// Resize handles: 8 for rectangle-like tools, 2 endpoints for lines,
    /// arrows and rulers, none for text or counters. A two-circle magnifier
    /// exposes 8 handles around each circle (source first, target second).
    var handlePoints: [CGPoint] {
        switch kind {
        case .line, .arrow, .ruler:
            return Array(points.prefix(2))
        case .magnifier:
            guard magnifierGeometry != nil else { return [] }
            return Self.handlePoints(for: magnifierSourceRect)
                + Self.handlePoints(for: magnifierTargetRect)
        case .rectangle, .blur, .erase, .spotlight, .zoom:
            return Self.handlePoints(for: bounds)
        default:
            return []
        }
    }

    /// The 8 resize handles around `rect`, clockwise from the top-left corner.
    static func handlePoints(for rect: CGRect) -> [CGPoint] {
        guard rect.width > 0 || rect.height > 0 else { return [] }
        return [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.midY),
        ]
    }

    func moved(by delta: CGSize) -> Annotation {
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        if var geometry = copy.magnifierGeometry {
            geometry.sourceCenter.x += delta.width
            geometry.sourceCenter.y += delta.height
            geometry.targetCenter.x += delta.width
            geometry.targetCenter.y += delta.height
            copy.magnifierGeometry = geometry
        }
        return copy
    }

    /// Moves only the magnifier's source circle. The radii are unchanged, so
    /// the magnification is unchanged too.
    func movedMagnifierSource(by delta: CGSize) -> Annotation {
        guard var geometry = magnifierGeometry else { return self }
        var copy = self
        geometry.sourceCenter.x += delta.width
        geometry.sourceCenter.y += delta.height
        copy.magnifierGeometry = geometry
        return copy
    }

    /// Moves only the magnifier's target circle. The radii are unchanged, so
    /// the magnification is unchanged too.
    func movedMagnifierTarget(by delta: CGSize) -> Annotation {
        guard var geometry = magnifierGeometry else { return self }
        var copy = self
        geometry.targetCenter.x += delta.width
        geometry.targetCenter.y += delta.height
        copy.magnifierGeometry = geometry
        return copy
    }

    func resized(handleIndex: Int, to point: CGPoint) -> Annotation {
        switch kind {
        case .line, .arrow, .ruler:
            guard points.indices.contains(handleIndex) else { return self }
            var copy = self
            copy.points[handleIndex] = point
            return copy
        case .magnifier:
            guard var geometry = magnifierGeometry else { return self }
            var copy = self

            if (0..<8).contains(handleIndex) {
                guard let resized = Self.resizedMagnifierCircle(
                    handleIndex: handleIndex,
                    rect: magnifierSourceRect,
                    to: point
                ) else {
                    return self
                }
                geometry.sourceCenter = resized.center
                geometry.sourceRadius = resized.radius
            } else if (8..<16).contains(handleIndex) {
                guard let resized = Self.resizedMagnifierCircle(
                    handleIndex: handleIndex - 8,
                    rect: magnifierTargetRect,
                    to: point
                ) else {
                    return self
                }
                geometry.targetCenter = resized.center
                geometry.targetRadius = resized.radius
            } else {
                return self
            }

            copy.magnifierGeometry = geometry
            return copy
        case .rectangle, .blur, .erase, .spotlight, .zoom:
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

    /// Resizes one magnifier circle from a handle drag. Corner handles define
    /// a square side against the fixed opposite corner; edge handles use the
    /// distance to the fixed opposite edge midpoint as a diameter. The other
    /// circle is never touched.
    private static func resizedMagnifierCircle(
        handleIndex: Int,
        rect: CGRect,
        to point: CGPoint
    ) -> (center: CGPoint, radius: CGFloat)? {
        let handles = handlePoints(for: rect)
        guard handles.count == 8 else { return nil }
        let fixed = handles[(handleIndex + 4) % 8]
        let dx = point.x - fixed.x
        let dy = point.y - fixed.y

        if handleIndex.isMultiple(of: 2) {
            // Corner: the opposite corner is fixed and the drag is one side of
            // the square, snapped to the larger axis. Clamping once keeps the
            // centre one radius back, so the fixed corner stays on the
            // circle's bounding box at the minimum radius too.
            let side = max(abs(dx), abs(dy))
            let restCorner = handles[handleIndex]
            let signX: CGFloat = dx == 0
                ? (restCorner.x < fixed.x ? -1 : 1)
                : (dx < 0 ? -1 : 1)
            let signY: CGFloat = dy == 0
                ? (restCorner.y < fixed.y ? -1 : 1)
                : (dy < 0 ? -1 : 1)
            let half = max(side / 2, minimumMagnifierRadius)
            return (
                center: CGPoint(
                    x: fixed.x + signX * half,
                    y: fixed.y + signY * half
                ),
                radius: half
            )
        }

        // Edge: the fixed opposite edge midpoint and the drag are the diameter.
        let diameter = hypot(dx, dy)
        return (
            center: CGPoint(
                x: (point.x + fixed.x) / 2,
                y: (point.y + fixed.y) / 2
            ),
            radius: max(diameter / 2, minimumMagnifierRadius)
        )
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
    /// the drag vector to 15°. The two-circle magnifier draws its own circles,
    /// which are always square, so it is not in this list.
    var usesSquareConstraint: Bool {
        switch kind {
        case .rectangle, .blur, .erase, .spotlight, .zoom: return true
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
