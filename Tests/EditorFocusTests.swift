import AppKit
import XCTest

@testable import Screenshots

/// Window-backed tests for the editor focus path. The retained-activation
/// retry in `EditorWindowController` is timing- and system-activation-dependent
/// and is manual-only; these tests cover the observable delegate behaviour.
@MainActor
final class EditorFocusTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.editor-focus.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testBecomingKeyPlacesTheCanvasAsFirstResponder() throws {
        let controller = try makeController()
        controller.showWindow(nil)
        defer { controller.close() }

        let window = try XCTUnwrap(controller.window)
        let canvas = try XCTUnwrap(findCanvas(in: window.contentView))

        // Prove the delegate is what restores focus, not the initial layout.
        window.makeFirstResponder(nil)
        XCTAssertFalse(window.firstResponder === canvas)

        window.delegate?.windowDidBecomeKey?(
            Notification(name: NSWindow.didBecomeKeyNotification, object: window)
        )

        XCTAssertTrue(
            window.firstResponder === canvas,
            "becoming key hands focus to the canvas"
        )
    }

    func testBecomingKeyDoesNotStealFocusFromAnOpenInlineTextField() throws {
        let controller = try makeController(width: 400, height: 200)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        defer { controller.close() }

        let window = try XCTUnwrap(controller.window)
        let canvas = try XCTUnwrap(findCanvas(in: window.contentView))
        try openInlineText(in: canvas, typing: "Typed")
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let editor = try XCTUnwrap(
            field.currentEditor() as? NSTextView,
            "a window-backed field creates a field editor"
        )
        XCTAssertTrue(window.firstResponder === editor, "the field holds focus")

        window.delegate?.windowDidBecomeKey?(
            Notification(name: NSWindow.didBecomeKeyNotification, object: window)
        )

        XCTAssertTrue(canvas.state.isInlineTextEditing, "the edit stays open")
        XCTAssertTrue(
            window.firstResponder === editor,
            "the open text field keeps focus while the window becomes key"
        )
    }

    // MARK: - Helpers

    private func makeController(width: Int = 20, height: Int = 10) throws -> EditorWindowController {
        EditorWindowController(
            image: try makeImage(width: width, height: height),
            kind: .area,
            settings: SettingsStore(defaults: defaults),
            onHUD: { _ in }
        )
    }

    private func makeImage(width: Int, height: Int) throws -> CGImage {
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
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func openInlineText(in canvas: CanvasView, typing text: String) throws {
        canvas.state.tool = .text
        let location = canvas.convert(
            CGPoint(x: max(canvas.bounds.midX, 1), y: max(canvas.bounds.midY, 1)),
            to: nil
        )
        canvas.mouseDown(with: try mouseEvent(.leftMouseDown, location: location))
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let editor = try XCTUnwrap(
            field.currentEditor() as? NSTextView,
            "a window-backed field creates a field editor"
        )
        editor.insertText(text, replacementRange: editor.selectedRange())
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
}
