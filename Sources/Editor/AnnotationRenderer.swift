import AppKit

/// Draws annotations in image-pixel space with a top-left origin and y down.
/// The live canvas and the flattened export use this same renderer.
enum AnnotationRenderer {
    /// - Parameters:
    ///   - annotations: drawn in array order, so later annotations sit on top.
    ///   - context: user space is expected to be the image pixel grid, y down.
    ///   - image:  the base image, kept for Task 5's blur/zoom tools.
    static func draw(_ annotations: [Annotation], in context: CGContext, image: CGImage) {
        for annotation in annotations {
            draw(annotation, in: context)
        }
    }

    static func draw(_ annotation: Annotation, in context: CGContext) {
        switch annotation.kind {
        case .line:
            drawStroke(annotation, arrow: false, in: context)
        case .arrow:
            drawStroke(annotation, arrow: true, in: context)
        case .rectangle:
            drawRectangle(annotation, in: context)
        case .highlighter:
            drawHighlighter(annotation, in: context)
        default:
            break
        }
    }

    // MARK: - Shapes

    private static func drawStroke(_ annotation: Annotation, arrow: Bool, in context: CGContext) {
        guard annotation.points.count >= 2 else { return }
        let start = annotation.points[0]
        let end = annotation.points[1]

        context.saveGState()
        defer { context.restoreGState() }

        apply(annotation, to: context)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        var shaftEnd = end
        var head: (tip: CGPoint, left: CGPoint, right: CGPoint)?
        if arrow {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            if length > 0 {
                let ux = dx / length
                let uy = dy / length
                let headLength = max(annotation.lineWidth * 4, 12)
                let headHalfWidth = max(annotation.lineWidth * 3, 12) / 2
                let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
                let perpendicular = CGPoint(x: -uy, y: ux)
                head = (
                    tip: end,
                    left: CGPoint(
                        x: base.x + perpendicular.x * headHalfWidth,
                        y: base.y + perpendicular.y * headHalfWidth
                    ),
                    right: CGPoint(
                        x: base.x - perpendicular.x * headHalfWidth,
                        y: base.y - perpendicular.y * headHalfWidth
                    )
                )
                shaftEnd = base
            }
        }

        context.beginPath()
        context.move(to: start)
        context.addLine(to: shaftEnd)
        context.strokePath()

        if let head {
            context.beginPath()
            context.move(to: head.tip)
            context.addLine(to: head.left)
            context.addLine(to: head.right)
            context.closePath()
            context.fillPath()
        }
    }

    private static func drawRectangle(_ annotation: Annotation, in context: CGContext) {
        guard annotation.points.count >= 2 else { return }

        context.saveGState()
        defer { context.restoreGState() }

        apply(annotation, to: context)
        context.setLineCap(.butt)
        context.setLineJoin(.miter)
        context.stroke(annotation.bounds)
    }

    private static func drawHighlighter(_ annotation: Annotation, in context: CGContext) {
        guard let first = annotation.points.first else { return }

        context.saveGState()
        defer { context.restoreGState() }

        apply(annotation, to: context)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if annotation.points.count == 1 {
            let radius = annotation.lineWidth / 2
            context.fillEllipse(in: CGRect(
                x: first.x - radius,
                y: first.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return
        }

        context.beginPath()
        context.move(to: first)
        for point in annotation.points.dropFirst() {
            context.addLine(to: point)
        }
        context.strokePath()
    }

    private static func apply(_ annotation: Annotation, to context: CGContext) {
        let color = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
        let alpha = color.alphaComponent * annotation.opacity
        context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        context.setFillColor(color.withAlphaComponent(alpha).cgColor)
        context.setLineWidth(annotation.lineWidth)
    }
}
