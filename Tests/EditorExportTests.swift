import AppKit
import ImageIO
import XCTest

@testable import Screenshots

@MainActor
final class EditorExportTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.editor-export.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotEditorExport-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
        super.tearDown()
    }

    // MARK: - Shortcut decisions

    func testEditorCommandDecisionTable() {
        let esc: UInt16 = 53
        let c: UInt16 = 8
        let s: UInt16 = 1
        let z: UInt16 = 6
        let delete: UInt16 = 51
        let leftArrow: UInt16 = 123
        let none: NSEvent.ModifierFlags = []
        let command: NSEvent.ModifierFlags = [.command]
        let commandShift: NSEvent.ModifierFlags = [.command, .shift]

        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: true), .pass)
        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: false), .copy)

        XCTAssertEqual(decision(c, "c", command, editing: true), .pass)
        XCTAssertEqual(decision(c, "c", command, editing: false), .copy)

        XCTAssertEqual(decision(s, "s", command, editing: true), .save)
        XCTAssertEqual(decision(s, "s", command, editing: false), .save)

        // Unrelated keys keep their existing meaning.
        XCTAssertEqual(decision(s, "s", none, editing: false), .pass)
        XCTAssertEqual(decision(z, "z", command, editing: false), .pass)
        XCTAssertEqual(decision(z, "z", commandShift, editing: false), .pass)
        XCTAssertEqual(decision(delete, "\u{7f}", none, editing: false), .pass)
        XCTAssertEqual(decision(leftArrow, "\u{f702}", none, editing: false), .pass)
    }

    func testKeyboardShortcutsInvokeCopyAndSave() throws {
        let canvas = CanvasView(state: EditorState(image: try makeImage()))
        var copies = 0
        var saves = 0
        canvas.onCopy = { copies += 1 }
        canvas.onSave = { saves += 1 }

        canvas.keyDown(with: try keyEvent("\u{1b}", keyCode: 53, modifiers: []))
        XCTAssertEqual(copies, 1)
        XCTAssertEqual(saves, 0)

        canvas.keyDown(with: try keyEvent("s", keyCode: 1, modifiers: [.command]))
        XCTAssertEqual(saves, 1)

        // A plain "s" stays a tool letter.
        canvas.keyDown(with: try keyEvent("s", keyCode: 1, modifiers: []))
        XCTAssertEqual(canvas.state.tool, .spotlight)
        XCTAssertEqual(saves, 1)
    }

    // MARK: - Export

    func testExportSaveWritesTheRenderedImageAndCloses() throws {
        let settings = makeSettings()
        settings.saveDirectory = tempDirectory
        settings.filenameTemplate = "Shot {kind}"
        var hud: [String] = []
        var closed = false

        let controller = EditorWindowController(
            image: try makeImage(width: 20, height: 10),
            kind: .area,
            settings: settings,
            onHUD: { hud.append($0) }
        )
        controller.onClose = { _ in closed = true }
        controller.state.add(Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 18, y: 8)],
            color: .red,
            lineWidth: 2
        ))
        controller.showWindow(nil)

        controller.exportSave()

        let url = tempDirectory.appendingPathComponent("Shot Area.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let saved = try XCTUnwrap(loadImage(at: url))
        XCTAssertEqual(saved.width, 20)
        XCTAssertEqual(saved.height, 10)
        let stroke = pixel(saved, x: 10, y: 2)
        XCTAssertGreaterThan(stroke.r, 200, "the rectangle stroke is flattened into the file")
        XCTAssertLessThan(stroke.g, 100)
        let untouched = pixel(saved, x: 10, y: 9)
        XCTAssertGreaterThan(untouched.r, 245)

        XCTAssertEqual(hud, ["Saved to Shot Area.png"])
        XCTAssertFalse(controller.window?.isVisible ?? true)
        XCTAssertTrue(closed)
    }

    func testExportCopyWritesPNGAndTIFFAndCloses() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.copy.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        var hud: [String] = []

        let controller = EditorWindowController(
            image: try makeImage(width: 20, height: 10),
            kind: .screen,
            settings: makeSettings(),
            onHUD: { hud.append($0) },
            pasteboard: pasteboard
        )
        controller.showWindow(nil)

        controller.exportCopy()

        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].types.contains(.png))
        XCTAssertTrue(items[0].types.contains(.tiff))
        let png = try XCTUnwrap(items[0].data(forType: .png))
        let copied = try XCTUnwrap(loadImage(from: png))
        XCTAssertEqual(copied.width, 20)
        XCTAssertEqual(copied.height, 10)

        XCTAssertEqual(hud, ["Copied"])
        XCTAssertFalse(controller.window?.isVisible ?? true)
    }

    func testSaveFailureShowsAnErrorHUDAndKeepsTheEditorOpen() throws {
        let settings = makeSettings()
        let notADirectory = tempDirectory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: notADirectory)
        settings.saveDirectoryPath = notADirectory.path

        var hud: [String] = []
        let controller = EditorWindowController(
            image: try makeImage(),
            kind: .window,
            settings: settings,
            onHUD: { hud.append($0) }
        )
        controller.showWindow(nil)

        controller.exportSave()

        XCTAssertEqual(hud.count, 1)
        XCTAssertTrue(
            hud[0].lowercased().contains("fail"),
            "the HUD reports the failure, got \(hud)"
        )
        XCTAssertTrue(controller.window?.isVisible ?? false, "the editor stays open")
        controller.close()
    }

    // MARK: - Helpers

    private func decision(
        _ keyCode: UInt16,
        _ characters: String?,
        _ modifiers: NSEvent.ModifierFlags,
        editing: Bool
    ) -> CanvasView.EditorCommand {
        CanvasView.editorCommand(
            keyCode: keyCode,
            characters: characters,
            modifiers: modifiers,
            isEditingText: editing
        )
    }

    private func makeSettings() -> SettingsStore {
        SettingsStore(defaults: defaults)
    }

    private func makeImage(width: Int = 20, height: Int = 10) throws -> CGImage {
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
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func keyEvent(
        _ characters: String,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func loadImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private struct Pixel {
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
