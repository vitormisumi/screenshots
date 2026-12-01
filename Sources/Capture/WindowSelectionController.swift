import AppKit
import ScreenCaptureKit

struct WindowCandidate {
    let window: SCWindow
    let rect: CGRect
    let label: String
}

/// Hover-to-pick window selection over a frozen, dimmed display. The result is
/// nil when cancelled with Esc.
@MainActor
final class WindowSelectionController {
    private let frozenImage: CGImage
    private var panel: SelectionPanel?
    private var view: WindowSelectionView?
    private var continuation: CheckedContinuation<SCWindow?, Never>?

    init(frozenImage: CGImage) {
        self.frozenImage = frozenImage
    }

    func select(on screen: NSScreen, content: SCShareableContent) async -> SCWindow? {
        let candidates = candidates(for: screen, content: content)
        let panel = SelectionPanel.overlay(on: screen)
        let view = WindowSelectionView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            frozenImage: frozenImage,
            candidates: candidates
        )
        view.onFinish = { [weak self] window in
            self?.finish(window)
        }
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

    private func finish(_ window: SCWindow?) {
        guard let continuation else { return }
        self.continuation = nil

        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        view = nil

        continuation.resume(returning: window)
    }

    private func candidates(for screen: NSScreen, content: SCShareableContent) -> [WindowCandidate] {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            return []
        }
        let displayBounds = CGRect(origin: .zero, size: display.frame.size)
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier

        return content.windows.compactMap { window -> WindowCandidate? in
            guard window.isOnScreen,
                  window.windowLayer == 0,
                  window.frame.width >= 40,
                  window.frame.height >= 40,
                  window.owningApplication != nil,
                  window.owningApplication?.processID != ownProcessID,
                  window.owningApplication?.bundleIdentifier != ownBundleID else {
                return nil
            }

            let rect = ScreenGeometry.appKitRect(
                forWindowFrame: window.frame,
                displayFrame: display.frame
            )
            guard displayBounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else {
                return nil
            }
            return WindowCandidate(window: window, rect: rect, label: Self.label(for: window))
        }
    }

    private static func label(for window: SCWindow) -> String {
        let app = window.owningApplication?.applicationName ?? "Window"
        if let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            let text = "\(app) — \(title)"
            return text.count > 80 ? String(text.prefix(77)) + "…" : text
        }
        return app
    }
}

/// Draws the frozen display, the dim layer, and the hovered window outline with
/// its app/title badge.
final class WindowSelectionView: NSView {
    var onFinish: ((SCWindow?) -> Void)?

    private let frozenImage: NSImage
    private let candidates: [WindowCandidate]
    private var hovered: WindowCandidate?
    private var trackingArea: NSTrackingArea?

    init(frame: NSRect, frozenImage: CGImage, candidates: [WindowCandidate]) {
        self.frozenImage = NSImage(cgImage: frozenImage, size: frame.size)
        self.candidates = candidates
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
        if let hovered {
            onFinish?(hovered.window)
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

    override func draw(_ dirtyRect: NSRect) {
        frozenImage.draw(in: bounds)
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()

        guard let hovered else { return }

        NSColor.controlAccentColor.setStroke()
        let outline = NSBezierPath(rect: hovered.rect)
        outline.lineWidth = 2
        outline.stroke()

        drawBadge(hovered.label, near: hovered.rect)
    }

    private func updateHover(at point: CGPoint) {
        let candidate = candidates
            .filter { $0.rect.contains(point) }
            .min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        if candidate?.window.windowID != hovered?.window.windowID {
            hovered = candidate
            needsDisplay = true
        }
    }

    private func drawBadge(_ string: String, near rect: CGRect) {
        let text = string as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let padding = CGSize(width: 8, height: 4)
        let width = min(textSize.width + padding.width * 2, bounds.width - 16)
        let height = textSize.height + padding.height * 2

        var origin = CGPoint(x: rect.minX, y: rect.maxY + 6)
        if origin.y + height > bounds.maxY {
            origin.y = rect.minY - height - 6
        }
        origin.x = min(max(origin.x, 8), bounds.maxX - width - 8)
        origin.y = min(max(origin.y, 8), bounds.maxY - height - 8)

        let badgeRect = CGRect(x: origin.x, y: origin.y, width: width, height: height)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6).fill()
        text.draw(
            in: CGRect(
                x: badgeRect.minX + padding.width,
                y: badgeRect.minY + padding.height,
                width: width - padding.width * 2,
                height: textSize.height
            ),
            withAttributes: attributes
        )
    }
}
