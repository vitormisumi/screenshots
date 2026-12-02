import AppKit
import CoreGraphics

/// Writes a captured image to the pasteboard in the formats the spec lists.
enum PasteboardWriter {
    /// Clears `pasteboard` and writes the image as PNG and TIFF data.
    /// Returns `false` when either encoding or the pasteboard write fails.
    static func copy(_ image: CGImage, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let png = ImageIO.pngData(image),
              let tiff = ImageIO.tiffData(image) else {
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
