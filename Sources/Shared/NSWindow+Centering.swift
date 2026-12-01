import AppKit

extension NSWindow {
    /// Centres the window on the given screen, defaulting to the main screen.
    func center(on screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = self.frame
        frame.origin = CGPoint(
            x: visible.midX - frame.width / 2,
            y: visible.midY - frame.height / 2
        )
        setFrame(frame, display: false)
    }

    /// Centres the window on the screen that currently contains the mouse.
    func centerOnMouseScreen() {
        let mouse = NSEvent.mouseLocation
        center(on: NSScreen.screens.first { $0.frame.contains(mouse) })
    }
}
