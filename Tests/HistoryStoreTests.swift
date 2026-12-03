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

    func testInsertRemovesNewPNGWhenJSONWriteFails() throws {
        let store = HistoryStore(directory: directory)
        let id = UUID()
        let json = jsonURL(for: id)
        try FileManager.default.createDirectory(at: json, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try store.insert(
                image: try makeImage(width: 20, height: 10),
                kind: .screen,
                date: date(0),
                id: id
            )
        )

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: id).path))
        XCTAssertEqual(temporaryArtifacts(), [])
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

    func testUpdateImageRestoresOriginalPNGWhenJSONWriteFails() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen,
            date: date(0)
        )
        let originalImage = try XCTUnwrap(store.image(for: entry.id))
        let originalPixels = try firstPixel(of: originalImage)
        let cachedBefore = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedBefore.width, 400)
        XCTAssertEqual(cachedBefore.height, 300)

        let json = jsonURL(for: entry)
        try FileManager.default.removeItem(at: json)
        try FileManager.default.createDirectory(at: json, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try store.updateImage(
                entryID: entry.id,
                image: try makeImage(width: 400, height: 200, red: 0.9, green: 0.2, blue: 0.1),
                date: date(60)
            )
        )

        let onDisk = try XCTUnwrap(store.image(for: entry.id))
        XCTAssertEqual(onDisk.width, 800)
        XCTAssertEqual(onDisk.height, 600)
        XCTAssertEqual(try firstPixel(of: onDisk), originalPixels)

        let current = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(current.pixelWidth, 800)
        XCTAssertEqual(current.pixelHeight, 600)
        XCTAssertNil(current.editedAt)
        XCTAssertEqual(current.createdAt, entry.createdAt)

        let cachedAfter = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedAfter.width, 400)
        XCTAssertEqual(cachedAfter.height, 300)
        XCTAssertEqual(try firstPixel(of: cachedAfter), originalPixels)

        // A size that was not cached proves the thumbnail reflects the restored
        // file rather than the failed edit.
        let freshSize = try XCTUnwrap(store.thumbnail(for: entry.id, maxPixelSize: 200))
        XCTAssertEqual(freshSize.width, 200)
        XCTAssertEqual(freshSize.height, 150)
        XCTAssertEqual(try firstPixel(of: freshSize), originalPixels)

        XCTAssertEqual(temporaryArtifacts(), [])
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

    func testDeleteToleratesMissingPNG() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(image: try makeImage(width: 10, height: 8), kind: .screen)
        try FileManager.default.removeItem(at: pngURL(for: entry))

        XCTAssertNoThrow(try store.delete(entryID: entry.id))

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
    }

    // MARK: - Delete all

    func testDeleteAllRemovesEveryEntryAndFileAndInvalidatesThumbnails() throws {
        let store = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<3 {
            inserted.append(
                try store.insert(
                    image: try makeImage(width: 20 + index, height: 10),
                    kind: .screen,
                    date: date(Double(index) * 10)
                )
            )
            XCTAssertNotNil(store.thumbnail(for: inserted[index].id))
        }

        try store.deleteAll()

        XCTAssertTrue(store.entries.isEmpty)
        for entry in inserted {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
            XCTAssertNil(
                store.thumbnail(for: entry.id),
                "deleteAll must invalidate the cached thumbnail"
            )
        }

        let reloaded = HistoryStore(directory: directory)
        XCTAssertTrue(reloaded.entries.isEmpty)
    }

    func testDeleteAllOnEmptyStoreIsANoOp() throws {
        let store = HistoryStore(directory: directory)

        XCTAssertNoThrow(try store.deleteAll())

        XCTAssertTrue(store.entries.isEmpty)
    }

    func testDeleteAllAttemptsEveryEntryAndThrowsTheFirstFailure() throws {
        let store = HistoryStore(directory: directory)
        let blocked = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen,
            date: date(0)
        )
        let other = try store.insert(
            image: try makeImage(width: 12, height: 9),
            kind: .area,
            date: date(10)
        )

        // An immutable PNG makes that one removal fail. Restore the flag in a
        // teardown block: `defer` is skipped when an assertion turns into the
        // `continueAfterFailure = false` exception, which would leave the file
        // immutable and defeat the directory teardown.
        let blockedPNG = pngURL(for: blocked)
        try FileManager.default.setAttributes(
            [.immutable: true],
            ofItemAtPath: blockedPNG.path
        )
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.immutable: false],
                ofItemAtPath: blockedPNG.path
            )
        }

        XCTAssertThrowsError(try store.deleteAll())

        XCTAssertTrue(store.entries.isEmpty, "the in-memory entries are cleared even on failure")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: other).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: other).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: blocked).path))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: pngURL(for: blocked).path),
            "the removal that failed is left on disk"
        )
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

    func testBackdatedInsertIsSortedAndPrunedFirst() throws {
        let store = HistoryStore(directory: directory, limit: 10)
        let newest = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen,
            date: date(100)
        )
        let backdated = try store.insert(
            image: try makeImage(width: 10, height: 20),
            kind: .area,
            date: date(-100)
        )

        XCTAssertEqual(store.entries.map(\.id), [newest.id, backdated.id])

        try store.prune(limit: 1)

        XCTAssertEqual(store.entries.map(\.id), [newest.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: backdated).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: backdated).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: newest).path))
    }

    func testPruneToleratesMissingJSON() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(image: try makeImage(width: 10, height: 8), kind: .screen)
        try FileManager.default.removeItem(at: jsonURL(for: entry))

        XCTAssertNoThrow(try store.prune(limit: 0))

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
    }

    func testPruneDropsTheEntryAndThrowsWhenAFileCannotBeRemoved() throws {
        let store = HistoryStore(directory: directory)
        let oldest = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen,
            date: date(0)
        )
        let newest = try store.insert(
            image: try makeImage(width: 12, height: 9),
            kind: .area,
            date: date(10)
        )

        // An immutable PNG makes the oldest entry's removal fail. Restore the
        // flag in a teardown block: `defer` is skipped when an assertion turns
        // into the `continueAfterFailure = false` exception, which would leave
        // the file immutable and defeat the directory teardown.
        let oldestPNG = pngURL(for: oldest)
        try FileManager.default.setAttributes(
            [.immutable: true],
            ofItemAtPath: oldestPNG.path
        )
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.immutable: false],
                ofItemAtPath: oldestPNG.path
            )
        }

        XCTAssertThrowsError(try store.prune(limit: 1))

        XCTAssertEqual(
            store.entries.map(\.id),
            [newest.id],
            "an entry whose PNG cannot be removed is still dropped from memory"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: jsonURL(for: oldest).path),
            "a failed PNG removal must not stop the JSON removal"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: pngURL(for: oldest).path),
            "the removal that failed is left on disk"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: newest).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL(for: newest).path))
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

    func testJSONWhoseFilenameDoesNotMatchItsIDIsIgnored() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 14, height: 9),
            kind: .screen,
            date: date(0)
        )
        let validJSON = try Data(contentsOf: jsonURL(for: entry))
        let impostor = directory.appendingPathComponent("\(UUID().uuidString).json")
        try validJSON.write(to: impostor)

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries.map(\.id), [entry.id])
        XCTAssertNotNil(reloaded.image(for: entry.id))
    }

    func testCorruptPNGStillLoadsWithValidSidecar() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 14, height: 9),
            kind: .screen,
            date: date(0)
        )
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: pngURL(for: entry))

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries.map(\.id), [entry.id])
        XCTAssertNil(reloaded.image(for: entry.id))
        XCTAssertNil(reloaded.thumbnail(for: entry.id))
    }

    // MARK: - Dates

    func testSubsecondDatesRoundTripThroughJSON() throws {
        let store = HistoryStore(directory: directory)
        let created = Date(timeIntervalSince1970: 1_700_000_000.25)
        let edited = Date(timeIntervalSince1970: 1_700_000_060.75)
        let entry = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen,
            date: created
        )
        try store.updateImage(
            entryID: entry.id,
            image: try makeImage(width: 12, height: 9),
            date: edited
        )

        let reloaded = HistoryStore(directory: directory)
        let loaded = try XCTUnwrap(reloaded.entries.first)

        XCTAssertEqual(loaded.createdAt.timeIntervalSince1970, created.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(loaded.editedAt).timeIntervalSince1970, edited.timeIntervalSince1970, accuracy: 0.001)
    }

    func testWholeSecondLegacyDatesStillLoad() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen,
            date: date(0)
        )
        let legacyEncoder = JSONEncoder()
        legacyEncoder.dateEncodingStrategy = .iso8601
        try legacyEncoder.encode(entry).write(to: jsonURL(for: entry))

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries.map(\.id), [entry.id])
        XCTAssertEqual(reloaded.entries.first?.createdAt, entry.createdAt)
    }

    // MARK: - Images

    func testThumbnailCapsTheLongestSide() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600),
            kind: .screen
        )

        let thumbnail = try XCTUnwrap(store.thumbnail(for: entry.id, maxPixelSize: 400))

        XCTAssertEqual(thumbnail.width, 400)
        XCTAssertEqual(thumbnail.height, 300)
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
        pngURL(for: entry.id)
    }

    private func pngURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).png")
    }

    private func jsonURL(for entry: HistoryEntry) -> URL {
        jsonURL(for: entry.id)
    }

    private func jsonURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).json")
    }

    private func temporaryArtifacts() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.contains(".tmp") }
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
