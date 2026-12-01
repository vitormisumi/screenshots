import CoreGraphics
import ImageIO
import XCTest

@testable import Screenshots

final class ImageIOTests: XCTestCase {
    func testSRGBNormalisesWideGamutImage() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let source = try XCTUnwrap(makeImage(width: 40, height: 24, colorSpace: p3))

        let normalized = ImageIO.sRGB(source)

        XCTAssertEqual(normalized.width, 40)
        XCTAssertEqual(normalized.height, 24)
        XCTAssertEqual(normalized.colorSpace?.name as String?, CGColorSpace.sRGB as String?)
    }

    func testSRGBKeepsAnAlreadySRGBImageStable() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = try XCTUnwrap(makeImage(width: 7, height: 5, colorSpace: sRGB))

        let normalized = ImageIO.sRGB(source)

        XCTAssertEqual(normalized.width, 7)
        XCTAssertEqual(normalized.height, 5)
        XCTAssertEqual(normalized.colorSpace?.name as String?, CGColorSpace.sRGB as String?)
    }

    func testPNGDataRoundTripPreservesDimensions() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = try XCTUnwrap(makeImage(width: 32, height: 18, colorSpace: sRGB))

        let data = try XCTUnwrap(ImageIO.pngData(source))
        let decoded = try XCTUnwrap(decode(data))

        XCTAssertEqual(decoded.width, 32)
        XCTAssertEqual(decoded.height, 18)
    }

    func testPNGDataWritesAReadableFileInTemporaryDirectory() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = try XCTUnwrap(makeImage(width: 12, height: 9, colorSpace: sRGB))
        let data = try XCTUnwrap(ImageIO.pngData(source))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("imageio-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)

        let decodedSource = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decodedSource, 0, nil))
        XCTAssertEqual(decoded.width, 12)
        XCTAssertEqual(decoded.height, 9)
    }

    func testTIFFDataIsProduced() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = try XCTUnwrap(makeImage(width: 6, height: 4, colorSpace: sRGB))

        let data = try XCTUnwrap(ImageIO.tiffData(source))
        let decoded = try XCTUnwrap(decode(data))

        XCTAssertFalse(data.isEmpty)
        XCTAssertEqual(decoded.width, 6)
        XCTAssertEqual(decoded.height, 4)
    }

    // MARK: - Helpers

    private func makeImage(width: Int, height: Int, colorSpace: CGColorSpace) -> CGImage? {
        guard let context = CGContext(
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
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
