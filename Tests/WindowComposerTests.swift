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

    // MARK: - Helpers

    private struct Pixel {
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    private func makeWindowImage() throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: windowWidth,
            height: windowHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        return try XCTUnwrap(context.makeImage())
    }

    /// Reads a pixel from a top-down RGBA buffer. The assertions use points that
    /// are symmetric in y, so buffer row order does not matter.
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
