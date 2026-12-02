import CoreGraphics
import Foundation

/// Writes a capture to a PNG file, choosing a collision-free name from the
/// settings template.
enum ScreenshotFileWriter {
    enum SaveError: Swift.Error {
        case encodingFailed
        case writeFailed(URL, underlying: Swift.Error)
    }

    /// How many collision retries a single save makes when another process
    /// creates the chosen file between the existence check and the write.
    private static let maxWriteAttempts = 100

    /// Saves `image` as an sRGB PNG in `directory`, creating the directory when
    /// needed, and returns the written URL.
    ///
    /// `fileExists` is injectable so the collision rule and the check-then-write
    /// race can be tested without racing a real writer.
    static func save(
        _ image: CGImage,
        in directory: URL,
        template: String,
        kind: CaptureKind,
        date: Date = Date(),
        fileExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let name = FilenameTemplate.sanitize(
            FilenameTemplate.render(template: template, kind: kind, date: date)
        )

        guard let data = ImageIO.pngData(ImageIO.sRGB(image)) else {
            throw SaveError.encodingFailed
        }

        var attempts = 0
        while true {
            let url = FilenameTemplate.uniqueURL(
                in: directory,
                preferredName: name,
                fileExists: fileExists
            )
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as NSError
                where error.domain == NSCocoaErrorDomain
                    && error.code == CocoaError.fileWriteFileExists.rawValue {
                attempts += 1
                guard attempts < maxWriteAttempts else {
                    throw SaveError.writeFailed(url, underlying: error)
                }
            } catch {
                throw SaveError.writeFailed(url, underlying: error)
            }
        }
    }
}
