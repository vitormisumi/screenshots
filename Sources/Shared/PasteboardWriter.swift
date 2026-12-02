import AppKit
import CoreGraphics

/// Writes a captured image to the pasteboard in the formats the spec lists.
enum PasteboardWriter {
    /// Clears `pasteboard` and writes the image as PNG and TIFF data.
    /// Returns `false` when either encoding or the pasteboard write fails.
    static func copy(_ image: CGImage, to pasteboard: NSPasteboard = .general) -> Bool {
        let normalized = ImageIO.sRGB(image)
        guard let png = ImageIO.pngData(normalized),
              let tiff = ImageIO.tiffData(normalized) else {
            return false
        }

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png),
              item.setData(tiff, forType: .tiff) else {
            return false
        }
        return pasteboard.writeObjects([item])
    }
}
