import AppKit
import CoreImage
import CoreText

/// Draws annotations in image-pixel space with a top-left origin and y down.
/// The live canvas and the flattened export use this same renderer.
///
/// Z-order: annotations draw in array order. Blur, erase, spotlight, zoom and
/// the placed magnifier redraw the base image (or a dim layer) inside their
/// region, covering annotations drawn before them; annotations drawn after them
/// stay visible on top.
enum AnnotationRenderer {
    private static let ciContext = CIContext()
    /// Caps the cached blur crops so a long editing session cannot grow the
    /// cache without bound.
    private static let blurCacheCostLimit = 64 * 1024 * 1024
    private static let blurCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = AnnotationRenderer.blurCacheCostLimit
        return cache
    }()

    /// - Parameters:
    ///   - annotations: drawn in array order, so later annotations sit on top.
    ///   - context: user space is expected to be the image pixel grid, y down.
    ///   - image: the base image used by blur and zoom.
    ///   - liveAnnotationID: the stroke being dragged, if any. It uses fewer
    ///     smoothing passes so a long live gesture stays within the frame
    ///     budget; committed and exported strokes keep the full default.
    static func draw(
        _ annotations: [Annotation],
        in context: CGContext,
        image: CGImage,
        liveAnnotationID: UUID? = nil
    ) {
        let imageSize = CGSize(width: image.width, height: image.height)
        for annotation in annotations {
            draw(
                annotation,
                in: context,
                image: image,
                imageSize: imageSize,
                highlighterSmoothingIterations: highlighterSmoothingIterations(
                    for: annotation.id,
                    liveAnnotationID: liveAnnotationID
                )
            )
        }
    }

    /// Smoothing passes for a highlighter: two while it is the stroke being
    /// dragged, the full default otherwise.
    static func highlighterSmoothingIterations(
        for annotationID: UUID,
        liveAnnotationID: UUID?
    ) -> Int {
        annotationID == liveAnnotationID ? 2 : Annotation.defaultHighlighterSmoothingIterations
    }

    /// Draws the transient two-circle magnifier preview that follows the
    /// cursor: exactly the geometry a click would place, in the accent colour.
    /// It never renders with the selected annotation's colour or the zoom
    /// option, and it never enters the annotation list.
    static func drawMagnifierPreview(
        at point: CGPoint,
        image: CGImage,
        in context: CGContext
    ) {
        let imageSize = CGSize(width: image.width, height: image.height)
        let geometry = Annotation.defaultMagnifierGeometry(
            sourceCenter: point,
            imageSize: imageSize
        )
        drawTwoCircleMagnifier(
            geometry: geometry,
            color: NSColor.controlAccentColor,
            connector: Annotation.magnifierConnectorEndpoints(for: geometry),
            image: image,
            in: context
        )
    }

    // MARK: - Shapes

    private static func draw(
        _ annotation: Annotation,
        in context: CGContext,
        image: CGImage,
        imageSize: CGSize,
        highlighterSmoothingIterations: Int
    ) {
        switch annotation.kind {
        case .line:
            drawStroke(annotation, arrow: false, in: context)
        case .arrow:
            drawStroke(annotation, arrow: true, in: context)
        case .rectangle:
            drawRectangle(annotation, in: context)
        case .highlighter:
            drawHighlighter(
                annotation,
                in: context,
                smoothingIterations: highlighterSmoothingIterations
            )
        case .text:
            drawText(annotation, in: context)
        case .counter:
            drawCounter(annotation, in: context)
        case .ruler:
            drawRuler(annotation, in: context)
        case .blur:
            drawBlur(annotation, image: image, in: context)
        case .erase:
            drawErase(annotation, imageSize: imageSize, in: context)
        case .spotlight:
            drawSpotlight(annotation, imageSize: imageSize, in: context)
        case .zoom:
            drawZoom(annotation, image: image, in: context)
        case .magnifier:
            drawMagnifier(annotation, image: image, in: context)
        }
    }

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

    private static func drawHighlighter(
        _ annotation: Annotation,
        in context: CGContext,
        smoothingIterations: Int
    ) {
        guard let first = annotation.points.first else { return }

        let color = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
        let opacity = color.alphaComponent * annotation.opacity
        let opaque = color.withAlphaComponent(1)

        context.saveGState()
        context.setAlpha(opacity)
        // Bound the layer to this stroke's padded bounds. A clip-to-view layer
        // would allocate a view-sized offscreen buffer on every repaint.
        context.beginTransparencyLayer(
            in: annotation.bounds.insetBy(dx: -2, dy: -2),
            auxiliaryInfo: nil
        )
        defer {
            context.endTransparencyLayer()
            context.restoreGState()
        }

        context.setStrokeColor(opaque.cgColor)
        context.setFillColor(opaque.cgColor)
        context.setLineWidth(annotation.lineWidth)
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

        // Freehand paths are jagged; the smoothed copy keeps the endpoints and
        // only affects drawing. Bounds and hit testing stay on the raw points.
        let strokePoints = Annotation.smoothedHighlighterPoints(
            annotation.points,
            iterations: smoothingIterations
        )
        context.beginPath()
        context.move(to: strokePoints[0])
        for point in strokePoints.dropFirst() {
            context.addLine(to: point)
        }
        context.strokePath()
    }

    // MARK: - Text bubble

    /// Fills a text bubble: the rounded rect plus the tail triangle whose base
    /// overlaps the bubble by one point so the shared edge leaves no seam.
    /// Shared by the committed renderer and the live inline editor, so the two
    /// cannot drift apart.
    static func drawTextBubble(
        bubble: CGRect,
        tail: [CGPoint],
        color: NSColor,
        cornerRadius: CGFloat,
        in context: CGContext
    ) {
        let fill = color.usingColorSpace(.sRGB) ?? color

        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(fill.cgColor)

        context.addPath(CGPath(
            roundedRect: bubble,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        ))
        context.fillPath()

        guard tail.count == 3 else { return }
        let overlap = min(1, max(cornerRadius, 0))
        context.beginPath()
        context.move(to: CGPoint(x: tail[0].x, y: tail[0].y - overlap))
        context.addLine(to: CGPoint(x: tail[1].x, y: tail[1].y - overlap))
        context.addLine(to: tail[2])
        context.closePath()
        context.fillPath()
    }

    /// Text draws as a filled bubble in the annotation colour with white
    /// glyphs on top. The annotation colour is the bubble fill, not the glyph
    /// colour; the bubble is centred on `points[0]` and the glyphs draw from
    /// the bubble's padded glyph origin.
    private static func drawText(_ annotation: Annotation, in context: CGContext) {
        guard !annotation.text.isEmpty else { return }

        drawTextBubble(
            bubble: annotation.textBubbleRect,
            tail: annotation.textTailPoints,
            color: annotation.color,
            cornerRadius: annotation.textBubbleCornerRadius,
            in: context
        )

        drawTextImage(
            annotation.text,
            font: annotation.textFont,
            color: .white,
            at: annotation.textGlyphOrigin,
            in: context
        )
    }

    private static func drawCounter(_ annotation: Annotation, in context: CGContext) {
        let rect = annotation.counterBounds
        let tail = annotation.counterTail
        context.saveGState()
        defer { context.restoreGState() }

        context.setFillColor((annotation.color.usingColorSpace(.sRGB) ?? annotation.color).cgColor)
        // Badge and tail share one colour and overlap at the anchor, so two
        // plain fills read as a single pin with no seam. No border.
        context.fillEllipse(in: rect)
        if tail.count == 3 {
            context.beginPath()
            context.move(to: tail[0])
            context.addLine(to: tail[1])
            context.addLine(to: tail[2])
            context.closePath()
            context.fillPath()
        }

        let font = NSFont.systemFont(ofSize: annotation.counterFontSize, weight: .semibold)
        guard let numeral = textImage("\(annotation.number)", font: font, color: .white) else { return }
        let numeralSize = CGSize(width: numeral.width, height: numeral.height)
        drawImageUpright(
            numeral,
            in: CGRect(
                x: rect.midX - numeralSize.width / 2,
                y: rect.midY - numeralSize.height / 2,
                width: numeralSize.width,
                height: numeralSize.height
            ),
            in: context
        )
    }

    private static func drawRuler(_ annotation: Annotation, in context: CGContext) {
        guard annotation.points.count >= 2 else { return }
        let start = annotation.points[0]
        let end = annotation.points[1]

        context.saveGState()
        defer { context.restoreGState() }

        apply(annotation, to: context)
        context.setLineCap(.round)

        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()

        if length > 0 {
            let ux = dx / length
            let uy = dy / length
            let tickHalf: CGFloat = 6
            let perpendicular = CGPoint(x: -uy, y: ux)
            context.setLineWidth(max(1, annotation.lineWidth / 2))
            for endpoint in [start, end] {
                context.beginPath()
                context.move(to: CGPoint(
                    x: endpoint.x + perpendicular.x * tickHalf,
                    y: endpoint.y + perpendicular.y * tickHalf
                ))
                context.addLine(to: CGPoint(
                    x: endpoint.x - perpendicular.x * tickHalf,
                    y: endpoint.y - perpendicular.y * tickHalf
                ))
                context.strokePath()
            }
        }

        let font = NSFont.monospacedDigitSystemFont(
            ofSize: max(12, annotation.lineWidth * 2),
            weight: .medium
        )
        guard let label = textImage(annotation.rulerLabel, font: font, color: annotation.color) else { return }
        let labelSize = CGSize(width: label.width, height: label.height)
        guard let labelOrigin = annotation.rulerLabelOrigin(labelSize: labelSize) else { return }
        drawImageUpright(
            label,
            in: CGRect(origin: labelOrigin, size: labelSize),
            in: context
        )
    }

    private static func drawBlur(_ annotation: Annotation, image: CGImage, in context: CGContext) {
        guard let (blurred, rect) = blurredImage(for: annotation, image: image) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        drawImageUpright(blurred, in: rect, in: context)
    }

    private static func drawErase(_ annotation: Annotation, imageSize: CGSize, in context: CGContext) {
        let imageRect = CGRect(origin: .zero, size: imageSize)
        let fill = annotation.bounds.intersection(imageRect)
        guard fill.width >= 1, fill.height >= 1 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor((annotation.color.usingColorSpace(.sRGB) ?? annotation.color).cgColor)
        context.fill(fill)
    }

    private static func drawSpotlight(_ annotation: Annotation, imageSize: CGSize, in context: CGContext) {
        let imageRect = CGRect(origin: .zero, size: imageSize)
        let hole = annotation.bounds.intersection(imageRect)
        guard hole.width >= 1, hole.height >= 1 else { return }

        let path = CGMutablePath()
        path.addRect(imageRect)
        if annotation.spotlightShape == .ellipse {
            path.addEllipse(in: hole)
        } else {
            path.addRect(hole)
        }

        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(path)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6))
        context.fillPath(using: .evenOdd)
    }

    private static func drawZoom(_ annotation: Annotation, image: CGImage, in context: CGContext) {
        let circle = annotation.zoomCircleRect
        guard circle.width >= 1, circle.height >= 1 else { return }
        let center = CGPoint(x: circle.midX, y: circle.midY)
        let imageSize = CGSize(width: image.width, height: image.height)
        let destination = zoomDestinationRect(
            imageSize: imageSize,
            lensCenter: center,
            factor: max(annotation.zoomFactor, 0.1)
        )

        context.saveGState()
        context.addEllipse(in: circle)
        context.clip()
        drawImageUpright(image, in: destination, in: context)
        context.restoreGState()

        let border = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
        context.setStrokeColor(border.cgColor)
        context.setLineWidth(3)
        context.strokeEllipse(in: circle)
    }

    // MARK: - Magnifier

    private static func drawMagnifier(
        _ annotation: Annotation,
        image: CGImage,
        in context: CGContext
    ) {
        guard let geometry = annotation.magnifierGeometry else { return }
        let color = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
        drawTwoCircleMagnifier(
            geometry: geometry,
            color: color.withAlphaComponent(color.alphaComponent * annotation.opacity),
            connector: annotation.magnifierConnectorEndpoints,
            image: image,
            in: context
        )
    }

    /// Draws the connector, the source ring, the magnified image clipped to the
    /// target circle and the target ring, in that order.
    private static func drawTwoCircleMagnifier(
        geometry: Annotation.MagnifierGeometry,
        color: NSColor,
        connector: (start: CGPoint, end: CGPoint)?,
        image: CGImage,
        in context: CGContext
    ) {
        let sourceRect = CGRect(
            x: geometry.sourceCenter.x - geometry.sourceRadius,
            y: geometry.sourceCenter.y - geometry.sourceRadius,
            width: geometry.sourceRadius * 2,
            height: geometry.sourceRadius * 2
        )
        let targetRect = CGRect(
            x: geometry.targetCenter.x - geometry.targetRadius,
            y: geometry.targetCenter.y - geometry.targetRadius,
            width: geometry.targetRadius * 2,
            height: geometry.targetRadius * 2
        )
        let imageSize = CGSize(width: image.width, height: image.height)

        context.saveGState()
        defer { context.restoreGState() }

        context.setStrokeColor(color.cgColor)
        context.setLineWidth(Annotation.magnifierStrokeWidth)
        context.setLineCap(.round)

        if let connector {
            context.beginPath()
            context.move(to: connector.start)
            context.addLine(to: connector.end)
            context.strokePath()
        }

        // The source ring draws no content: the real image and any earlier
        // annotations stay visible beneath it.
        context.strokeEllipse(in: sourceRect)

        context.saveGState()
        context.addEllipse(in: targetRect)
        context.clip()
        drawImageUpright(
            image,
            in: magnifierDestinationRect(imageSize: imageSize, geometry: geometry),
            in: context
        )
        context.restoreGState()

        context.strokeEllipse(in: targetRect)
    }

    /// The image rect that maps the source circle exactly onto the target
    /// circle when drawn beneath the target clip.
    static func magnifierDestinationRect(
        imageSize: CGSize,
        geometry: Annotation.MagnifierGeometry
    ) -> CGRect {
        let scale = geometry.targetRadius / max(geometry.sourceRadius, 0.1)
        return CGRect(
            x: geometry.targetCenter.x - geometry.sourceCenter.x * scale,
            y: geometry.targetCenter.y - geometry.sourceCenter.y * scale,
            width: imageSize.width * scale,
            height: imageSize.height * scale
        )
    }

    // MARK: - Helpers

    /// Destination rect for magnifying the base image around `lensCenter`.
    static func zoomDestinationRect(imageSize: CGSize, lensCenter: CGPoint, factor: CGFloat) -> CGRect {
        CGRect(
            x: lensCenter.x - lensCenter.x * factor,
            y: lensCenter.y - lensCenter.y * factor,
            width: imageSize.width * factor,
            height: imageSize.height * factor
        )
    }

    /// Draws a CGImage upright in a y-down context.
    private static func drawImageUpright(_ image: CGImage, in rect: CGRect, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        context.restoreGState()
    }

    /// Renders text into an upright bitmap, then draws it as an image so the
    /// y-down annotation space never flips the glyphs.
    private static func textImage(_ string: String, font: NSFont, color: NSColor) -> CGImage? {
        guard !string.isEmpty else { return nil }
        let attributed = NSAttributedString(
            string: string,
            attributes: [.font: font, .foregroundColor: color]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        let width = max(Int(ceil(CTLineGetTypographicBounds(line, nil, nil, nil))), 1)
        let ascent = ceil(font.ascender)
        let descent = ceil(-font.descender)
        let leading = ceil(max(font.leading, 0))
        let height = max(Int(ascent + descent + leading), 1)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 0, y: descent)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    private static func drawTextImage(
        _ string: String,
        font: NSFont,
        color: NSColor,
        at origin: CGPoint,
        in context: CGContext
    ) {
        guard let image = textImage(string, font: font, color: color) else { return }
        drawImageUpright(
            image,
            in: CGRect(
                origin: origin,
                size: CGSize(width: image.width, height: image.height)
            ),
            in: context
        )
    }

    private static func blurredImage(
        for annotation: Annotation,
        image: CGImage
    ) -> (CGImage, CGRect)? {
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = annotation.bounds.intersection(imageBounds)
        guard rect.width >= 1, rect.height >= 1 else { return nil }

        let key = "\(ObjectIdentifier(image))-\(annotation.id.uuidString)-\(annotation.blurRadius)-\(rect)-\(image.width)x\(image.height)" as NSString
        if let cached = blurCache.object(forKey: key) {
            return (cached, rect)
        }

        // Core Image uses a bottom-left origin; annotations are y down.
        let crop = CGRect(
            x: rect.minX,
            y: CGFloat(image.height) - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        // Keep the infinite edge-extended extent through the blur, then crop.
        // Cropping first would discard the pixels just outside the rect and the
        // blur would fade to transparent at its own edge.
        let blurred = CIImage(cgImage: image)
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: annotation.blurRadius])
            .cropped(to: crop)
        guard let output = ciContext.createCGImage(blurred, from: crop) else { return nil }

        blurCache.setObject(
            output,
            forKey: key,
            cost: output.bytesPerRow * output.height
        )
        return (output, rect)
    }

    private static func apply(_ annotation: Annotation, to context: CGContext) {
        let color = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
        let alpha = color.alphaComponent * annotation.opacity
        context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        context.setFillColor(color.withAlphaComponent(alpha).cgColor)
        context.setLineWidth(annotation.lineWidth)
    }
}
