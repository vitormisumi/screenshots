import AppKit

/// A small non-activating panel that reports the result of a capture at the
/// bottom centre of the mouse screen for 1.4 s, then fades out.
@MainActor
final class HUDPanel {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var dismissWorkItem: DispatchWorkItem?
    private var generation = 0

    func show(_ text: String) {
        let panel = panel ?? makePanel()
        self.panel = panel
        label?.stringValue = text
        layout(panel: panel)

        generation &+= 1
        let currentGeneration = generation

        dismissWorkItem?.cancel()
        // Override a fade that may still be in flight so a rapid second HUD
        // stays fully visible.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.fadeOut(generation: currentGeneration)
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func fadeOut(generation: Int) {
        guard generation == self.generation, let panel else { return }
        let fadeGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            // The completion runs on the main thread after the fade.
            MainActor.assumeIsolated {
                // A show() that landed during the fade owns the panel now.
                guard let self, fadeGeneration == self.generation else { return }
                panel?.orderOut(nil)
                panel?.alphaValue = 1
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: effect.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -10),
        ])

        panel.contentView = effect
        self.label = label
        return panel
    }

    private func layout(panel: NSPanel) {
        guard let label else { return }
        let fitting = label.intrinsicContentSize
        let width = max(120, ceil(fitting.width) + 32)
        let height = max(36, ceil(fitting.height) + 20)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? .zero
        let origin = CGPoint(x: visible.midX - width / 2, y: visible.minY + 60)
        panel.setFrame(
            CGRect(origin: origin, size: CGSize(width: width, height: height)),
            display: true
        )
    }
}
