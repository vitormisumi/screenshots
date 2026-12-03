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
            image: try makeImage(width: 800, height: 600),
            kind: .screen
        )
        var hud: [String] = []
        var copiedImages: [CGImage] = []
        let controller = makeController(
            hud: { hud.append($0) },
            copyImage: { image, pasteboard in
                copiedImages.append(image)
                return PasteboardWriter.copy(image, to: pasteboard)
            }
        )

        controller.copy(entry)

        XCTAssertEqual(hud, ["Copied"])
        XCTAssertEqual(copiedImages.count, 1)
        XCTAssertEqual(
            copiedImages.first?.width,
            800,
            "copy receives the full stored image, not a thumbnail"
        )
        XCTAssertEqual(
            copiedImages.first?.height,
            600,
            "copy receives the full stored image, not a thumbnail"
        )
        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].types.contains(.png))
        XCTAssertTrue(items[0].types.contains(.tiff))
        let png = try XCTUnwrap(items[0].data(forType: .png))
        let copied = try XCTUnwrap(loadImage(from: png))
        XCTAssertEqual(copied.width, 800)
        XCTAssertEqual(copied.height, 600)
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
            image: try makeImage(width: 800, height: 600),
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
                800,
                "\(outcome) pastes the full stored image, not a thumbnail"
            )
            XCTAssertEqual(
                pastedImages.first?.height,
                600,
                "\(outcome) pastes the full stored image, not a thumbnail"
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

    func testEditClosesTheWindowBeforeForwardingTheEntry() throws {
        let entry = try store.insert(
            image: try makeImage(width: 24, height: 12),
            kind: .window
        )
        var edited: [HistoryEntry] = []
        var visibleWhenEditing: Bool?
        let probe = EditVisibilityProbe()
        let controller = makeController(onEdit: { entry in
            edited.append(entry)
            visibleWhenEditing = probe.controller?.window?.isVisible
        })
        probe.controller = controller
        controller.show()
        XCTAssertTrue(controller.window?.isVisible ?? false)

        controller.edit(entry)

        XCTAssertEqual(edited, [entry])
        XCTAssertEqual(
            visibleWhenEditing,
            false,
            "the window is already closed when onEdit runs"
        )
        XCTAssertFalse(controller.window?.isVisible ?? true, "edit closes the history window")
    }

    func testEditWithMissingImageKeepsTheWindowOpenAndReportsEditFailed() throws {
        let entry = try store.insert(
            image: try makeImage(width: 24, height: 12),
            kind: .window
        )
        try FileManager.default.removeItem(at: pngURL(for: entry.id))
        var hud: [String] = []
        var edited: [HistoryEntry] = []
        let controller = makeController(
            hud: { hud.append($0) },
            onEdit: { edited.append($0) }
        )
        controller.show()
        XCTAssertTrue(controller.window?.isVisible ?? false)

        controller.edit(entry)

        XCTAssertTrue(
            controller.window?.isVisible ?? false,
            "a missing image keeps the history window open"
        )
        XCTAssertEqual(edited, [], "a missing image is not opened in the editor")
        XCTAssertEqual(hud, ["Edit failed"])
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

    // MARK: - Accessibility description

    func testAccessibilityDescriptionNamesTheKindDateAndPixelSizeForEveryKind() throws {
        let date = try fixedDate(hour: 11, minute: 0)
        let expectedDate = date.formatted(date: .abbreviated, time: .shortened)

        for kind in CaptureKind.allCases {
            let entry = HistoryEntry(
                id: UUID(),
                createdAt: date,
                kind: kind,
                pixelWidth: 800,
                pixelHeight: 600,
                editedAt: nil
            )

            let description = HistoryCardView.accessibilityDescription(for: entry)

            XCTAssertTrue(
                description.contains("\(FilenameTemplate.kindName(for: kind)) capture"),
                "\(kind) is named in \(description)"
            )
            XCTAssertTrue(
                description.contains(expectedDate),
                "\(kind) carries the capture date in \(description)"
            )
            XCTAssertTrue(
                description.contains("800 by 600 pixels"),
                "\(kind) carries the spoken pixel size in \(description)"
            )
            XCTAssertFalse(
                description.contains("×"),
                "\(kind) speaks dimensions instead of the multiplication sign in \(description)"
            )
        }
    }

    func testAccessibilityDescriptionMarksAnEditedEntry() throws {
        let date = try fixedDate(hour: 11, minute: 0)
        let clean = HistoryEntry(
            id: UUID(),
            createdAt: date,
            kind: .screen,
            pixelWidth: 800,
            pixelHeight: 600,
            editedAt: nil
        )
        var edited = clean
        edited.editedAt = date.addingTimeInterval(60)

        let cleanDescription = HistoryCardView.accessibilityDescription(for: clean)
        let editedDescription = HistoryCardView.accessibilityDescription(for: edited)

        XCTAssertFalse(cleanDescription.contains("Edited"))
        XCTAssertTrue(
            editedDescription.hasPrefix(cleanDescription),
            "editing appends to the description: \(editedDescription)"
        )
        XCTAssertTrue(
            editedDescription.hasSuffix(", Edited"),
            "editing is called out: \(editedDescription)"
        )
    }

    func testDeleteAccessibilityHintWarnsThatDeletionSkipsConfirmation() {
        XCTAssertEqual(
            HistoryCardView.deleteAccessibilityHint,
            "Delete removes this capture immediately, without confirmation."
        )
    }

    // MARK: - Helpers

    private func fixedDate(hour: Int, minute: Int) throws -> Date {
        try XCTUnwrap(
            Calendar(identifier: .gregorian).date(
                from: DateComponents(
                    year: 2026,
                    month: 12,
                    day: 3,
                    hour: hour,
                    minute: minute
                )
            )
        )
    }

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

/// Holds the controller so an `onEdit` closure can inspect its window after the
/// controller exists, without capturing the variable being initialized.
private final class EditVisibilityProbe {
    var controller: HistoryWindowController?
}
