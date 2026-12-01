import XCTest

@testable import Screenshots

final class ScreenGeometryTests: XCTestCase {
    /// 1512 × 982 pt main display at the AppKit origin.
    private let main = ScreenFrame(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))

    /// Same-size display above the main one, in AppKit coordinates.
    private let above = ScreenFrame(displayID: 2, frame: CGRect(x: 0, y: 982, width: 1512, height: 982))

    /// 2560 × 1440 display to the right with tops aligned: its AppKit frame
    /// extends below the main display because it is taller.
    private let right = ScreenFrame(displayID: 3, frame: CGRect(x: 1512, y: -458, width: 2560, height: 1440))

    // MARK: - AppKit display selection

    func testSelectsMainScreenBelowTheUpperDisplay() {
        XCTAssertEqual(ScreenGeometry.screenID(for: CGPoint(x: 100, y: 100), in: [main, above]), 1)
    }

    func testSelectsDisplayAboveTheMainScreen() {
        XCTAssertEqual(ScreenGeometry.screenID(for: CGPoint(x: 100, y: 1200), in: [main, above]), 2)
    }

    func testSelectsMismatchedHeightDisplayBesideMain() {
        // Inside the taller right display, both at main height and below it.
        XCTAssertEqual(ScreenGeometry.screenID(for: CGPoint(x: 2000, y: 100), in: [main, right]), 3)
        XCTAssertEqual(ScreenGeometry.screenID(for: CGPoint(x: 2000, y: -300), in: [main, right]), 3)
        XCTAssertEqual(ScreenGeometry.screenID(for: CGPoint(x: 100, y: 100), in: [main, right]), 1)
    }

    func testOffscreenPointUsesExplicitFallback() {
        let offscreen = CGPoint(x: 100, y: -300)
        XCTAssertNil(ScreenGeometry.screenID(for: offscreen, in: [main, right]))
        XCTAssertEqual(ScreenGeometry.screenID(for: offscreen, in: [main, right], fallback: 3), 3)
    }

    func testNoScreensReturnsNil() {
        XCTAssertNil(ScreenGeometry.screenID(for: .zero, in: []))
        XCTAssertNil(ScreenGeometry.display(for: .zero, in: [], displays: []))
    }

    // MARK: - Retina conversion

    func testRetinaOutputPixelsAreDoubleThePoints() {
        XCTAssertEqual(ScreenGeometry.pixelValue(1512, scale: 2), 3024)
        XCTAssertEqual(ScreenGeometry.pixelValue(982, scale: 2), 1964)
    }

    func testPixelValueNeverReturnsZero() {
        XCTAssertEqual(ScreenGeometry.pixelValue(0, scale: 2), 1)
        XCTAssertEqual(ScreenGeometry.pixelValue(100, scale: 0), 1)
    }

    func testNonRetinaPixelValueKeepsPoints() {
        XCTAssertEqual(ScreenGeometry.pixelValue(2560, scale: 1), 2560)
        XCTAssertEqual(ScreenGeometry.pixelValue(1440, scale: 1), 1440)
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

    // MARK: - Crop rect

    func testCropRectWithinTheImageIsUnchanged() {
        let area = CGRect(x: 100, y: 200, width: 300, height: 400)
        let image = CGRect(x: 0, y: 0, width: 3024, height: 1964)

        let crop = ScreenGeometry.cropRect(
            for: area,
            displayHeight: 982,
            scale: 2,
            imageBounds: image
        )

        XCTAssertEqual(crop, CGRect(x: 200, y: 764, width: 600, height: 800))
    }

    func testCropRectClampsToImageBounds() {
        // The area runs past the right edge and above the top of the display.
        let area = CGRect(x: 1400, y: 900, width: 200, height: 200)
        let image = CGRect(x: 0, y: 0, width: 3024, height: 1964)

        let crop = ScreenGeometry.cropRect(
            for: area,
            displayHeight: 982,
            scale: 2,
            imageBounds: image
        )

        // Unclamped: x 2800, y -236, 400 × 400.
        XCTAssertEqual(crop, CGRect(x: 2800, y: 0, width: 224, height: 164))
    }

    func testCropRectReturnsNilWhenEntirelyOutside() {
        let area = CGRect(x: -500, y: -500, width: 100, height: 100)

        XCTAssertNil(
            ScreenGeometry.cropRect(
                for: area,
                displayHeight: 982,
                scale: 2,
                imageBounds: CGRect(x: 0, y: 0, width: 3024, height: 1964)
            )
        )
    }

    func testCropRectRequiresPositiveArea() {
        let image = CGRect(x: 0, y: 0, width: 3024, height: 1964)

        XCTAssertNil(
            ScreenGeometry.cropRect(
                for: CGRect(x: 100, y: 200, width: 0, height: 0),
                displayHeight: 982,
                scale: 2,
                imageBounds: image
            )
        )
    }

    func testCropRectRequiresPositiveScale() {
        XCTAssertNil(
            ScreenGeometry.cropRect(
                for: CGRect(x: 100, y: 200, width: 300, height: 400),
                displayHeight: 982,
                scale: 0,
                imageBounds: CGRect(x: 0, y: 0, width: 3024, height: 1964)
            )
        )
    }

    // MARK: - Window coordinate mapping

    func testWindowRectMapsToDisplayLocalAppKitOnMainDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let window = CGRect(x: 100, y: 100, width: 300, height: 200)

        XCTAssertEqual(
            ScreenGeometry.appKitRect(forWindowFrame: window, displayFrame: display),
            CGRect(x: 100, y: 682, width: 300, height: 200)
        )
    }

    func testWindowRectMapsOnDisplayAboveMain() {
        // A display above the main one has a negative Quartz y origin.
        let display = CGRect(x: 0, y: -982, width: 1512, height: 982)
        let window = CGRect(x: 100, y: -800, width: 300, height: 200)

        XCTAssertEqual(
            ScreenGeometry.appKitRect(forWindowFrame: window, displayFrame: display),
            CGRect(x: 100, y: 600, width: 300, height: 200)
        )
    }

    func testWindowRectMapsOnDisplayBelowMain() {
        let display = CGRect(x: 0, y: 982, width: 1512, height: 982)
        let window = CGRect(x: 100, y: 1100, width: 300, height: 200)

        XCTAssertEqual(
            ScreenGeometry.appKitRect(forWindowFrame: window, displayFrame: display),
            CGRect(x: 100, y: 664, width: 300, height: 200)
        )
    }

    func testWindowRectMapsOnMismatchedHeightDisplayBesideMain() {
        // 2560 × 1440 display whose top is aligned with the 982 pt main screen.
        let display = CGRect(x: 1512, y: -458, width: 2560, height: 1440)
        let window = CGRect(x: 1600, y: -300, width: 400, height: 300)

        XCTAssertEqual(
            ScreenGeometry.appKitRect(forWindowFrame: window, displayFrame: display),
            CGRect(x: 88, y: 982, width: 400, height: 300)
        )
    }
}
