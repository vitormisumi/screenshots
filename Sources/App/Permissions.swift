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
