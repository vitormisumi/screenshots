import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

/// Delivers a captured image either by copying it, or by copying it and sending
/// ⌘V to the app the user was in before. Synthetic keystrokes need Accessibility
/// permission; without it the image is still copied and the caller explains why.
@MainActor
final class PasteService {
    enum Outcome: Equatable {
        case copied
        case pasted
        case accessibilityRequired
        case copyFailed
    }

    struct Target {
        /// Returns `false` when the application could not be activated.
        let activate: () -> Bool
    }

    struct Dependencies {
        var isAccessibilityTrusted: (_ prompt: Bool) -> Bool
        var hide: () -> Void
        var postCommandV: () -> Void
        var schedule: (_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Void
    }

    static let pasteDelay: TimeInterval = 0.2

    private let dependencies: Dependencies

    init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
    }

    /// Copies the image, then pastes into `target` when one is known and
    /// Accessibility is granted. A missing target or permission degrades to copy;
    /// a failed activation also degrades to copy, since a paste sent to the
    /// wrong app is worse than no paste. A failed pasteboard write reports
    /// `.copyFailed` and does nothing else.
    @discardableResult
    func deliver(
        image: CGImage,
        to target: Target?,
        pasteboard: NSPasteboard
    ) -> Outcome {
        guard PasteboardWriter.copy(image, to: pasteboard) else {
            return .copyFailed
        }
        guard let target else {
            return .copied
        }

        // Check silently first so a trusted user is never shown a prompt; only an
        // untrusted user gets the one prompting check.
        let isTrusted = dependencies.isAccessibilityTrusted(false)
            || dependencies.isAccessibilityTrusted(true)
        guard isTrusted else {
            return .accessibilityRequired
        }

        // The image is already on the pasteboard. Only a target that really
        // became frontmost gets the synthetic ⌘V, so a failed activation leaves
        // the image merely copied instead of pasting into the wrong app.
        guard target.activate() else {
            return .copied
        }

        dependencies.hide()
        // Capture the command rather than self: a per-action service released
        // before the delay must still paste, since the caller got `.pasted`.
        let post = dependencies.postCommandV
        dependencies.schedule(Self.pasteDelay, post)
        return .pasted
    }
}

extension PasteService.Dependencies {
    static var live: PasteService.Dependencies {
        PasteService.Dependencies(
            isAccessibilityTrusted: { prompt in
                let options = [
                    kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
                ] as CFDictionary
                return AXIsProcessTrustedWithOptions(options)
            },
            hide: {
                NSApp.hide(nil)
            },
            postCommandV: {
                let source = CGEventSource(stateID: .hidSystemState)
                let keyDown = CGEvent(
                    keyboardEventSource: source,
                    virtualKey: CGKeyCode(kVK_ANSI_V),
                    keyDown: true
                )
                let keyUp = CGEvent(
                    keyboardEventSource: source,
                    virtualKey: CGKeyCode(kVK_ANSI_V),
                    keyDown: false
                )
                keyDown?.flags = .maskCommand
                keyUp?.flags = .maskCommand
                keyDown?.post(tap: .cghidEventTap)
                keyUp?.post(tap: .cghidEventTap)
            },
            schedule: { delay, action in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        action()
                    }
                }
            }
        )
    }
}
