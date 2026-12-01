import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image helpers shared by capture, the editor and history.
enum ImageIO {
    /// Redraws an image into a standard sRGB bitmap. Captures can arrive in the
    /// display's colour space (including wide gamut); every stored image is sRGB.
    static func sRGB(_ image: CGImage) -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return image
        }
        let width = image.width
        let height = image.height
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    static func pngData(_ image: CGImage) -> Data? {
        encode(image, as: .png)
    }

    static func tiffData(_ image: CGImage) -> Data? {
        encode(image, as: .tiff)
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        guard let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
