import AppKit
import XCTest

@testable import Screenshots

final class WindowComposerTests: XCTestCase {
    private let windowWidth = 100
    private let windowHeight = 60
    private let scale: CGFloat = 2

    func testTrimKeepsInputSizeAndRoundsCorners() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .trim, color: .white, scale: scale)

        XCTAssertEqual(output.width, windowWidth)
        XCTAssertEqual(output.height, windowHeight)
        XCTAssertEqual(pixel(output, x: 0, y: 0).a, 0)
        XCTAssertEqual(pixel(output, x: windowWidth - 1, y: windowHeight - 1).a, 0)
        XCTAssertEqual(pixel(output, x: windowWidth / 2, y: windowHeight / 2).a, 255)
    }

    func testTrimWithoutCornerRadiusKeepsSquareCorners() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(
            window: input,
            mode: .trim,
            color: .white,
            scale: scale,
            cornerRadius: 0
        )

        XCTAssertEqual(output.width, windowWidth)
        XCTAssertEqual(output.height, windowHeight)
        XCTAssertEqual(pixel(output, x: 0, y: 0).a, 255)
    }

    func testTransparentAdds32PointMarginsAt2x() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: scale)

        XCTAssertEqual(output.width, windowWidth + 64 * 2)
        XCTAssertEqual(output.height, windowHeight + 64 * 2)
        XCTAssertEqual(pixel(output, x: 0, y: 0).a, 0)
        XCTAssertEqual(pixel(output, x: output.width / 2, y: output.height / 2).a, 255)
    }

    func testTransparentShadowSurroundsTheWindow() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: scale)

        // 64 px margin; 16 px outside the window edge, mid height.
        let shadow = pixel(output, x: 48, y: output.height / 2)
        XCTAssertGreaterThan(shadow.a, 0)
        XCTAssertLessThan(shadow.a, 255)
    }

    func testSolidAdds48PointMarginsAt2x() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .solid, color: .white, scale: scale)

        XCTAssertEqual(output.width, windowWidth + 96 * 2)
        XCTAssertEqual(output.height, windowHeight + 96 * 2)
    }

    func testSolidFillsTheMarginWithTheBackgroundColour() throws {
        let input = try makeWindowImage()
        let fill = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1)

        let output = WindowComposer.compose(window: input, mode: .solid, color: fill, scale: scale)
        let corner = pixel(output, x: 0, y: 0)

        XCTAssertEqual(corner.a, 255)
        XCTAssertLessThanOrEqual(abs(corner.r - 51), 2)
        XCTAssertLessThanOrEqual(abs(corner.g - 102), 2)
        XCTAssertLessThanOrEqual(abs(corner.b - 229), 2)
    }

    func testMarginsScaleWithTheDisplayAt1x() throws {
        let input = try makeWindowImage()

        let transparent = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: 1)
        let solid = WindowComposer.compose(window: input, mode: .solid, color: .white, scale: 1)

        XCTAssertEqual(transparent.width, windowWidth + 32 * 2)
        XCTAssertEqual(transparent.height, windowHeight + 32 * 2)
        XCTAssertEqual(solid.width, windowWidth + 48 * 2)
        XCTAssertEqual(solid.height, windowHeight + 48 * 2)
    }

    func testCornerRadiusScalesWithTheDisplay() throws {
        // Trim has no margin, so (margin + 1, margin + 1) probes one pixel into
        // the corner. 1x: a 12 px radius on a 100 × 60 window; 2x: a 24 px
        // radius on the 200 × 120 captured window.
        let small = try makeWindowImage()
        let oneX = WindowComposer.compose(window: small, mode: .trim, color: .white, scale: 1)

        let large = try makeWindowImage(width: 200, height: 120)
        let twoX = WindowComposer.compose(window: large, mode: .trim, color: .white, scale: 2)

        XCTAssertEqual(pixel(oneX, x: 0 + 1, y: 0 + 1).a, 0)
        XCTAssertEqual(pixel(twoX, x: 0 + 1, y: 0 + 1).a, 0)

        // Five pixels in: inside the 12 pt radius at 1x, outside the scaled
        // 24 px radius at 2x. This pins the radius to points, times the scale.
        XCTAssertEqual(pixel(oneX, x: 0 + 5, y: 0 + 5).a, 255)
        XCTAssertEqual(pixel(twoX, x: 0 + 5, y: 0 + 5).a, 0)
    }

    func testShadowFallsBelowTheWindow() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: scale)
        let margin = 64

        let above = pixel(output, x: output.width / 2, y: margin / 2)
        let below = pixel(output, x: output.width / 2, y: output.height - margin / 2)

        XCTAssertEqual(above.a, 0)
        XCTAssertGreaterThan(below.a, 0)
        XCTAssertLessThan(below.a, 255)
    }

    func testWindowPixelsSurviveComposition() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: scale)
        let centre = pixel(output, x: output.width / 2, y: output.height / 2)

        XCTAssertEqual(centre.a, 255)
        XCTAssertGreaterThanOrEqual(centre.r, 250)
        XCTAssertLessThanOrEqual(centre.g, 5)
        XCTAssertLessThanOrEqual(centre.b, 5)
    }

    func testInvalidScaleReturnsTheWindowUnchanged() throws {
        let input = try makeWindowImage()

        let output = WindowComposer.compose(window: input, mode: .transparent, color: .white, scale: 0)

        XCTAssertTrue(output === input)
    }

    // MARK: - Helpers

    private struct Pixel {
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    private func makeWindowImage(
        width: Int? = nil,
        height: Int? = nil
    ) throws -> CGImage {
        let width = width ?? windowWidth
        let height = height ?? windowHeight
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    /// Reads a pixel from a top-down RGBA buffer (row 0 is the top of the image).
    private func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let index = (y * image.width + x) * 4
        return Pixel(
            r: Int(bytes[index]),
            g: Int(bytes[index + 1]),
            b: Int(bytes[index + 2]),
            a: Int(bytes[index + 3])
        )
    }
}
