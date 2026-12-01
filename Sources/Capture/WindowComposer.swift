import AppKit
import CoreGraphics

/// Composes a captured window bitmap onto a background. Pure Core Graphics:
/// no ScreenCaptureKit types, so every mode is unit-testable.
enum WindowComposer {
    /// - Parameters:
    ///   - window: the window bitmap at device pixels, without its system shadow.
    ///   - mode: `transparent`, `solid` or `trim` (spec §3).
    ///   - color: the solid background colour; ignored by the other modes.
    ///   - scale: display points to device pixels.
    ///   - cornerRadius: corner radius in points; 0 for non-standard windows.
    static func compose(
        window: CGImage,
        mode: WindowBackground,
        color: NSColor,
        scale: CGFloat,
        cornerRadius: CGFloat = 12
    ) -> CGImage {
        guard scale > 0 else {
            return window
        }
        let marginPoints: CGFloat = {
            switch mode {
            case .trim: return 0
            case .transparent: return 32
            case .solid: return 48
            }
        }()
        let margin = Int((marginPoints * scale).rounded())
        let width = window.width + margin * 2
        let height = window.height + margin * 2

        guard width > 0,
              height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return window
        }

        if mode == .solid {
            let fill = color.usingColorSpace(.sRGB) ?? color
            context.setFillColor(fill.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }

        let radius = min(cornerRadius * scale, CGFloat(min(window.width, window.height)) / 2)
        let roundedWindow = roundedImage(window, radius: radius)
        let windowRect = CGRect(x: margin, y: margin, width: window.width, height: window.height)

        if mode == .trim {
            context.draw(roundedWindow, in: windowRect)
        } else {
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -8 * scale),
                blur: 24 * scale,
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35)
            )
            context.draw(roundedWindow, in: windowRect)
            context.restoreGState()
        }

        return context.makeImage() ?? window
    }

    private static func roundedImage(_ image: CGImage, radius: CGFloat) -> CGImage {
        guard radius > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(path)
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }
}
