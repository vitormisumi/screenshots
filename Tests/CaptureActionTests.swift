import AppKit
import ImageIO
import XCTest

@testable import Screenshots

/// Covers the after-capture routing (spec §6): copy, save and their failure
/// feedback. `.edit` still opens the editor window and is checked manually,
/// because a unit test does not need to put a real window on screen.
@MainActor
final class CaptureActionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!
    private var historyDirectory: URL!
    private var history: HistoryStore!
    private var pasteboard: NSPasteboard!
    private var coordinator: CaptureCoordinator?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.capture-action.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureActionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        historyDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureActionHistory-\(UUID().uuidString)", isDirectory: true)
        history = HistoryStore(directory: historyDirectory)
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.capture-action.\(UUID().uuidString)")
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
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        if let historyDirectory {
            try? FileManager.default.removeItem(at: historyDirectory)
        }
        tempDirectory = nil
        historyDirectory = nil
        super.tearDown()
    }

    func testCopyActionWritesPNGAndTIFFAndShowsCopiedHUD() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .copy
        settings.saveDirectory = tempDirectory
        var hud: [String] = []
        let coordinator = makeCoordinator(settings: settings) { hud.append($0) }

        coordinator.finishCapture(try makeImage(width: 20, height: 10), kind: .screen)

        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].types.contains(.png))
        XCTAssertTrue(items[0].types.contains(.tiff))
        let png = try XCTUnwrap(items[0].data(forType: .png))
        let copied = try XCTUnwrap(loadImage(from: png))
        XCTAssertEqual(copied.width, 20)
        XCTAssertEqual(copied.height, 10)

        XCTAssertEqual(hud, ["Copied"])
        XCTAssertTrue(coordinator.editors.isEmpty, "copy does not open the editor")
        XCTAssertEqual(try directoryContents(), [], "copy writes no save file")

        XCTAssertEqual(history.entries.count, 1, "copy inserts the capture exactly once")
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.kind, .screen)
        XCTAssertEqual(entry.pixelWidth, 20)
        XCTAssertEqual(entry.pixelHeight, 10)
        let stored = try XCTUnwrap(history.image(for: entry.id))
        XCTAssertEqual(stored.width, 20)
        XCTAssertEqual(stored.height, 10)
    }

    func testSaveActionWritesTheTemplateFilenameAndShowsSavedHUD() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .save
        settings.saveDirectory = tempDirectory
        settings.filenameTemplate = "Shot {kind}"
        var hud: [String] = []
        let coordinator = makeCoordinator(settings: settings) { hud.append($0) }

        coordinator.finishCapture(try makeImage(width: 20, height: 10), kind: .area)

        let url = tempDirectory.appendingPathComponent("Shot Area.png")
        XCTAssertEqual(hud, ["Saved to Shot Area.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let saved = try XCTUnwrap(loadImage(at: url))
        XCTAssertEqual(saved.width, 20)
        XCTAssertEqual(saved.height, 10)
        XCTAssertTrue(coordinator.editors.isEmpty, "save does not open the editor")
        XCTAssertTrue(
            (pasteboard.pasteboardItems ?? []).isEmpty,
            "save does not touch the pasteboard"
        )

        XCTAssertEqual(history.entries.count, 1, "save inserts the capture exactly once")
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.kind, .area)
        XCTAssertEqual(entry.pixelWidth, 20)
        XCTAssertEqual(entry.pixelHeight, 10)
        let stored = try XCTUnwrap(history.image(for: entry.id))
        XCTAssertEqual(stored.width, 20)
        XCTAssertEqual(stored.height, 10)
    }

    func testSaveFailureShowsSaveFailedHUDAndWritesNoFile() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .save
        let notADirectory = tempDirectory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: notADirectory)
        settings.saveDirectoryPath = notADirectory.path
        var hud: [String] = []
        let coordinator = makeCoordinator(settings: settings) { hud.append($0) }

        coordinator.finishCapture(try makeImage(), kind: .window)

        XCTAssertEqual(hud, ["Save failed"])
        XCTAssertEqual(try directoryContents(), ["not-a-directory"])
        XCTAssertEqual(
            try Data(contentsOf: notADirectory),
            Data("file".utf8),
            "the blocking file is left untouched"
        )
        XCTAssertTrue(coordinator.editors.isEmpty)

        XCTAssertEqual(
            history.entries.count,
            1,
            "a failed save still inserts the capture"
        )
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.kind, .window)
        XCTAssertEqual(entry.pixelWidth, 20)
        XCTAssertEqual(entry.pixelHeight, 10)
        XCTAssertEqual(try XCTUnwrap(history.image(for: entry.id)).width, 20)
    }

    func testEditActionInsertsOneEntryAndOpensTheEditorForIt() throws {
        let settings = makeSettings()
        settings.afterCaptureAction = .edit
        var hud: [String] = []
        let coordinator = makeCoordinator(settings: settings) { hud.append($0) }

        coordinator.finishCapture(try makeImage(width: 20, height: 10), kind: .window)

        XCTAssertEqual(history.entries.count, 1, "edit inserts the capture exactly once")
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.kind, .window)
        XCTAssertEqual(entry.pixelWidth, 20)
        XCTAssertEqual(entry.pixelHeight, 10)
        XCTAssertNotNil(history.image(for: entry.id), "the stored image decodes")

        let editor = try XCTUnwrap(coordinator.editors.first, "edit opens one editor")
        XCTAssertEqual(editor.historyEntryID, entry.id)
        XCTAssertTrue(hud.isEmpty, "opening the editor shows no HUD")
    }

    // MARK: - Helpers

    private func makeSettings() -> SettingsStore {
        SettingsStore(defaults: defaults)
    }

    private func makeCoordinator(
        settings: SettingsStore,
        showHUD: @escaping (String) -> Void = { _ in }
    ) -> CaptureCoordinator {
        let coordinator = CaptureCoordinator(
            settings: settings,
            captureService: ScreenCaptureService(),
            showHUD: showHUD,
            pasteboard: pasteboard,
            history: history,
            tracker: PreviousAppTracker(center: NotificationCenter(), frontmost: { nil })
        )
        self.coordinator = coordinator
        return coordinator
    }

    private func directoryContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path).sorted()
    }

    private func makeImage(
        width: Int = 20,
        height: Int = 10,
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

    private func loadImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
