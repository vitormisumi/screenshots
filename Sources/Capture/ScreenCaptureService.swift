import AppKit
import ScreenCaptureKit

struct CapturedFrame {
    let image: CGImage
    let kind: CaptureKind
    let display: SCDisplay
    let scale: CGFloat
}

/// A display capture with the scale of the filter that produced it.
struct CapturedDisplay {
    let image: CGImage
    let scale: CGFloat
}

/// A window capture with the window filter's true point-to-pixel scale.
struct CapturedWindow {
    let image: CGImage
    let scale: CGFloat
}

enum ScreenCaptureError: LocalizedError {
    case noDisplayForPointer
    case emptyCapture

    var errorDescription: String? {
        switch self {
        case .noDisplayForPointer:
            return "Screenshots could not find the display under the pointer."
        case .emptyCapture:
            return "The capture produced an empty image."
        }
    }
}

/// ScreenCaptureKit-based screen capture. All images are normalised to sRGB and
/// this app's own windows are excluded from every capture.
@MainActor
final class ScreenCaptureService {
    func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// Captures the display under the mouse pointer at its native pixel size,
    /// without the cursor.
    func captureScreen() async throws -> CapturedFrame {
        let content = try await shareableContent()
        guard let (display, _) = ScreenGeometry.display(
            for: NSEvent.mouseLocation,
            in: NSScreen.screens,
            displays: content.displays
        ) else {
            throw ScreenCaptureError.noDisplayForPointer
        }

        let capture = try await capture(display: display, in: content)
        return CapturedFrame(
            image: capture.image,
            kind: .screen,
            display: display,
            scale: capture.scale
        )
    }

    /// Captures the display and crops `area` (display-local AppKit points) out
    /// of it at device pixels. The scale comes from the captured bitmap, not
    /// from the caller.
    func capture(area: CGRect, in display: SCDisplay) async throws -> CGImage {
        let content = try await shareableContent()
        let capture = try await capture(display: display, in: content)
        let image = capture.image

        guard display.frame.width > 0, image.width > 0 else {
            throw ScreenCaptureError.emptyCapture
        }
        let scale = CGFloat(image.width) / display.frame.width
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)

        guard let crop = ScreenGeometry.cropRect(
            for: area,
            displayHeight: display.frame.height,
            scale: scale,
            imageBounds: bounds
        ), let cropped = image.cropping(to: crop) else {
            throw ScreenCaptureError.emptyCapture
        }
        return ImageIO.sRGB(cropped)
    }

    /// Captures a single window without its shadow, at the window filter's true
    /// pixel scale.
    func capture(window: SCWindow) async throws -> CapturedWindow {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)

        let configuration = SCStreamConfiguration()
        configuration.width = ScreenGeometry.pixelValue(window.frame.width, scale: scale)
        configuration.height = ScreenGeometry.pixelValue(window.frame.height, scale: scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.scalesToFit = false
        configuration.ignoreShadowsSingleWindow = true

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return CapturedWindow(image: ImageIO.sRGB(image), scale: scale)
    }

    // MARK: - Internals

    /// Captures a specific display with already-resolved shareable content, so
    /// callers never have to resolve the display under the pointer twice.
    func capture(display: SCDisplay, in content: SCShareableContent) async throws -> CapturedDisplay {
        let filter = contentFilter(for: display, in: content)
        // SCDisplay dimensions are points; the filter knows the display's true
        // pixel scale, which SCStreamConfiguration's pixel dimensions need.
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = streamConfiguration(for: display, scale: scale)
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return CapturedDisplay(image: ImageIO.sRGB(image), scale: scale)
    }

    /// The display filter's point-to-pixel scale, matching what a capture of
    /// this display uses.
    func pointPixelScale(for display: SCDisplay, in content: SCShareableContent) -> CGFloat {
        CGFloat(contentFilter(for: display, in: content).pointPixelScale)
    }

    private func contentFilter(for display: SCDisplay, in content: SCShareableContent) -> SCContentFilter {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownApplications = content.applications.filter { application in
            application.processID == ownProcessID
                || (ownBundleID != nil && application.bundleIdentifier == ownBundleID)
        }
        return SCContentFilter(
            display: display,
            excludingApplications: ownApplications,
            exceptingWindows: []
        )
    }

    private func streamConfiguration(for display: SCDisplay, scale: CGFloat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = ScreenGeometry.pixelValue(CGFloat(display.width), scale: scale)
        configuration.height = ScreenGeometry.pixelValue(CGFloat(display.height), scale: scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.scalesToFit = false
        return configuration
    }
}
