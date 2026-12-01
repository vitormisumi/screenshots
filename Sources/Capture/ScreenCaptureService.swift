import AppKit
import ScreenCaptureKit

struct CapturedFrame {
    let image: CGImage
    let kind: CaptureKind
    let display: SCDisplay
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

        let image = try await captureDisplay(display, in: content)
        return CapturedFrame(
            image: image,
            kind: .screen,
            display: display,
            scale: Self.scale(for: display)
        )
    }

    /// Captures the display and crops `area` (display-local AppKit points) out
    /// of it at device pixels.
    func capture(area: CGRect, in display: SCDisplay, scale: CGFloat) async throws -> CGImage {
        let content = try await shareableContent()
        let full = try await captureDisplay(display, in: content)
        let pixels = ScreenGeometry.pixelRect(
            area,
            displayHeight: display.frame.height,
            scale: scale
        )
        guard let cropped = full.cropping(to: pixels) else {
            throw ScreenCaptureError.emptyCapture
        }
        return ImageIO.sRGB(cropped)
    }

    /// Captures a single window without its shadow.
    func capture(window: SCWindow, scale: CGFloat) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((window.frame.width * scale).rounded())
        configuration.height = Int((window.frame.height * scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.scalesToFit = false
        configuration.ignoreShadowsSingleWindow = true

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return ImageIO.sRGB(image)
    }

    // MARK: - Internals

    private func captureDisplay(_ display: SCDisplay, in content: SCShareableContent) async throws -> CGImage {
        let filter = contentFilter(for: display, in: content)
        let configuration = streamConfiguration(for: display)
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return ImageIO.sRGB(image)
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

    private func streamConfiguration(for display: SCDisplay) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.scalesToFit = false
        return configuration
    }

    static func scale(for display: SCDisplay) -> CGFloat {
        guard display.frame.width > 0 else { return 1 }
        return CGFloat(display.width) / display.frame.width
    }
}
