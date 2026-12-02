import AppKit
import ImageIO
import XCTest

@testable import Screenshots

@MainActor
final class HistoryWindowTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!
    private var store: HistoryStore!
    private var pasteboard: NSPasteboard!
    private var controllers: [HistoryWindowController] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.history-window.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HistoryWindowTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = HistoryStore(directory: directory)
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.history-window.\(UUID().uuidString)")
        )
    }

    override func tearDown() {
        for controller in controllers {
            controller.close()
        }
        controllers.removeAll()
        store = nil
        pasteboard?.releaseGlobally()
        pasteboard = nil
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        super.tearDown()
    }

    // MARK: - Copy

    func testCopyWritesPNGAndTIFFToTheInjectedPasteboardAndReportsCopied() throws {
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen
        )
        var hud: [String] = []
        let controller = makeController(hud: { hud.append($0) })

        controller.copy(entry)

        XCTAssertEqual(hud, ["Copied"])
        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].types.contains(.png))
        XCTAssertTrue(items[0].types.contains(.tiff))
        let png = try XCTUnwrap(items[0].data(forType: .png))
        let copied = try XCTUnwrap(loadImage(from: png))
        XCTAssertEqual(copied.width, 20)
        XCTAssertEqual(copied.height, 10)
    }

    func testCopyFailureReportsCopyFailed() throws {
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .area
        )
        var hud: [String] = []
        var copies = 0
        let controller = makeController(
            hud: { hud.append($0) },
            copyImage: { _, _ in
                copies += 1
                return false
            }
        )

        controller.copy(entry)

        XCTAssertEqual(copies, 1)
        XCTAssertEqual(hud, ["Copy failed"])
    }

    func testCopyWithMissingImageReportsCopyFailedWithoutWriting() throws {
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .window
        )
        try FileManager.default.removeItem(at: pngURL(for: entry.id))
        var hud: [String] = []
        var copies = 0
        let controller = makeController(
            hud: { hud.append($0) },
            copyImage: { _, _ in
                copies += 1
                return true
            }
        )

        controller.copy(entry)

        XCTAssertEqual(copies, 0, "a missing image is not copied")
        XCTAssertEqual(hud, ["Copy failed"])
        XCTAssertTrue(pasteboard.pasteboardItems?.isEmpty ?? true, "nothing is put on the pasteboard")
    }

    // MARK: - Paste

    func testPasteMapsEveryOutcomeToTheHUDAndAlertsOnlyWhenAccessibilityIsMissing() throws {
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen
        )
        let cases: [(PasteService.Outcome, String, Int)] = [
            (.pasted, "Pasted", 0),
            (.copied, "Copied", 0),
            (.accessibilityRequired, "Copied", 1),
            (.copyFailed, "Copy failed", 0),
        ]

        for (outcome, expectedHUD, expectedAlerts) in cases {
            var hud: [String] = []
            var alerts = 0
            var pastedImages: [CGImage] = []
            let controller = makeController(
                hud: { hud.append($0) },
                pasteImage: { image, _ in
                    pastedImages.append(image)
                    return outcome
                },
                presentAccessibilityAlert: { alerts += 1 }
            )

            controller.paste(entry)

            XCTAssertEqual(hud, [expectedHUD], "\(outcome) maps to \(expectedHUD)")
            XCTAssertEqual(pastedImages.count, 1, "\(outcome) pastes the stored image once")
            XCTAssertEqual(
                pastedImages.first?.width,
                20,
                "\(outcome) pastes the stored image"
            )
            XCTAssertEqual(
                alerts,
                expectedAlerts,
                "\(outcome) shows \(expectedAlerts) accessibility alert(s)"
            )
        }
    }

    func testPasteWithMissingImageReportsCopyFailedWithoutPasting() throws {
        let entry = try store.insert(
            image: try makeImage(width: 20, height: 10),
            kind: .screen
        )
        try FileManager.default.removeItem(at: pngURL(for: entry.id))
        var hud: [String] = []
        var pastes = 0
        let controller = makeController(
            hud: { hud.append($0) },
            pasteImage: { _, _ in
                pastes += 1
                return .pasted
            }
        )

        controller.paste(entry)

        XCTAssertEqual(pastes, 0, "a missing image is not pasted")
        XCTAssertEqual(hud, ["Copy failed"])
    }

    // MARK: - Edit

    func testEditClosesTheWindowAndForwardsTheEntry() throws {
        let entry = try store.insert(
            image: try makeImage(width: 24, height: 12),
            kind: .window
        )
        var edited: [HistoryEntry] = []
        let controller = makeController(onEdit: { edited.append($0) })
        controller.show()
        XCTAssertTrue(controller.window?.isVisible ?? false)

        controller.edit(entry)

        XCTAssertEqual(edited, [entry])
        XCTAssertFalse(controller.window?.isVisible ?? true, "edit closes the history window")
    }

    // MARK: - Delete

    func testDeleteRemovesTheEntryAndBothFilesWithoutHUD() throws {
        let kept = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen
        )
        let removed = try store.insert(
            image: try makeImage(width: 12, height: 9),
            kind: .area
        )
        var hud: [String] = []
        let controller = makeController(hud: { hud.append($0) })

        controller.delete(removed)

        XCTAssertEqual(store.entries.map(\.id), [kept.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: removed.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: removed.id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: kept.id).path))
        XCTAssertEqual(hud, [], "delete shows no HUD")
    }

    // MARK: - Clear

    func testClearWithConfirmationEmptiesTheHistoryAndRemovesFiles() throws {
        var entries: [HistoryEntry] = []
        for index in 0..<2 {
            entries.append(try store.insert(
                image: try makeImage(width: 10 + index, height: 8),
                kind: .screen
            ))
        }
        var confirmations = 0
        var hud: [String] = []
        let controller = makeController(
            hud: { hud.append($0) },
            confirmClear: {
                confirmations += 1
                return true
            }
        )

        controller.clear()

        XCTAssertEqual(confirmations, 1)
        XCTAssertTrue(store.entries.isEmpty)
        for entry in entries {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pngURL(for: entry.id).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL(for: entry.id).path))
        }
        XCTAssertEqual(hud, [])
    }

    func testClearWithoutConfirmationKeepsEverything() throws {
        let entry = try store.insert(
            image: try makeImage(width: 10, height: 8),
            kind: .screen
        )
        var confirmations = 0
        let controller = makeController(confirmClear: {
            confirmations += 1
            return false
        })

        controller.clear()

        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual(store.entries.map(\.id), [entry.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngURL(for: entry.id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL(for: entry.id).path))
    }

    // MARK: - Window

    func testWindowIsTitledHistoryAt960By680() {
        let controller = makeController()

        XCTAssertEqual(controller.window?.title, "History")
        XCTAssertEqual(
            controller.window?.contentView?.frame.size,
            NSSize(width: 960, height: 680)
        )
        XCTAssertEqual(controller.window?.contentMinSize, NSSize(width: 640, height: 480))
        let expectedStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        XCTAssertEqual(controller.window?.styleMask.intersection(expectedStyle) ?? [], expectedStyle)
        XCTAssertEqual(controller.window?.isReleasedWhenClosed, false)
    }

    // MARK: - Helpers

    private func makeController(
        hud: @escaping (String) -> Void = { _ in },
        onEdit: @escaping (HistoryEntry) -> Void = { _ in },
        copyImage: @escaping (CGImage, NSPasteboard) -> Bool = PasteboardWriter.copy,
        pasteImage: @escaping (CGImage, NSPasteboard) -> PasteService.Outcome = { _, _ in .copied },
        confirmClear: @escaping () -> Bool = { true },
        presentAccessibilityAlert: @escaping () -> Void = {}
    ) -> HistoryWindowController {
        let controller = HistoryWindowController(
            store: store,
            settings: SettingsStore(defaults: defaults),
            onHUD: hud,
            onEdit: onEdit,
            onCaptureScreen: {},
            onCaptureArea: {},
            onCaptureWindow: {},
            dependencies: HistoryWindowController.Dependencies(
                pasteboard: pasteboard,
                copyImage: copyImage,
                pasteImage: pasteImage,
                confirmClear: confirmClear,
                presentAccessibilityAlert: presentAccessibilityAlert
            )
        )
        controllers.append(controller)
        return controller
    }

    private func pngURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).png")
    }

    private func jsonURL(for entryID: UUID) -> URL {
        directory.appendingPathComponent("\(entryID.uuidString).json")
    }

    private func makeImage(
        width: Int,
        height: Int,
        red: CGFloat = 0.2,
        green: CGFloat = 0.6,
        blue: CGFloat = 0.9
    ) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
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

    private func loadImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
