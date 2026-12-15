import CoreGraphics
import Foundation
import ImageIO
import Observation

/// File-backed screenshot history (spec §5).
///
/// Each entry is a flattened sRGB PNG at `<uuid>.png`, a metadata sidecar at
/// `<uuid>.json`, and, once edited, the original unannotated image at
/// `<uuid>.base.png`, inside an injectable directory. Entries are kept newest
/// first and pruned oldest-first, files included. Loading checks only that the
/// sidecar decodes, that its filename names the same id, and that the PNG
/// exists: a corrupt PNG with a valid sidecar still loads its entry, and
/// `image(for:)` returns nil. JSON without a matching PNG is ignored; a PNG or
/// base PNG without JSON is left alone.
///
/// Each file is written atomically, and a failed write either restores the
/// previous files (`updateImage`, `updateEdit`) or removes the files it just
/// wrote (`insert`), but the set is not one transaction across files: a crash
/// between writes, or a failed restore, can leave files that describe different
/// images.
@MainActor
@Observable
final class HistoryStore {
    enum StoreError: Swift.Error {
        case encodingFailed
        case writeFailed(URL, underlying: Swift.Error)
    }

    /// Roughly 200 thumbnails at 400 px, or a much larger number of small ones.
    private static let thumbnailCacheCostLimit = 64 * 1024 * 1024

    let directory: URL
    /// Newest first; equal creation dates tie-break by descending `id`.
    private(set) var entries: [HistoryEntry]
    let limit: Int

    @ObservationIgnored private let thumbnails: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = HistoryStore.thumbnailCacheCostLimit
        return cache
    }()
    /// Thumbnail cache keys per entry, so every size can be invalidated.
    @ObservationIgnored private var thumbnailKeys: [UUID: Set<String>] = [:]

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

    /// Stores `image` as a new entry in newest-first order. Throws only when the
    /// entry itself cannot be written; a prune failure keeps the entry.
    @discardableResult
    func insert(image: CGImage, kind: CaptureKind, date: Date = Date()) throws -> HistoryEntry {
        try insert(image: image, kind: kind, date: date, id: UUID())
    }

    /// Seam for callers (and tests) that need to know the id up front.
    @discardableResult
    func insert(image: CGImage, kind: CaptureKind, date: Date, id: UUID) throws -> HistoryEntry {
        let normalized = ImageIO.sRGB(image)
        let entry = HistoryEntry(
            id: id,
            createdAt: date,
            kind: kind,
            pixelWidth: normalized.width,
            pixelHeight: normalized.height,
            editedAt: nil
        )
        try write(image: normalized, as: entry)
        insertInOrder(entry)
        try? prune(limit: limit)
        return entry
    }

    /// Replaces an entry's image and marks it edited at `date`, keeping its
    /// identity and creation date. Unknown entries are ignored. Thumbnails are
    /// invalidated even when the write fails, so the cache cannot outlive a
    /// rolled-back edit.
    func updateImage(entryID: UUID, image: CGImage, date: Date = Date()) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let normalized = ImageIO.sRGB(image)
        var entry = entries[index]
        entry.pixelWidth = normalized.width
        entry.pixelHeight = normalized.height
        entry.editedAt = date
        defer { invalidateThumbnails(for: entryID) }
        try write(image: normalized, as: entry)
        entries[index] = entry
    }

    /// Saves an edit: replaces the flattened image, stores the editable
    /// annotations, and lazily writes the original unannotated `baseImage` to
    /// `<uuid>.base.png` when the entry has no readable base image yet. Unknown
    /// entries are ignored. A failed write restores the previous flattened image
    /// and previous base image (or removes the base image it just created) and
    /// leaves the in-memory entry untouched. Thumbnails are invalidated even on
    /// failure.
    func updateEdit(
        entryID: UUID,
        flattenedImage: CGImage,
        baseImage: CGImage,
        annotations: [Annotation],
        date: Date = Date()
    ) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let normalized = ImageIO.sRGB(flattenedImage)
        var entry = entries[index]
        entry.pixelWidth = normalized.width
        entry.pixelHeight = normalized.height
        entry.editedAt = date
        entry.annotations = annotations
        defer { invalidateThumbnails(for: entryID) }
        let baseNeedsWrite = self.baseImage(for: entryID) == nil
        try write(
            image: normalized,
            as: entry,
            baseImage: baseNeedsWrite ? baseImage : nil
        )
        entries[index] = entry
    }

    /// Removes an entry and its files. Unknown entries are ignored. The
    /// in-memory entry goes even when a file cannot be removed.
    func delete(entryID: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        defer {
            entries.remove(at: index)
            invalidateThumbnails(for: entryID)
        }
        var failure: Swift.Error?
        do {
            try removeFileIfPresent(jsonURL(for: entryID))
        } catch {
            failure = error
        }
        do {
            try removeFileIfPresent(pngURL(for: entryID))
        } catch {
            failure = failure ?? error
        }
        do {
            try removeFileIfPresent(baseURL(for: entryID))
        } catch {
            failure = failure ?? error
        }
        if let failure {
            throw failure
        }
    }

    /// Removes every entry and all of its files. Every file removal is
    /// attempted even when one fails; the in-memory entries and their cached
    /// thumbnails are cleared regardless, and the first removal error is thrown
    /// at the end. An empty store is a no-op.
    func deleteAll() throws {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        entries.removeAll()
        for id in ids {
            invalidateThumbnails(for: id)
        }

        var failure: Swift.Error?
        for id in ids {
            do {
                try removeFileIfPresent(pngURL(for: id))
            } catch {
                failure = failure ?? error
            }
            do {
                try removeFileIfPresent(jsonURL(for: id))
            } catch {
                failure = failure ?? error
            }
            do {
                try removeFileIfPresent(baseURL(for: id))
            } catch {
                failure = failure ?? error
            }
        }
        if let failure {
            throw failure
        }
    }

    /// Deletes the oldest entries beyond `limit`, files included. Every file
    /// removal is attempted and each over-limit entry is dropped from memory
    /// with its cached thumbnails even when a file cannot be removed; the first
    /// removal error is thrown after the loop.
    func prune(limit: Int) throws {
        var failure: Swift.Error?
        while entries.count > limit, let entry = entries.last {
            do {
                try removeFileIfPresent(pngURL(for: entry.id))
            } catch {
                failure = failure ?? error
            }
            do {
                try removeFileIfPresent(jsonURL(for: entry.id))
            } catch {
                failure = failure ?? error
            }
            do {
                try removeFileIfPresent(baseURL(for: entry.id))
            } catch {
                failure = failure ?? error
            }
            entries.removeLast()
            invalidateThumbnails(for: entry.id)
        }
        if let failure {
            throw failure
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

    /// Decodes an entry's original unannotated PNG; nil before the first edit
    /// and when the file is missing or corrupt.
    func baseImage(for entryID: UUID) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(baseURL(for: entryID) as CFURL, nil) else {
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
        thumbnails.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        thumbnailKeys[entryID, default: []].insert(key)
        return image
    }

    // MARK: - Files

    /// Encodes every file before touching disk. `baseImage` is written only
    /// when an edit needs to create a base image. When a later write fails, the
    /// previous PNG and base PNG are restored (or newly created files removed),
    /// so the caller never observes new images beside old metadata.
    private func write(image: CGImage, as entry: HistoryEntry, baseImage: CGImage? = nil) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let pngData = ImageIO.pngData(image) else {
            throw StoreError.encodingFailed
        }
        let basePNGData: Data?
        if let baseImage {
            guard let data = ImageIO.pngData(ImageIO.sRGB(baseImage)) else {
                throw StoreError.encodingFailed
            }
            basePNGData = data
        } else {
            basePNGData = nil
        }
        let jsonData: Data
        do {
            jsonData = try Self.makeEncoder().encode(entry)
        } catch {
            throw StoreError.encodingFailed
        }
        let png = pngURL(for: entry.id)
        let base = baseURL(for: entry.id)
        let json = jsonURL(for: entry.id)
        let previousPNG = try? Data(contentsOf: png)
        let previousBase = basePNGData == nil ? nil : try? Data(contentsOf: base)
        do {
            try pngData.write(to: png, options: .atomic)
        } catch {
            throw StoreError.writeFailed(png, underlying: error)
        }
        if let basePNGData {
            do {
                try basePNGData.write(to: base, options: .atomic)
            } catch {
                restore(previousPNG, to: png)
                throw StoreError.writeFailed(base, underlying: error)
            }
        }
        do {
            try jsonData.write(to: json, options: .atomic)
        } catch {
            restore(previousPNG, to: png)
            if basePNGData != nil {
                restore(previousBase, to: base)
            }
            throw StoreError.writeFailed(json, underlying: error)
        }
    }

    private func restore(_ previous: Data?, to url: URL) {
        if let previous {
            try? previous.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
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

    private func baseURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).base.png")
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

    private func insertInOrder(_ entry: HistoryEntry) {
        let index = entries.firstIndex { !Self.isNewer($0, entry) } ?? entries.endIndex
        entries.insert(entry, at: index)
    }

    private static func isNewer(_ lhs: HistoryEntry, _ rhs: HistoryEntry) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString > rhs.id.uuidString
    }

    // Formatters are used only from the main actor, including inside the
    // synchronous date strategies below; the JSON strategy closures are
    // annotated `@Sendable` by Foundation, so opt out of actor isolation.
    nonisolated(unsafe) private static let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let wholeSecondDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(fractionalDateFormatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = fractionalDateFormatter.date(from: string)
                ?? wholeSecondDateFormatter.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected an ISO-8601 date, got \(string)"
            )
        }
        return decoder
    }
}
