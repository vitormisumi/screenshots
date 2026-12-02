import CoreGraphics
import Foundation
import ImageIO
import XCTest

@testable import Screenshots

@MainActor
final class HistoryStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        super.tearDown()
    }

    // MARK: - Insert and load

    func testInsertThenReloadRoundTripsMetadataAndFiles() throws {
        let store = HistoryStore(directory: directory)
        let older = date(0)
        let newer = date(10)
        let first = try store.insert(
            image: try makeImage(width: 20, height: 10, red: 0.9, green: 0.2, blue: 0.1),
            kind: .area,
            date: older
        )
        let second = try store.insert(
            image: try makeImage(width: 32, height: 18, red: 0.1, green: 0.4, blue: 0.9),
            kind: .window,
            date: newer
        )

        XCTAssertEqual(store.entries.map(\.id), [second.id, first.id])
        for entry in [first, second] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: pngURL(for: entry).path),
                "Missing PNG for \(entry.id)"
            )
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: jsonURL(for: entry).path),
                "Missing JSON for \(entry.id)"
            )
        }

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries, [second, first])
        XCTAssertEqual(reloaded.entries.map(\.id), [second.id, first.id])
        XCTAssertEqual(reloaded.entries.first?.kind, .window)
        XCTAssertEqual(reloaded.entries.first?.createdAt, newer)
        XCTAssertEqual(reloaded.entries.first?.pixelWidth, 32)
        XCTAssertEqual(reloaded.entries.first?.pixelHeight, 18)
        XCTAssertNil(reloaded.entries.first?.editedAt)

        let decoded = try XCTUnwrap(reloaded.image(for: second.id))
        XCTAssertEqual(decoded.width, 32)
        XCTAssertEqual(decoded.height, 18)
    }

    func testEqualCreationDatesOrderByID() throws {
        let store = HistoryStore(directory: directory)
        let creationDate = date(0)
        let first = try store.insert(
            image: try makeImage(width: 10, height: 10),
            kind: .screen,
            date: creationDate
        )
        let second = try store.insert(
            image: try makeImage(width: 12, height: 12),
            kind: .screen,
            date: creationDate
        )

        let reloaded = HistoryStore(directory: directory)
        let expected = [first.id, second.id].sorted { $0.uuidString > $1.uuidString }

        XCTAssertEqual(reloaded.entries.map(\.id), expected)
    }

    // MARK: - Update

    func testUpdateImageRewritesPixelsAndMetadata() throws {
        let store = HistoryStore(directory: directory)
        let creationDate = date(0)
        let editDate = date(60)
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen,
            date: creationDate
        )
        let originalPixels = try firstPixel(of: XCTUnwrap(store.image(for: entry.id)))

        try store.updateImage(
            entryID: entry.id,
            image: try makeImage(width: 30, height: 12, red: 0.9, green: 0.3, blue: 0.1),
            date: editDate
        )

        let updated = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(updated.id, entry.id)
        XCTAssertEqual(updated.pixelWidth, 30)
        XCTAssertEqual(updated.pixelHeight, 12)
        XCTAssertEqual(updated.editedAt, editDate)
        XCTAssertEqual(updated.createdAt, creationDate)

        let reloaded = HistoryStore(directory: directory)
        let onDisk = try XCTUnwrap(reloaded.entries.first)
        XCTAssertEqual(onDisk, updated)

        let decoded = try XCTUnwrap(reloaded.image(for: entry.id))
        XCTAssertEqual(decoded.width, 30)
        XCTAssertEqual(decoded.height, 12)
        XCTAssertNotEqual(try firstPixel(of: decoded), originalPixels)
    }

    func testUpdateImageInvalidatesCachedThumbnail() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen
        )
        let before = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(before.width, 400)
        XCTAssertEqual(before.height, 300)

        try store.updateImage(
            entryID: entry.id,
            image: try makeImage(width: 400, height: 200, red: 0.9, green: 0.2, blue: 0.1)
        )

        let after = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(after.width, 400)
        XCTAssertEqual(after.height, 200)
        XCTAssertNotEqual(try firstPixel(of: before), try firstPixel(of: after))
    }

    // MARK: - Delete

    func testDeleteRemovesFilesAndEntry() throws {
        let store = HistoryStore(directory: directory)
        let kept = try store.insert(image: try makeImage(width: 10, height: 8), kind: .screen)
        let removed = try store.insert(image: try makeImage(width: 12, height: 9), kind: .area)

        try store.delete(entryID: removed.id)

        XCTAssertEqual(store.entries.map(\.id), [kept.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: removed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: removed).path))
        XCTAssertNil(store.image(for: removed.id))
        XCTAssertNil(store.thumbnail(for: removed.id))

        let reloaded = HistoryStore(directory: directory)
        XCTAssertEqual(reloaded.entries.map(\.id), [kept.id])
    }

    func testDeleteUnknownIDIsANoOp() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(image: try makeImage(width: 10, height: 8), kind: .screen)

        XCTAssertNoThrow(try store.delete(entryID: UUID()))

        XCTAssertEqual(store.entries.map(\.id), [entry.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
    }

    // MARK: - Prune

    func testPruneKeepsNewestAndDeletesOldestFiles() throws {
        let store = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<5 {
            inserted.append(
                try store.insert(
                    image: try makeImage(width: 10 + index, height: 8 + index),
                    kind: .screen,
                    date: date(Double(index) * 10)
                )
            )
        }

        try store.prune(limit: 3)

        XCTAssertEqual(store.entries.map(\.id), [inserted[4].id, inserted[3].id, inserted[2].id])
        for entry in inserted.prefix(2) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
        }
        for entry in inserted.suffix(3) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
        }
    }

    func testPruneIsIdempotentAndIgnoresALimitAboveTheCount() throws {
        let store = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<3 {
            inserted.append(
                try store.insert(
                    image: try makeImage(width: 10, height: 8),
                    kind: .screen,
                    date: date(Double(index))
                )
            )
        }

        try store.prune(limit: 10)
        XCTAssertEqual(store.entries.count, 3)

        try store.prune(limit: 1)
        try store.prune(limit: 1)

        XCTAssertEqual(store.entries.map(\.id), [inserted[2].id])
        for entry in inserted.prefix(2) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
        }
    }

    func testInitPrunesToLimit() throws {
        let writer = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<4 {
            inserted.append(
                try writer.insert(
                    image: try makeImage(width: 10, height: 8),
                    kind: .screen,
                    date: date(Double(index) * 10)
                )
            )
        }

        let reopened = HistoryStore(directory: directory, limit: 2)

        XCTAssertEqual(reopened.entries.map(\.id), [inserted[3].id, inserted[2].id])
        XCTAssertEqual(fileCount(extension: "png"), 2)
        XCTAssertEqual(fileCount(extension: "json"), 2)
    }

    func testInsertPrunesBeyondTheInstanceLimit() throws {
        let store = HistoryStore(directory: directory, limit: 2)
        var inserted: [HistoryEntry] = []
        for index in 0..<3 {
            inserted.append(
                try store.insert(
                    image: try makeImage(width: 10, height: 8),
                    kind: .screen,
                    date: date(Double(index) * 10)
                )
            )
        }

        XCTAssertEqual(store.entries.map(\.id), [inserted[2].id, inserted[1].id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: inserted[0]).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: inserted[0]).path))
    }

    // MARK: - Corrupted storage

    func testCorruptJSONAndMissingPNGAreSkipped() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 14, height: 9),
            kind: .screen,
            date: date(0)
        )

        let corrupt = directory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("{ not json".utf8).write(to: corrupt)

        let orphan = HistoryEntry(
            id: UUID(),
            createdAt: date(5),
            kind: .window,
            pixelWidth: 11,
            pixelHeight: 7,
            editedAt: nil
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(orphan).write(to: jsonURL(for: orphan))

        let orphanPNG = directory.appendingPathComponent("\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: orphanPNG)

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries.map(\.id), [entry.id])
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: orphanPNG.path),
            "An orphan PNG without JSON must be left alone"
        )
    }

    // MARK: - Images

    func testThumbnailCapsTheLongestSide() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600),
            kind: .screen
        )

        let thumbnail = try XCTUnwrap(store.thumbnail(for: entry.id, maxPixelSize: 400))

        XCTAssertGreaterThan(max(thumbnail.width, thumbnail.height), 0)
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 400)
    }

    func testUnknownIDReturnsNoImage() {
        let store = HistoryStore(directory: directory)

        XCTAssertNil(store.image(for: UUID()))
        XCTAssertNil(store.thumbnail(for: UUID()))
    }

    func testInsertedPNGIsSRGB() throws {
        let store = HistoryStore(directory: directory)
        let wideGamut = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let entry = try store.insert(
            image: try makeImage(width: 8, height: 6, colorSpace: wideGamut),
            kind: .screen
        )

        let decoded = try XCTUnwrap(store.image(for: entry.id))

        XCTAssertEqual(decoded.width, 8)
        XCTAssertEqual(decoded.height, 6)
        XCTAssertEqual(decoded.colorSpace?.name as String?, CGColorSpace.sRGB as String?)
    }

    // MARK: - Helpers

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + offset)
    }

    private func pngURL(for entry: HistoryEntry) -> URL {
        directory.appendingPathComponent("\(entry.id.uuidString).png")
    }

    private func jsonURL(for entry: HistoryEntry) -> URL {
        directory.appendingPathComponent("\(entry.id.uuidString).json")
    }

    private func fileCount(extension fileExtension: String) -> Int {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        return contents.filter { $0.pathExtension == fileExtension }.count
    }

    private func makeImage(
        width: Int,
        height: Int,
        colorSpace: CGColorSpace? = nil,
        red: CGFloat = 0.2,
        green: CGFloat = 0.6,
        blue: CGFloat = 0.9
    ) throws -> CGImage {
        let space = try XCTUnwrap(colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    /// Draws `image` into a single sRGB pixel, which is enough to compare the
    /// uniform fills these tests use.
    private func firstPixel(of image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return
            }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixels
    }
}
