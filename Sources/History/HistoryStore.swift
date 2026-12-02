import CoreGraphics
import Foundation
import ImageIO

/// File-backed screenshot history (spec §5).
///
/// Each entry is a flattened sRGB PNG at `<uuid>.png` and a metadata sidecar at
/// `<uuid>.json`, inside an injectable directory. Entries are kept newest first
/// and pruned oldest-first, files included. Files that cannot be decoded, and
/// JSON without a matching PNG, are ignored on launch; a PNG without JSON is
/// left alone.
@MainActor
final class HistoryStore {
    enum StoreError: Swift.Error {
        case encodingFailed
        case writeFailed(URL, underlying: Swift.Error)
    }

    let directory: URL
    /// Newest first; equal creation dates tie-break by descending `id`.
    private(set) var entries: [HistoryEntry]
    let limit: Int

    private let thumbnails = NSCache<NSString, CGImage>()
    /// Thumbnail cache keys per entry, so every size can be invalidated.
    private var thumbnailKeys: [UUID: Set<String>] = [:]

    init(directory: URL, limit: Int = 200) {
        self.directory = directory
        self.limit = limit
        entries = []
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        entries = Self.loadEntries(in: directory)
        // Launching is not the place to fail; an over-limit directory is
        // merely trimmed as far as the file system allows.
        try? prune(limit: limit)
    }

    // MARK: - Mutations

    /// Stores `image` as a new entry at the head of the list. Throws only when
    /// the entry itself cannot be written; a prune failure keeps the entry.
    @discardableResult
    func insert(image: CGImage, kind: CaptureKind, date: Date = Date()) throws -> HistoryEntry {
        let normalized = ImageIO.sRGB(image)
        let entry = HistoryEntry(
            id: UUID(),
            createdAt: date,
            kind: kind,
            pixelWidth: normalized.width,
            pixelHeight: normalized.height,
            editedAt: nil
        )
        try write(image: normalized, as: entry)
        entries.insert(entry, at: 0)
        try? prune(limit: limit)
        return entry
    }

    /// Replaces an entry's image and marks it edited at `date`, keeping its
    /// identity and creation date. Unknown entries are ignored.
    func updateImage(entryID: UUID, image: CGImage, date: Date = Date()) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let normalized = ImageIO.sRGB(image)
        var entry = entries[index]
        entry.pixelWidth = normalized.width
        entry.pixelHeight = normalized.height
        entry.editedAt = date
        try write(image: normalized, as: entry)
        entries[index] = entry
        invalidateThumbnails(for: entryID)
    }

    /// Removes an entry and both of its files. Unknown entries are ignored.
    func delete(entryID: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        try removeFileIfPresent(pngURL(for: entryID))
        try removeFileIfPresent(jsonURL(for: entryID))
        entries.remove(at: index)
        invalidateThumbnails(for: entryID)
    }

    /// Deletes the oldest entries beyond `limit`, files included.
    func prune(limit: Int) throws {
        while entries.count > limit, let entry = entries.last {
            try removeFileIfPresent(pngURL(for: entry.id))
            try removeFileIfPresent(jsonURL(for: entry.id))
            entries.removeLast()
            invalidateThumbnails(for: entry.id)
        }
    }

    // MARK: - Images

    /// Decodes an entry's PNG; nil when the file is missing or corrupt.
    func image(for entryID: UUID) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(pngURL(for: entryID) as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A cached thumbnail capped at `maxPixelSize` on its longest side.
    func thumbnail(for entryID: UUID, maxPixelSize: Int = 400) -> CGImage? {
        let key = Self.thumbnailKey(for: entryID, maxPixelSize: maxPixelSize)
        if let cached = thumbnails.object(forKey: key as NSString) {
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(pngURL(for: entryID) as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        thumbnails.setObject(image, forKey: key as NSString)
        thumbnailKeys[entryID, default: []].insert(key)
        return image
    }

    // MARK: - Files

    private func write(image: CGImage, as entry: HistoryEntry) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = ImageIO.pngData(image) else {
            throw StoreError.encodingFailed
        }
        let png = pngURL(for: entry.id)
        let json = jsonURL(for: entry.id)
        do {
            try data.write(to: png, options: .atomic)
        } catch {
            throw StoreError.writeFailed(png, underlying: error)
        }
        do {
            try Self.makeEncoder().encode(entry).write(to: json, options: .atomic)
        } catch {
            throw StoreError.writeFailed(json, underlying: error)
        }
    }

    private func removeFileIfPresent(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain
                && error.code == CocoaError.fileNoSuchFile.rawValue {
            return
        }
    }

    private func pngURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).png")
    }

    private func jsonURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).json")
    }

    private static func pngURL(for entryID: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).png")
    }

    // MARK: - Cache

    private static func thumbnailKey(for entryID: UUID, maxPixelSize: Int) -> String {
        "\(entryID.uuidString)#\(maxPixelSize)"
    }

    private func invalidateThumbnails(for entryID: UUID) {
        guard let keys = thumbnailKeys.removeValue(forKey: entryID) else { return }
        for key in keys {
            thumbnails.removeObject(forKey: key as NSString)
        }
    }

    // MARK: - Loading

    private static func loadEntries(in directory: URL) -> [HistoryEntry] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let decoder = makeDecoder()
        var loaded: [HistoryEntry] = []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let entry = try? decoder.decode(HistoryEntry.self, from: data),
                  url.deletingPathExtension().lastPathComponent == entry.id.uuidString,
                  FileManager.default.fileExists(atPath: pngURL(for: entry.id, in: directory).path)
            else {
                continue
            }
            loaded.append(entry)
        }
        return loaded.sorted(by: isNewer)
    }

    private static func isNewer(_ lhs: HistoryEntry, _ rhs: HistoryEntry) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString > rhs.id.uuidString
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
