import AppKit
import ScreenCaptureKit

/// Screen Recording permission handling. The first ScreenCaptureKit call is the
/// preflight: it triggers the system prompt, and a denial comes back as
/// `SCStreamError.userDeclined`.
@MainActor
enum Permissions {
    static let screenRecordingSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!

    static func isScreenRecordingDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.userDeclined.rawValue
    }

    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    /// Shown when a history paste had to fall back to copying because synthetic
    /// keystrokes are not allowed.
    static func accessibilityDeniedAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Paste needs Accessibility access"
        alert.informativeText = """
            The screenshot was copied to the clipboard. Allow Screenshots under \
            System Settings › Privacy & Security › Accessibility to paste it \
            automatically.
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "OK")
        return alert
    }

    static func presentAccessibilityDeniedAlert() {
        NSApp.activate()
        let alert = accessibilityDeniedAlert()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(accessibilitySettingsURL)
        }
    }

    static func screenRecordingDeniedAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screen Recording access is required"
        alert.informativeText = """
            Screenshots needs Screen Recording access to capture your screen. \
            Enable it in System Settings › Privacy & Security › Screen Recording.
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func presentScreenRecordingDeniedAlert() {
        NSApp.activate()
        let alert = screenRecordingDeniedAlert()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(screenRecordingSettingsURL)
        }
    }

    static func presentCaptureFailedAlert(_ error: Error) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screenshot failed"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
