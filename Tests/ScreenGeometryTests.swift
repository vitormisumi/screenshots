import XCTest

@testable import Screenshots

final class ScreenGeometryTests: XCTestCase {
    /// 1512 pt wide, 3024 px: a 2× Retina display.
    private let builtIn = DisplayDescriptor(
        displayID: 1,
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        pixelWidth: 3024,
        pixelHeight: 1964
    )

    /// 2560 pt wide, 2560 px: a 1× external display to the right.
    private let external = DisplayDescriptor(
        displayID: 2,
        frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        pixelWidth: 2560,
        pixelHeight: 1440
    )

    // MARK: - Scale

    func testScaleIsPixelWidthOverFrameWidth() {
        XCTAssertEqual(builtIn.scale, 2, accuracy: 0.0001)
        XCTAssertEqual(external.scale, 1, accuracy: 0.0001)
    }

    func testZeroWidthFrameFallsBackToOne() {
        let degenerate = DisplayDescriptor(displayID: 9, frame: .zero, pixelWidth: 0, pixelHeight: 0)

        XCTAssertEqual(degenerate.scale, 1, accuracy: 0.0001)
    }

    // MARK: - Display under a point

    func testChoosesDisplayContainingPoint() {
        XCTAssertEqual(
            ScreenGeometry.descriptor(for: CGPoint(x: 10, y: 10), in: [builtIn, external], fallback: nil),
            builtIn
        )
        XCTAssertEqual(
            ScreenGeometry.descriptor(for: CGPoint(x: 2000, y: 900), in: [builtIn, external], fallback: nil),
            external
        )
    }

    func testOffscreenPointUsesExplicitFallback() {
        XCTAssertEqual(
            ScreenGeometry.descriptor(for: CGPoint(x: -5000, y: -5000), in: [builtIn, external], fallback: external),
            external
        )
    }

    func testOffscreenPointWithoutFallbackUsesFirstDisplay() {
        XCTAssertEqual(
            ScreenGeometry.descriptor(for: CGPoint(x: -5000, y: -5000), in: [builtIn, external], fallback: nil),
            builtIn
        )
    }

    func testNoDescriptorsReturnsNil() {
        XCTAssertNil(ScreenGeometry.descriptor(for: .zero, in: [], fallback: nil))
        XCTAssertNil(ScreenGeometry.display(for: .zero, in: [], displays: []))
    }

    // MARK: - Pixel rect

    func testPixelRectConvertsBottomLeftPointsToTopLeftPixelsAt2x() {
        let rect = CGRect(x: 100, y: 200, width: 300, height: 400)

        let pixels = ScreenGeometry.pixelRect(rect, displayHeight: 982, scale: 2)

        // y = (982 - (200 + 400)) * 2 = 764
        XCTAssertEqual(pixels, CGRect(x: 200, y: 764, width: 600, height: 800))
    }

    func testPixelRectAtOneXKeepsPointSizes() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)

        let pixels = ScreenGeometry.pixelRect(rect, displayHeight: 1440, scale: 1)

        XCTAssertEqual(pixels, CGRect(x: 10, y: 1380, width: 30, height: 40))
    }

    func testPixelRectRoundsToWholePixels() {
        let rect = CGRect(x: 10.4, y: 20.6, width: 100.4, height: 50.2)

        let pixels = ScreenGeometry.pixelRect(rect, displayHeight: 1000, scale: 2)

        XCTAssertEqual(pixels, CGRect(x: 21, y: 1858, width: 201, height: 100))
    }

    func testPixelRectStandardisesNegativeSizes() {
        let rect = CGRect(x: 50, y: 60, width: -10, height: -20)

        let pixels = ScreenGeometry.pixelRect(rect, displayHeight: 100, scale: 1)

        XCTAssertEqual(pixels, CGRect(x: 40, y: 40, width: 10, height: 20))
    }
}
