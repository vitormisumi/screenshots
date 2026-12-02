import CoreGraphics
import Foundation

/// Writes a capture to a PNG file, choosing a collision-free name from the
/// settings template.
enum ScreenshotFileWriter {
    enum SaveError: Swift.Error {
        case encodingFailed
        case writeFailed(URL, underlying: Swift.Error)
    }

    /// Saves `image` as an sRGB PNG in `directory`, creating the directory when
    /// needed, and returns the written URL.
    static func save(
        _ image: CGImage,
        in directory: URL,
        template: String,
        kind: CaptureKind,
        date: Date = Date()
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let name = FilenameTemplate.sanitize(
            FilenameTemplate.render(template: template, kind: kind, date: date)
        )
        let url = FilenameTemplate.uniqueURL(in: directory, preferredName: name)

        guard let data = ImageIO.pngData(ImageIO.sRGB(image)) else {
            throw SaveError.encodingFailed
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw SaveError.writeFailed(url, underlying: error)
        }
        return url
    }
}
