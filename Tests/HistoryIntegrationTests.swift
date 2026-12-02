import AppKit
import ImageIO
import XCTest

@testable import Screenshots

/// Covers the seam between captures, the editor and history (spec §5): a
/// capture is inserted before the after-capture action, and an editor opened
/// for an entry replaces that entry's image when its copy succeeds.
@MainActor
final class HistoryIntegrationTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var rootDirectory: URL!
    private var historyDirectory: URL!
    private var history: HistoryStore!
    private var pasteboard: NSPasteboard!
    private var coordinator: CaptureCoordinator?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.history-integration.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        rootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HistoryIntegrationTests-\(UUID().uuidString)", isDirectory: true)
        historyDirectory = rootDirectory.appendingPathComponent("history", isDirectory: true)
        try? FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        history = HistoryStore(directory: historyDirectory)
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name(
                "dev.vitor.screenshots.tests.history-integration.\(UUID().uuidString)"
            )
        )
    }

    override func tearDown() {
        for editor in coordinator?.editors ?? [] {
            editor.close()
        }
        coordinator = nil
        history = nil
        pasteboard?.releaseGlobally()
        pasteboard = nil
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        if let rootDirectory {
            try? FileManager.default.removeItem(at: rootDirectory)
        }
        rootDirectory = nil
        historyDirectory = nil
        super.tearDown()
    }

    // MARK: - Edited captures

    func testEditedCaptureReplacesTheStoredImageAndBumpsEditedAt() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .edit
        settings.saveDirectory = rootDirectory
        let coordinator = makeCoordinator(settings: settings)

        let original = try makeImage(width: 20, height: 10)
        coordinator.finishCapture(original, kind: .area)

        XCTAssertEqual(history.entries.count, 1)
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertNil(entry.editedAt, "a fresh capture is not edited yet")
        let editor = try XCTUnwrap(coordinator.editors.first)
        XCTAssertEqual(editor.historyEntryID, entry.id)

        editor.state.add(Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 18, y: 8)],
            color: .red,
            lineWidth: 2
        ))

        editor.exportCopy()

        XCTAssertEqual(history.entries.count, 1, "the edit replaces the entry, it does not add one")
        let edited = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(edited.id, entry.id, "the entry keeps its identity")
        XCTAssertNotNil(edited.editedAt, "the edit bumps editedAt")

        let stored = try XCTUnwrap(history.image(for: entry.id))
        XCTAssertEqual(stored.width, 20)
        XCTAssertEqual(stored.height, 10)
        XCTAssertNotEqual(
            pixel(stored, x: 10, y: 2),
            pixel(original, x: 10, y: 2),
            "the annotation is flattened into the stored image"
        )
        XCTAssertGreaterThan(pixel(stored, x: 10, y: 2).r, 200, "the rectangle stroke is stored")
        XCTAssertFalse(editor.window?.isVisible ?? true, "the successful copy closes the editor")
    }

    // MARK: - Editor exports

    func testEditorCopyWritesToTheCoordinatorPasteboard() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .edit
        settings.saveDirectory = rootDirectory
        let coordinator = makeCoordinator(settings: settings)

        coordinator.finishCapture(try makeImage(width: 20, height: 10), kind: .screen)
        let editor = try XCTUnwrap(coordinator.editors.first)

        editor.exportCopy()

        let items = try XCTUnwrap(
            pasteboard.pasteboardItems,
            "the editor forwards the coordinator's pasteboard"
        )
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].types.contains(.png))
        XCTAssertTrue(items[0].types.contains(.tiff))
    }

    // MARK: - History entry editing

    func testOpenEditorUsesTheStoredImageAndReplacesTheEntryOnExport() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .edit
        settings.saveDirectory = rootDirectory
        let coordinator = makeCoordinator(settings: settings)

        let blue = NSColor(srgbRed: 0, green: 0.25, blue: 0.85, alpha: 1)
        coordinator.finishCapture(try makeImage(width: 24, height: 12, background: blue), kind: .window)
        let entry = try XCTUnwrap(history.entries.first)
        for editor in coordinator.editors {
            editor.close()
        }
        let storedBefore = try XCTUnwrap(history.image(for: entry.id))

        let storedPixel = pixel(storedBefore, x: 1, y: 1)
        XCTAssertGreaterThan(storedPixel.b, 150, "the stored capture is blue, not white")
        XCTAssertLessThan(storedPixel.r, 100, "the stored capture is blue, not black")

        coordinator.openEditor(for: entry)

        let editor = try XCTUnwrap(coordinator.editors.last, "openEditor presents an editor")
        XCTAssertEqual(editor.historyEntryID, entry.id)
        XCTAssertEqual(editor.kind, .window)
        XCTAssertEqual(editor.state.image.width, storedBefore.width)
        XCTAssertEqual(editor.state.image.height, storedBefore.height)
        XCTAssertEqual(
            pixel(editor.state.image, x: 1, y: 1),
            storedPixel,
            "the editor loads the stored image, not a blank fallback"
        )

        editor.state.add(Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 20, y: 10)],
            color: .red,
            lineWidth: 2
        ))
        editor.exportCopy()

        let edited = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(edited.id, entry.id)
        XCTAssertNotNil(edited.editedAt, "exporting from a history editor bumps editedAt")
        XCTAssertEqual(history.entries.count, 1)
        let storedAfter = try XCTUnwrap(history.image(for: entry.id))
        XCTAssertNotEqual(
            pixel(storedAfter, x: 10, y: 2),
            pixel(storedBefore, x: 10, y: 2),
            "the history editor's annotation replaces the stored image"
        )
    }

    // MARK: - Helpers

    private func makeSettings() -> SettingsStore {
        SettingsStore(defaults: defaults)
    }

    private func makeCoordinator(settings: SettingsStore) -> CaptureCoordinator {
        let coordinator = CaptureCoordinator(
            settings: settings,
            captureService: ScreenCaptureService(),
            showHUD: { _ in },
            pasteboard: pasteboard,
            history: history,
            tracker: PreviousAppTracker(center: NotificationCenter(), frontmost: { nil })
        )
        self.coordinator = coordinator
        return coordinator
    }

    private func makeImage(
        width: Int,
        height: Int,
        background: NSColor = .white
    ) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(background.usingColorSpace(.sRGB)?.cgColor ?? background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private struct Pixel: Equatable {
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(
                x: 0,
                y: 0,
                width: image.width,
                height: image.height
            ))
        }
        let index = (y * image.width + x) * 4
        return Pixel(
            r: Int(bytes[index]),
            g: Int(bytes[index + 1]),
            b: Int(bytes[index + 2]),
            a: Int(bytes[index + 3])
        )
    }
}
