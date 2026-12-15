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

    // MARK: - Editable history data

    func testUneditedInsertCreatesNoBaseImage() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen,
            date: date(0)
        )

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: baseURL(for: entry).path),
            "an unedited insert must not create a base image"
        )
        XCTAssertNil(store.baseImage(for: entry.id))
        XCTAssertEqual(store.entries.first?.annotations, [])
    }

    func testUpdateImageDoesNotCreateBaseImage() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen,
            date: date(0)
        )

        try store.updateImage(
            entryID: entry.id,
            image: try makeImage(width: 30, height: 12),
            date: date(60)
        )

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: baseURL(for: entry).path),
            "updateImage alone must not create a base image"
        )
        XCTAssertNil(store.baseImage(for: entry.id))
    }

    func testUpdateEditPersistsFlattenedImageBaseImageAndAnnotations() throws {
        let store = HistoryStore(directory: directory)
        let creationDate = date(0)
        let editDate = date(60)
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen,
            date: creationDate
        )
        let originalPixels = try firstPixel(of: XCTUnwrap(store.image(for: entry.id)))
        let base = try makeImage(width: 20, height: 10, red: 0.05, green: 0.7, blue: 0.15)
        let flattened = try makeImage(width: 24, height: 12, red: 0.8, green: 0.1, blue: 0.4)
        let annotations = [makeSampleAnnotation()]

        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: flattened,
            baseImage: base,
            annotations: annotations,
            date: editDate
        )

        let updated = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(updated.id, entry.id)
        XCTAssertEqual(updated.createdAt, creationDate)
        XCTAssertEqual(updated.pixelWidth, 24)
        XCTAssertEqual(updated.pixelHeight, 12)
        XCTAssertEqual(updated.editedAt, editDate)
        XCTAssertEqual(updated.annotations, annotations)

        XCTAssertTrue(FileManager.default.fileExists(atPath: baseURL(for: entry).path))

        let flattenedOnDisk = try XCTUnwrap(store.image(for: entry.id))
        XCTAssertEqual(flattenedOnDisk.width, 24)
        XCTAssertEqual(flattenedOnDisk.height, 12)
        XCTAssertNotEqual(try firstPixel(of: flattenedOnDisk), originalPixels)

        let baseOnDisk = try XCTUnwrap(store.baseImage(for: entry.id))
        XCTAssertEqual(baseOnDisk.width, 20)
        XCTAssertEqual(baseOnDisk.height, 10)
        XCTAssertEqual(try firstPixel(of: baseOnDisk), try firstPixel(of: base))

        let reloaded = HistoryStore(directory: directory)
        let loaded = try XCTUnwrap(reloaded.entries.first)
        XCTAssertEqual(loaded, updated)
        XCTAssertEqual(loaded.annotations, annotations)
        XCTAssertEqual(
            try firstPixel(of: XCTUnwrap(reloaded.image(for: entry.id))),
            try firstPixel(of: flattened)
        )
        XCTAssertEqual(
            try firstPixel(of: XCTUnwrap(reloaded.baseImage(for: entry.id))),
            try firstPixel(of: base)
        )
    }

    func testAllAnnotationKindsAndFieldsRoundTripThroughSidecar() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 40, height: 30),
            kind: .screen
        )
        let color = NSColor(srgbRed: 0.23, green: 0.47, blue: 0.81, alpha: 0.65)
        let annotations = AnnotationKind.allCases.enumerated().map { index, kind in
            Annotation(
                id: UUID(),
                kind: kind,
                points: [
                    CGPoint(x: 1.25 + CGFloat(index), y: 2.5),
                    CGPoint(x: 11.75, y: 22.125),
                    CGPoint(x: -3.5, y: 9.0),
                ],
                color: color,
                lineWidth: 3.5 + CGFloat(index),
                opacity: 0.1 + CGFloat(index) * 0.05,
                fontSize: 18 + CGFloat(index),
                text: "Label \(index)",
                number: index + 1,
                blurRadius: 9 + CGFloat(index),
                zoomFactor: 1.5 + CGFloat(index) * 0.25,
                spotlightShape: index.isMultiple(of: 2) ? .ellipse : .rectangle,
                magnifierGeometry: kind == .magnifier
                    ? Annotation.MagnifierGeometry(
                        sourceCenter: CGPoint(x: 12.5, y: 34.5),
                        sourceRadius: 20,
                        targetCenter: CGPoint(x: 120.25, y: 140.75),
                        targetRadius: 45.5
                    )
                    : nil
            )
        }

        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 40, height: 30, red: 0.9, green: 0.9, blue: 0.1),
            baseImage: try makeImage(width: 40, height: 30, red: 0.1, green: 0.9, blue: 0.9),
            annotations: annotations
        )

        let reloaded = HistoryStore(directory: directory)
        let loaded = try XCTUnwrap(reloaded.entries.first)

        XCTAssertEqual(loaded.annotations, annotations)
        XCTAssertEqual(Set(loaded.annotations.map(\.kind)), Set(AnnotationKind.allCases))
        XCTAssertEqual(loaded.annotations.flatMap(\.points), annotations.flatMap(\.points))

        let magnifier = try XCTUnwrap(loaded.annotations.first { $0.kind == .magnifier })
        XCTAssertEqual(
            magnifier.magnifierGeometry,
            annotations.first { $0.kind == .magnifier }?.magnifierGeometry
        )
    }

    func testAnnotationColorsRoundTripAsSRGBThroughSidecar() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen
        )
        let colors: [NSColor] = [
            NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.6),
            .systemRed,
            .white,
        ]
        let annotations = colors.enumerated().map { index, color in
            Annotation(
                kind: .rectangle,
                points: [CGPoint(x: CGFloat(index), y: 0), CGPoint(x: 10, y: 10)],
                color: color
            )
        }

        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 20, height: 10),
            baseImage: try makeImage(width: 20, height: 10),
            annotations: annotations
        )

        let reloaded = HistoryStore(directory: directory)
        let loaded = try XCTUnwrap(reloaded.entries.first)

        XCTAssertEqual(loaded.annotations.count, colors.count)
        for (loadedAnnotation, expectedColor) in zip(loaded.annotations, colors) {
            XCTAssertEqual(loadedAnnotation.color.colorSpace, .sRGB)
            let actual = try XCTUnwrap(loadedAnnotation.color.usingColorSpace(.sRGB))
            let expected = try XCTUnwrap(expectedColor.usingColorSpace(.sRGB))
            XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.0001)
            XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.0001)
            XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.0001)
            XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.0001)
        }
    }

    func testLegacySidecarWithoutAnnotationsStillLoads() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 12, height: 9),
            kind: .area,
            date: date(10)
        )

        let json = jsonURL(for: entry)
        let data = try Data(contentsOf: json)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object.removeValue(forKey: "annotations")
        XCTAssertNil(object["annotations"])
        try JSONSerialization.data(withJSONObject: object).write(to: json)

        let reloaded = HistoryStore(directory: directory)
        let loaded = try XCTUnwrap(reloaded.entries.first)

        XCTAssertEqual(loaded, entry)
        XCTAssertEqual(loaded.annotations, [])
        XCTAssertNil(reloaded.baseImage(for: entry.id))
    }

    func testUpdateEditKeepsExistingValidBaseImageAndReplacesCorruptOne() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen
        )
        let firstBase = try makeImage(width: 10, height: 8, red: 0.2, green: 0.3, blue: 0.4)
        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 10, height: 8, red: 0.9, green: 0.1, blue: 0.1),
            baseImage: firstBase,
            annotations: []
        )
        let savedBasePixels = try firstPixel(of: XCTUnwrap(store.baseImage(for: entry.id)))

        let secondBase = try makeImage(width: 10, height: 8, red: 0.7, green: 0.6, blue: 0.5)
        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 12, height: 9, red: 0.1, green: 0.9, blue: 0.1),
            baseImage: secondBase,
            annotations: []
        )

        XCTAssertEqual(
            try firstPixel(of: XCTUnwrap(store.baseImage(for: entry.id))),
            savedBasePixels,
            "a valid existing base image is the original and must be kept"
        )

        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: baseURL(for: entry))
        XCTAssertNil(store.baseImage(for: entry.id), "a corrupt base image reads as nil")

        let recoveredBase = try makeImage(width: 10, height: 8, red: 0.9, green: 0.8, blue: 0.1)
        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 12, height: 9),
            baseImage: recoveredBase,
            annotations: []
        )

        XCTAssertEqual(
            try firstPixel(of: XCTUnwrap(store.baseImage(for: entry.id))),
            try firstPixel(of: recoveredBase),
            "a missing or corrupt base image is rewritten from the edit"
        )
    }

    func testUpdateEditRollsBackNewBaseImageWhenJSONWriteFails() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen,
            date: date(0)
        )
        let originalPixels = try firstPixel(of: XCTUnwrap(store.image(for: entry.id)))
        let cachedBefore = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedBefore.width, 400)
        XCTAssertEqual(cachedBefore.height, 300)

        let json = jsonURL(for: entry)
        try FileManager.default.removeItem(at: json)
        try FileManager.default.createDirectory(at: json, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 400, height: 200, red: 0.9, green: 0.2, blue: 0.1),
                baseImage: try makeImage(width: 800, height: 600, red: 0.4, green: 0.5, blue: 0.6),
                annotations: [makeSampleAnnotation()],
                date: date(60)
            )
        )

        let onDisk = try XCTUnwrap(store.image(for: entry.id))
        XCTAssertEqual(onDisk.width, 800)
        XCTAssertEqual(onDisk.height, 600)
        XCTAssertEqual(try firstPixel(of: onDisk), originalPixels)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: baseURL(for: entry).path),
            "the newly created base image is removed on rollback"
        )
        XCTAssertNil(store.baseImage(for: entry.id))

        let current = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(current, entry)
        XCTAssertEqual(current.pixelWidth, 800)
        XCTAssertEqual(current.pixelHeight, 600)
        XCTAssertNil(current.editedAt)
        XCTAssertEqual(current.annotations, [])
        XCTAssertEqual(current.createdAt, entry.createdAt)

        let cachedAfter = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedAfter.width, 400)
        XCTAssertEqual(cachedAfter.height, 300)
        XCTAssertEqual(try firstPixel(of: cachedAfter), originalPixels)

        let freshSize = try XCTUnwrap(store.thumbnail(for: entry.id, maxPixelSize: 200))
        XCTAssertEqual(freshSize.width, 200)
        XCTAssertEqual(freshSize.height, 150)
        XCTAssertEqual(try firstPixel(of: freshSize), originalPixels)

        XCTAssertEqual(temporaryArtifacts(), [])
    }

    func testUpdateEditRestoresPreviousFlattenedAndBaseImageWhenJSONWriteFails() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 800, height: 600, red: 0.1, green: 0.2, blue: 0.9),
            kind: .screen,
            date: date(0)
        )
        let firstFlattened = try makeImage(width: 400, height: 200, red: 0.8, green: 0.2, blue: 0.3)
        let firstBase = try makeImage(width: 800, height: 600, red: 0.3, green: 0.7, blue: 0.2)
        let firstAnnotation = makeSampleAnnotation()
        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: firstFlattened,
            baseImage: firstBase,
            annotations: [firstAnnotation],
            date: date(60)
        )
        let updated = try XCTUnwrap(store.entries.first)
        let flattenedPixels = try firstPixel(of: XCTUnwrap(store.image(for: entry.id)))
        let basePixels = try firstPixel(of: XCTUnwrap(store.baseImage(for: entry.id)))
        let cachedBefore = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedBefore.width, 400)
        XCTAssertEqual(cachedBefore.height, 200)

        let json = jsonURL(for: entry)
        try FileManager.default.removeItem(at: json)
        try FileManager.default.createDirectory(at: json, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 200, height: 100, red: 0.9, green: 0.8, blue: 0.1),
                baseImage: try makeImage(width: 800, height: 600, red: 0.9, green: 0.1, blue: 0.9),
                annotations: [makeSampleAnnotation(kind: .text)],
                date: date(120)
            )
        )

        let onDisk = try XCTUnwrap(store.image(for: entry.id))
        XCTAssertEqual(onDisk.width, 400)
        XCTAssertEqual(onDisk.height, 200)
        XCTAssertEqual(try firstPixel(of: onDisk), flattenedPixels)

        let baseOnDisk = try XCTUnwrap(store.baseImage(for: entry.id))
        XCTAssertEqual(try firstPixel(of: baseOnDisk), basePixels)

        let current = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(current, updated)
        XCTAssertEqual(current.annotations, [firstAnnotation])
        XCTAssertEqual(current.editedAt, date(60))
        XCTAssertEqual(current.pixelWidth, 400)
        XCTAssertEqual(current.pixelHeight, 200)

        let cachedAfter = try XCTUnwrap(store.thumbnail(for: entry.id))
        XCTAssertEqual(cachedAfter.width, 400)
        XCTAssertEqual(cachedAfter.height, 200)
        XCTAssertEqual(try firstPixel(of: cachedAfter), flattenedPixels)

        XCTAssertEqual(temporaryArtifacts(), [])
    }

    func testBaseImageReturnsNilForUnknownAndMissingBase() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen
        )

        XCTAssertNil(store.baseImage(for: UUID()))
        XCTAssertNil(store.baseImage(for: entry.id))

        try store.updateEdit(
            entryID: entry.id,
            flattenedImage: try makeImage(width: 10, height: 8),
            baseImage: try makeImage(width: 10, height: 8, red: 0.7, green: 0.5, blue: 0.3),
            annotations: []
        )
        XCTAssertNotNil(store.baseImage(for: entry.id))
        try FileManager.default.removeItem(at: baseURL(for: entry))
        XCTAssertNil(store.baseImage(for: entry.id))
    }

    func testDeleteRemovesBaseImage() throws {
        let store = HistoryStore(directory: directory)
        let removed = try store.insert(image: try makeImage(width: 10, height: 8), kind: .screen)
        let kept = try store.insert(image: try makeImage(width: 12, height: 9), kind: .area)
        for entry in [removed, kept] {
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 10, height: 8, red: 0.8, green: 0.2, blue: 0.2),
                baseImage: try makeImage(width: 10, height: 8, red: 0.2, green: 0.8, blue: 0.2),
                annotations: []
            )
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: baseURL(for: removed).path))

        try store.delete(entryID: removed.id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: removed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: removed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL(for: removed).path))
        XCTAssertNil(store.baseImage(for: removed.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: baseURL(for: kept).path))
    }

    func testDeleteAllRemovesBaseImages() throws {
        let store = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<3 {
            let entry = try store.insert(
                image: try makeImage(width: 20 + index, height: 10),
                kind: .screen,
                date: date(Double(index) * 10)
            )
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 20 + index, height: 10, red: 0.8, green: 0.2, blue: 0.2),
                baseImage: try makeImage(width: 20 + index, height: 10, red: 0.2, green: 0.8, blue: 0.2),
                annotations: []
            )
            inserted.append(entry)
        }

        try store.deleteAll()

        XCTAssertTrue(store.entries.isEmpty)
        for entry in inserted {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL(for: entry).path))
            XCTAssertNil(store.baseImage(for: entry.id))
        }
    }

    func testDeleteAllAttemptsBaseRemovalsEvenWhenOneFails() throws {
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
        for entry in [blocked, other] {
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 10, height: 8, red: 0.8, green: 0.2, blue: 0.2),
                baseImage: try makeImage(width: 10, height: 8, red: 0.2, green: 0.8, blue: 0.2),
                annotations: []
            )
        }

        let blockedBase = baseURL(for: blocked)
        try FileManager.default.setAttributes(
            [.immutable: true],
            ofItemAtPath: blockedBase.path
        )
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.immutable: false],
                ofItemAtPath: blockedBase.path
            )
        }

        XCTAssertThrowsError(try store.deleteAll())

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: blocked).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: blocked).path))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: blockedBase.path),
            "the removal that failed is left on disk"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: other).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: other).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL(for: other).path))
    }

    func testPruneRemovesBaseImages() throws {
        let store = HistoryStore(directory: directory)
        var inserted: [HistoryEntry] = []
        for index in 0..<3 {
            let entry = try store.insert(
                image: try makeImage(width: 10 + index, height: 8 + index),
                kind: .screen,
                date: date(Double(index) * 10)
            )
            try store.updateEdit(
                entryID: entry.id,
                flattenedImage: try makeImage(width: 10 + index, height: 8 + index, red: 0.8, green: 0.2, blue: 0.2),
                baseImage: try makeImage(width: 10 + index, height: 8 + index, red: 0.2, green: 0.8, blue: 0.2),
                annotations: []
            )
            inserted.append(entry)
        }

        try store.prune(limit: 1)

        XCTAssertEqual(store.entries.map(\.id), [inserted[2].id])
        for entry in inserted.prefix(2) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL(for: entry).path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: baseURL(for: inserted[2]).path))
    }

    func testOrphanBaseImageWithoutJSONIsIgnoredAndLeftAlone() throws {
        let store = HistoryStore(directory: directory)
        let entry = try store.insert(
            image: try makeImage(width: 14, height: 9),
            kind: .screen,
            date: date(0)
        )
        let orphanBase = directory.appendingPathComponent("\(UUID().uuidString).base.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: orphanBase)

        let reloaded = HistoryStore(directory: directory)

        XCTAssertEqual(reloaded.entries.map(\.id), [entry.id])
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: orphanBase.path),
            "An orphan base PNG without JSON must be left alone"
        )
    }

    // MARK: - Helpers

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + offset)
    }

    private func makeSampleAnnotation(
        id: UUID = UUID(),
        kind: AnnotationKind = .rectangle
    ) -> Annotation {
        Annotation(
            id: id,
            kind: kind,
            points: [CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 120)],
            color: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1),
            lineWidth: 4,
            opacity: 0.75,
            fontSize: 24,
            text: "Hello",
            number: 3,
            blurRadius: 16,
            zoomFactor: 2.5,
            spotlightShape: .rectangle,
            magnifierGeometry: kind == .magnifier
                ? Annotation.MagnifierGeometry(
                    sourceCenter: CGPoint(x: 30, y: 40),
                    sourceRadius: 20,
                    targetCenter: CGPoint(x: 200, y: 150),
                    targetRadius: 40
                )
                : nil
        )
    }

    private func pngURL(for entry: HistoryEntry) -> URL {
        pngURL(for: entry.id)
    }

    private func pngURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).png")
    }

    private func baseURL(for entry: HistoryEntry) -> URL {
        baseURL(for: entry.id)
    }

    private func baseURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).base.png")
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
