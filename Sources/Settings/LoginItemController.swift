import Foundation
import Observation
import ServiceManagement

/// The launch-at-login state shown in settings (spec §6).
enum LoginItemStatus: Equatable, Sendable {
    /// `SMAppService` reports `.enabled`.
    case enabled
    /// `SMAppService` reports `.notRegistered`.
    case disabled
    /// Registered but the user must allow it in Login Items.
    case requiresApproval
    /// The login item cannot be managed, with a user-facing reason
    /// (`.notFound` or an unknown system status).
    case unavailable(String)
}

/// The seam the controller talks to, so tests never touch `SMAppService`.
@MainActor
protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

/// Wraps `SMAppService.mainApp`, the only production implementation.
@MainActor
final class SystemLoginItemService: LoginItemService {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .disabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .unavailable(
                "Screenshots must be in /Applications to launch at login. Move the app there and try again."
            )
        @unknown default:
            return .unavailable("The login item status is unavailable on this Mac.")
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Keeps the launch-at-login toggle in step with `SMAppService`: the service is
/// the source of truth, and its state is mirrored into `SettingsStore` so the
/// preference survives even when the system state is not yet enabled.
@MainActor
@Observable
final class LoginItemController {
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let service: LoginItemService

    private(set) var status: LoginItemStatus
    private(set) var errorMessage: String?

    init(settings: SettingsStore, service: LoginItemService) {
        self.settings = settings
        self.service = service
        status = service.status
        syncSetting()
    }

    convenience init(settings: SettingsStore) {
        self.init(settings: settings, service: SystemLoginItemService())
    }

    /// On for both `.enabled` and `.requiresApproval`: the user asked for it and
    /// only approval is missing.
    var isOn: Bool {
        switch status {
        case .enabled, .requiresApproval:
            return true
        case .disabled, .unavailable:
            return false
        }
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't change launch at login. " + error.localizedDescription
        }
        // Always re-read the service, so a failure never leaves a stale toggle.
        status = service.status
        syncSetting()
    }

    /// Re-reads the service after a change made in System Settings.
    func refresh() {
        status = service.status
        syncSetting()
    }

    func openLoginItemsSettings() {
        service.openLoginItemsSettings()
    }

    private func syncSetting() {
        guard settings.launchAtLogin != isOn else { return }
        settings.launchAtLogin = isOn
    }
}
