import AppKit
import ScreenCaptureKit

/// An AppKit screen frame paired with the `CGDirectDisplayID` it belongs to.
///
/// AppKit frames use a bottom-left origin; `SCDisplay.frame` is Quartz
/// (top-left origin), so display selection must not mix the two.
struct ScreenFrame: Equatable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
}

/// A display's geometry in AppKit points and device pixels. Constructed with
/// explicit pixel dimensions: `SCDisplay.width/height` are points, not pixels.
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

    /// Device pixels per AppKit point (2 on Retina displays).
    var scale: CGFloat {
        guard frame.width > 0 else { return 1 }
        return CGFloat(pixelWidth) / frame.width
    }
}

enum ScreenGeometry {
    /// The display whose AppKit frame contains `point`, or `fallback` when no
    /// screen contains it.
    static func screenID(
        for point: CGPoint,
        in screens: [ScreenFrame],
        fallback: CGDirectDisplayID? = nil
    ) -> CGDirectDisplayID? {
        if let hit = screens.first(where: { $0.frame.contains(point) }) {
            return hit.displayID
        }
        return fallback
    }

    /// Matches the mouse display by `SCDisplay.displayID` / `NSScreenNumber`.
    /// Points come in AppKit coordinates and are tested against `NSScreen.frame`;
    /// the matching `SCDisplay` is then looked up by display ID.
    static func display(
        for point: CGPoint,
        in screens: [NSScreen],
        displays: [SCDisplay]
    ) -> (SCDisplay, NSScreen)? {
        let screenFrames = screens.compactMap { screen -> ScreenFrame? in
            guard let displayID = screen.displayID else { return nil }
            return ScreenFrame(displayID: displayID, frame: screen.frame)
        }
        let fallbackID = NSScreen.main?.displayID ?? screenFrames.first?.displayID

        guard let chosenID = screenID(for: point, in: screenFrames, fallback: fallbackID) else {
            return nil
        }
        guard let display = displays.first(where: { $0.displayID == chosenID }) ?? displays.first else {
            return nil
        }
        guard let screen = screens.first(where: { $0.displayID == chosenID })
            ?? NSScreen.main
            ?? screens.first else {
            return nil
        }
        return (display, screen)
    }

    /// Converts points to whole device pixels, never below one.
    static func pixelValue(_ points: CGFloat, scale: CGFloat) -> Int {
        guard scale > 0 else { return 1 }
        return max(1, Int((points * scale).rounded()))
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

    /// The pixel crop for an AppKit area, clamped to the captured image.
    /// Returns nil when the scale is invalid or nothing positive remains.
    static func cropRect(
        for rect: CGRect,
        displayHeight: CGFloat,
        scale: CGFloat,
        imageBounds: CGRect
    ) -> CGRect? {
        guard scale > 0, imageBounds.width >= 1, imageBounds.height >= 1 else { return nil }

        let pixels = pixelRect(rect, displayHeight: displayHeight, scale: scale)
        let clamped = pixels.intersection(imageBounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { return nil }
        return clamped
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
