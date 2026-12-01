import AppKit

/// Every annotation tool in the spec. Task 4 renders the first five; Task 5
/// fills in text, counter, ruler, blur, erase, spotlight and zoom.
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

/// Shape used by the spotlight tool (Task 5).
enum SpotlightShape: String, Sendable {
    case ellipse
    case rectangle
}

/// The five tools available in the Task 4 editor.
enum EditorTool: String, CaseIterable, Identifiable, Sendable {
    case pointer
    case arrow
    case line
    case rectangle
    case highlighter

    var id: String { rawValue }

    var annotationKind: AnnotationKind? {
        switch self {
        case .pointer: return nil
        case .arrow: return .arrow
        case .line: return .line
        case .rectangle: return .rectangle
        case .highlighter: return .highlighter
        }
    }

    var displayName: String {
        switch self {
        case .pointer: return "Pointer"
        case .arrow: return "Arrow"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .highlighter: return "Highlighter"
        }
    }

    var symbolName: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .highlighter: return "highlighter"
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
        fontSize: CGFloat = 24,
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

    /// The annotation's untrimmed bounds in image pixels.
    var bounds: CGRect {
        switch kind {
        case .highlighter:
            return Self.polylineBounds(points, padding: lineWidth / 2)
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
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    /// Resize handles: 8 for rectangle-like tools, 2 endpoints for lines and
    /// arrows, none for freehand and future tools.
    var handlePoints: [CGPoint] {
        switch kind {
        case .line, .arrow, .ruler:
            return Array(points.prefix(2))
        case .rectangle, .blur, .erase, .spotlight, .zoom:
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
