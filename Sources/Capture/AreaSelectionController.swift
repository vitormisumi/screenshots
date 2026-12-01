import AppKit

/// A borderless panel that can take keyboard focus without becoming a regular
/// app window.
final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A transparent overlay covering exactly one display, above the status bar.
    static func overlay(on screen: NSScreen) -> SelectionPanel {
        let panel = SelectionPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        return panel
    }
}

/// Live click-drag area selection on one display. The result is in display-local
/// AppKit points; nil means cancelled.
@MainActor
final class AreaSelectionController {
    private var panel: SelectionPanel?
    private var view: AreaSelectionView?
    private var continuation: CheckedContinuation<CGRect?, Never>?

    func select(on screen: NSScreen, pixelScale: CGFloat) async -> CGRect? {
        let panel = SelectionPanel.overlay(on: screen)
        let view = AreaSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.onFinish = { [weak self] rect in
            self?.finish(rect)
        }
        view.pixelScale = pixelScale
        panel.contentView = view
        self.panel = panel
        self.view = view

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
        }
    }

    private func finish(_ rect: CGRect?) {
        guard let continuation else { return }
        self.continuation = nil

        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        view = nil

        continuation.resume(returning: rect)
    }
}

/// Draws the dimmed overlay, the punched-clear selection, its accent border and
/// the live size badge. Click-drag only; no handles and no move after release.
final class AreaSelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    /// The display filter's point-to-pixel scale, so the badge matches the PNG.
    var pixelScale: CGFloat = 1

    private var dragStart: CGPoint?
    private var selection: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        if !selection.isEmpty {
            path.appendRect(selection)
            path.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.45).setFill()
        path.fill()

        guard !selection.isEmpty else { return }

        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 1
        border.stroke()

        drawBadge()
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let current = convert(event.locationInWindow, from: nil)
        selection = CGRect(
            x: min(dragStart.x, current.x),
            y: min(dragStart.y, current.y),
            width: abs(current.x - dragStart.x),
            height: abs(current.y - dragStart.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil

        if selection.width < 4 || selection.height < 4 {
            onFinish?(nil)
        } else {
            onFinish?(selection)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onFinish?(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish?(nil)
    }

    private func drawBadge() {
        let width = Int((selection.width * pixelScale).rounded())
        let height = Int((selection.height * pixelScale).rounded())
        let text = "\(width) × \(height)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let padding = CGSize(width: 8, height: 4)
        let badgeWidth = textSize.width + padding.width * 2
        let badgeHeight = textSize.height + padding.height * 2

        var origin = CGPoint(x: selection.minX, y: selection.maxY + 6)
        if origin.y + badgeHeight > bounds.maxY {
            // No room above: sit below the selection rather than inside it.
            origin.y = selection.minY - badgeHeight - 6
        }
        origin.x = min(max(origin.x, 0), max(0, bounds.maxX - badgeWidth))
        origin.y = max(origin.y, bounds.minY)

        let badgeRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: badgeWidth,
            height: badgeHeight
        )

        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6).fill()
        text.draw(
            at: CGPoint(x: badgeRect.minX + padding.width, y: badgeRect.minY + padding.height),
            withAttributes: attributes
        )
    }
}
