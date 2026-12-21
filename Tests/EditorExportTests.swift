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

        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: true, hasSelection: false), .pass)
        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: true, hasSelection: true), .pass)
        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: false, hasSelection: true), .deselect)
        XCTAssertEqual(decision(esc, "\u{1b}", none, editing: false, hasSelection: false), .copy)

        XCTAssertEqual(decision(c, "c", command, editing: true, hasSelection: false), .pass)
        XCTAssertEqual(decision(c, "c", command, editing: false, hasSelection: false), .copy)

        XCTAssertEqual(decision(s, "s", command, editing: true, hasSelection: false), .save)
        XCTAssertEqual(decision(s, "s", command, editing: false, hasSelection: false), .save)

        // Unrelated keys keep their existing meaning.
        XCTAssertEqual(decision(s, "s", none, editing: false, hasSelection: false), .pass)
        XCTAssertEqual(decision(z, "z", command, editing: false, hasSelection: false), .pass)
        XCTAssertEqual(decision(z, "z", commandShift, editing: false, hasSelection: false), .pass)
        XCTAssertEqual(decision(delete, "\u{7f}", none, editing: false, hasSelection: false), .pass)
        XCTAssertEqual(decision(leftArrow, "\u{f702}", none, editing: false, hasSelection: false), .pass)
        XCTAssertEqual(decision(leftArrow, "\u{f702}", none, editing: false, hasSelection: true), .pass)

        // The export shortcuts are command-only (and ⌘S rejects Shift too).
        // Any other modifier combination passes so the system or the focused
        // control keeps the event.
        XCTAssertEqual(
            decision(c, "c", [.command, .option], editing: false, hasSelection: false),
            .pass
        )
        XCTAssertEqual(
            decision(c, "c", [.command, .control], editing: false, hasSelection: false),
            .pass
        )
        XCTAssertEqual(
            decision(s, "s", [.command, .shift], editing: false, hasSelection: false),
            .pass
        )
        XCTAssertEqual(decision(s, "s", [.option], editing: false, hasSelection: false), .pass)
        XCTAssertEqual(
            decision(s, "s", [.command, .option], editing: false, hasSelection: false),
            .pass
        )

        // Plain arrows stay nudges only while something is selected.
        for arrow in [leftArrow, 124, 125, 126] as [UInt16] {
            XCTAssertTrue(CanvasView.isNudgeKey(arrow, hasSelection: true))
            XCTAssertFalse(CanvasView.isNudgeKey(arrow, hasSelection: false))
            XCTAssertEqual(
                decision(arrow, "\u{f702}", none, editing: false, hasSelection: false),
                .pass
            )
        }
        XCTAssertFalse(CanvasView.isNudgeKey(delete, hasSelection: true))
    }

    func testNudgeKeysRequireASelection() {
        for keyCode in [123, 124, 125, 126] as [UInt16] {
            XCTAssertTrue(
                CanvasView.isNudgeKey(keyCode, hasSelection: true),
                "arrow \(keyCode) nudges the selection"
            )
            XCTAssertFalse(
                CanvasView.isNudgeKey(keyCode, hasSelection: false),
                "arrow \(keyCode) belongs to the focused control without a selection"
            )
        }
        XCTAssertFalse(CanvasView.isNudgeKey(8, hasSelection: true), "letters are not nudges")
        XCTAssertFalse(CanvasView.isNudgeKey(53, hasSelection: true), "Esc is not a nudge")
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

        // ESC with a selected annotation deselects instead of copying.
        let annotation = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 18, y: 8)],
            color: .red,
            lineWidth: 2
        )
        canvas.state.add(annotation)
        canvas.state.selectedAnnotationID = annotation.id
        XCTAssertNotNil(canvas.state.selectedAnnotation)

        canvas.keyDown(with: try keyEvent("\u{1b}", keyCode: 53, modifiers: []))
        XCTAssertNil(canvas.state.selectedAnnotationID, "ESC deselects the annotation")
        XCTAssertEqual(copies, 1, "deselecting does not copy")

        // ESC with nothing selected copies as before.
        canvas.keyDown(with: try keyEvent("\u{1b}", keyCode: 53, modifiers: []))
        XCTAssertEqual(copies, 2, "the second ESC copies the image")

        canvas.keyDown(with: try keyEvent("s", keyCode: 1, modifiers: [.command]))
        XCTAssertEqual(saves, 1)

        // A plain "s" stays a tool letter.
        canvas.keyDown(with: try keyEvent("s", keyCode: 1, modifiers: []))
        XCTAssertEqual(canvas.state.tool, .spotlight)
        XCTAssertEqual(saves, 1)
    }

    func testCommitInlineTextForExportCommitsOnlyAnOpenFieldOnce() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let canvas = CanvasView(state: EditorState(image: try makeImage(width: 200, height: 150)))
        canvas.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        window.contentView = canvas
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        XCTAssertFalse(
            canvas.commitInlineTextForExport(),
            "nothing open: the seam is a no-op"
        )

        canvas.state.tool = .text
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, location: CGPoint(x: 100, y: 75)))
        XCTAssertEqual(
            canvas.state.annotations.filter { $0.kind == .text }.count,
            1,
            "the press opens one text annotation"
        )
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Typed", replacementRange: editor.selectedRange())
        XCTAssertTrue(canvas.state.isInlineTextEditing, "the field is open before the export")

        XCTAssertTrue(
            canvas.commitInlineTextForExport(),
            "an open field is committed"
        )
        XCTAssertEqual(canvas.state.annotations.first?.text, "Typed")
        XCTAssertFalse(canvas.state.isInlineTextEditing, "the commit closes the edit")
        XCTAssertNil(canvas.editingTextID)
        XCTAssertFalse(canvas.subviews.contains { $0 is NSTextField }, "the field is torn down")

        XCTAssertFalse(
            canvas.commitInlineTextForExport(),
            "a field the keyboard path already committed is not committed again"
        )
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

    func testExportCopyReportsTheFlattenedImageExactlyOnce() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.copy.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        var exported: [CGImage] = []

        let controller = EditorWindowController(
            image: try makeImage(width: 20, height: 10),
            kind: .screen,
            settings: makeSettings(),
            onHUD: { _ in },
            pasteboard: pasteboard,
            onImageExported: { exported.append($0) }
        )
        controller.showWindow(nil)
        defer { controller.close() }
        controller.state.add(Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 18, y: 8)],
            color: .red,
            lineWidth: 2
        ))

        controller.exportCopy()

        XCTAssertEqual(exported.count, 1, "copy reports the flattened image exactly once")
        XCTAssertEqual(exported.first?.width, 20, "the reported image keeps the base size")
        XCTAssertEqual(exported.first?.height, 10, "the reported image keeps the base size")
    }

    func testExportSaveReportsTheFlattenedImageExactlyOnce() throws {
        let settings = makeSettings()
        settings.saveDirectory = tempDirectory
        settings.filenameTemplate = "Shot {kind}"
        var exported: [CGImage] = []

        let controller = EditorWindowController(
            image: try makeImage(width: 20, height: 10),
            kind: .area,
            settings: settings,
            onHUD: { _ in },
            onImageExported: { exported.append($0) }
        )
        controller.showWindow(nil)
        defer { controller.close() }
        controller.state.add(Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 2, y: 2), CGPoint(x: 18, y: 8)],
            color: .red,
            lineWidth: 2
        ))

        controller.exportSave()

        XCTAssertEqual(exported.count, 1, "save reports the flattened image exactly once")
        XCTAssertEqual(exported.first?.width, 20, "the reported image keeps the base size")
        XCTAssertEqual(exported.first?.height, 10, "the reported image keeps the base size")
    }

    func testFailedExportSaveDoesNotReportTheImage() throws {
        let settings = makeSettings()
        let notADirectory = tempDirectory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: notADirectory)
        settings.saveDirectoryPath = notADirectory.path
        var exported = 0

        let controller = EditorWindowController(
            image: try makeImage(),
            kind: .window,
            settings: settings,
            onHUD: { _ in },
            onImageExported: { _ in exported += 1 }
        )
        controller.showWindow(nil)
        defer { controller.close() }

        controller.exportSave()

        XCTAssertEqual(exported, 0, "a failed save reports nothing")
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

    func testExportSaveCommitsTheOpenInlineTextBeforeRendering() throws {
        let settings = makeSettings()
        settings.saveDirectory = tempDirectory
        settings.filenameTemplate = "Shot {kind}"
        var hud: [String] = []

        let controller = EditorWindowController(
            image: try makeImage(width: 400, height: 200, background: .black),
            kind: .area,
            settings: settings,
            onHUD: { hud.append($0) }
        )
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        defer { controller.close() }

        let canvas = try XCTUnwrap(
            findCanvas(in: controller.window?.contentView),
            "the editor hosts a canvas"
        )
        let annotationID = try openInlineText(in: canvas, typing: "MMMM")

        XCTAssertTrue(controller.state.isInlineTextEditing, "the bubble is still open")

        // This is the pill path: it does not resign the field first.
        controller.exportSave()

        let written = try XCTUnwrap(
            controller.state.annotations.first { $0.id == annotationID }
        )
        XCTAssertEqual(written.text, "MMMM", "the export commits the typed text")
        XCTAssertFalse(controller.state.isInlineTextEditing, "the export closes the edit")
        XCTAssertEqual(hud, ["Saved to Shot Area.png"])

        let url = tempDirectory.appendingPathComponent("Shot Area.png")
        let saved = try XCTUnwrap(loadImage(at: url))
        XCTAssertTrue(
            containsWhiteGlyph(saved),
            "the typed glyphs are flattened into the written PNG"
        )
    }

    func testExportCopyCommitsTheOpenInlineTextBeforeRendering() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.copy.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        var hud: [String] = []

        let controller = EditorWindowController(
            image: try makeImage(width: 400, height: 200, background: .black),
            kind: .screen,
            settings: makeSettings(),
            onHUD: { hud.append($0) },
            pasteboard: pasteboard
        )
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        defer { controller.close() }

        let canvas = try XCTUnwrap(
            findCanvas(in: controller.window?.contentView),
            "the editor hosts a canvas"
        )
        let annotationID = try openInlineText(in: canvas, typing: "MMMM")

        controller.exportCopy()

        let written = try XCTUnwrap(
            controller.state.annotations.first { $0.id == annotationID }
        )
        XCTAssertEqual(written.text, "MMMM", "the copy commits the typed text")
        XCTAssertFalse(controller.state.isInlineTextEditing, "the copy closes the edit")
        XCTAssertEqual(hud, ["Copied"])

        let png = try XCTUnwrap(pasteboard.pasteboardItems?.first?.data(forType: .png))
        let copied = try XCTUnwrap(loadImage(from: png))
        XCTAssertTrue(
            containsWhiteGlyph(copied),
            "the typed glyphs are flattened into the copied PNG"
        )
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
        editing: Bool,
        hasSelection: Bool
    ) -> CanvasView.EditorCommand {
        CanvasView.editorCommand(
            keyCode: keyCode,
            characters: characters,
            modifiers: modifiers,
            isEditingText: editing,
            hasSelection: hasSelection
        )
    }

    private func makeSettings() -> SettingsStore {
        SettingsStore(defaults: defaults)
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

    /// Drives the text tool through a press, then types into the live field.
    /// Returns the annotation id so the export can assert the committed text.
    private func openInlineText(in canvas: CanvasView, typing text: String) throws -> UUID {
        canvas.state.tool = .text
        let location = canvas.convert(
            CGPoint(x: max(canvas.bounds.midX, 1), y: max(canvas.bounds.midY, 1)),
            to: nil
        )
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, location: location))
        let id = try XCTUnwrap(canvas.editingTextID, "the press opens an inline field")
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let editor = try XCTUnwrap(
            field.currentEditor() as? NSTextView,
            "a window-backed field creates a field editor"
        )
        editor.insertText(text, replacementRange: editor.selectedRange())
        return id
    }

    private func findCanvas(in view: NSView?) -> CanvasView? {
        guard let view else { return nil }
        if let canvas = view as? CanvasView {
            return canvas
        }
        for subview in view.subviews {
            if let canvas = findCanvas(in: subview) {
                return canvas
            }
        }
        return nil
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        location: CGPoint
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0
        ))
    }

    /// True when the image contains a near-white pixel. The export tests fill
    /// the base image black, so white can only come from committed glyphs.
    private func containsWhiteGlyph(_ image: CGImage) -> Bool {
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
        for index in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[index] > 220, bytes[index + 1] > 220, bytes[index + 2] > 220 {
                return true
            }
        }
        return false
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
