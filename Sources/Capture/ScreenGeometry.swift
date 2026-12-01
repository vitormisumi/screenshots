import AppKit
import ScreenCaptureKit

/// The geometry of a display in both AppKit points and device pixels.
///
/// Pure value type so geometry decisions can be unit-tested without building an
/// `SCDisplay` (which ScreenCaptureKit does not allow).
struct DisplayDescriptor: Equatable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let pixelWidth: Int
    let pixelHeight: Int

    init(displayID: CGDirectDisplayID, frame: CGRect, pixelWidth: Int, pixelHeight: Int) {
        self.displayID = displayID
        self.frame = frame
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    init(display: SCDisplay) {
        self.init(
            displayID: display.displayID,
            frame: display.frame,
            pixelWidth: display.width,
            pixelHeight: display.height
        )
    }

    /// Device pixels per AppKit point (2 on Retina displays).
    var scale: CGFloat {
        guard frame.width > 0 else { return 1 }
        return CGFloat(pixelWidth) / frame.width
    }
}

enum ScreenGeometry {
    /// The display whose AppKit frame contains `point`, falling back to
    /// `fallback` and then to the first display.
    static func descriptor(
        for point: CGPoint,
        in descriptors: [DisplayDescriptor],
        fallback: DisplayDescriptor?
    ) -> DisplayDescriptor? {
        if let hit = descriptors.first(where: { $0.frame.contains(point) }) {
            return hit
        }
        return fallback ?? descriptors.first
    }

    /// Matches the mouse display by `SCDisplay.displayID` / `NSScreenNumber`,
    /// falling back to the main screen.
    static func display(
        for point: CGPoint,
        in screens: [NSScreen],
        displays: [SCDisplay]
    ) -> (SCDisplay, NSScreen)? {
        let descriptors = displays.map(DisplayDescriptor.init(display:))
        let mainScreen = NSScreen.main
        let fallback = mainScreen.flatMap { screen in
            descriptors.first { $0.displayID == screen.displayID }
        }

        guard let chosen = descriptor(for: point, in: descriptors, fallback: fallback),
              let display = displays.first(where: { $0.displayID == chosen.displayID }) else {
            return nil
        }

        let screen = screens.first(where: { $0.displayID == chosen.displayID })
            ?? mainScreen
            ?? screens.first
        guard let screen else { return nil }
        return (display, screen)
    }

    /// Converts an AppKit rect in display-local points (bottom-left origin) to
    /// a top-left-origin crop rect in device pixels.
    static func pixelRect(_ rect: CGRect, displayHeight: CGFloat, scale: CGFloat) -> CGRect {
        let rect = rect.standardized
        return CGRect(
            x: (rect.minX * scale).rounded(),
            y: ((displayHeight - rect.maxY) * scale).rounded(),
            width: (rect.width * scale).rounded(),
            height: (rect.height * scale).rounded()
        )
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
