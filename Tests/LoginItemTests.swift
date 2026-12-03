import XCTest

@testable import Screenshots

@MainActor
final class LoginItemTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        suiteName = "dev.vitor.screenshots.tests.login-item.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        XCTAssertNotNil(defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Initial state

    func testInitFromDisabledSyncsTheSettingToOff() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        settings.launchAtLogin = true

        let controller = LoginItemController(settings: settings, service: service)

        XCTAssertEqual(controller.status, .disabled)
        XCTAssertFalse(controller.isOn)
        XCTAssertFalse(controller.requiresApproval)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertNil(controller.errorMessage)
    }

    func testInitFromEnabledSyncsTheSettingToOn() {
        let service = FakeLoginItemService(status: .enabled)
        let settings = SettingsStore(defaults: defaults)

        let controller = LoginItemController(settings: settings, service: service)

        XCTAssertEqual(controller.status, .enabled)
        XCTAssertTrue(controller.isOn)
        XCTAssertFalse(controller.requiresApproval)
        XCTAssertTrue(settings.launchAtLogin)
    }

    func testInitFromRequiresApprovalCountsAsOnAndRequiresApproval() {
        let service = FakeLoginItemService(status: .requiresApproval)
        let settings = SettingsStore(defaults: defaults)

        let controller = LoginItemController(settings: settings, service: service)

        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.isOn)
        XCTAssertTrue(controller.requiresApproval)
        XCTAssertTrue(settings.launchAtLogin)
    }

    func testInitFromUnavailableLeavesTheToggleOff() {
        let service = FakeLoginItemService(status: .unavailable("Not in /Applications"))
        let settings = SettingsStore(defaults: defaults)
        settings.launchAtLogin = true

        let controller = LoginItemController(settings: settings, service: service)

        XCTAssertEqual(controller.status, .unavailable("Not in /Applications"))
        XCTAssertFalse(controller.isOn)
        XCTAssertFalse(controller.requiresApproval)
        XCTAssertFalse(settings.launchAtLogin)
    }

    // MARK: - Toggling

    func testEnablingRegistersOnceAndSyncsTheSetting() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)

        controller.setEnabled(true)

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertTrue(controller.isOn)
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertNil(controller.errorMessage)
    }

    func testRegisterSuccessCanRequireApprovalAndStillCountsAsOn() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)
        service.statusAfterRegister = .requiresApproval

        controller.setEnabled(true)

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.requiresApproval)
        XCTAssertTrue(controller.isOn)
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertNil(controller.errorMessage)
    }

    func testDisablingUnregistersOnceAndSyncsTheSetting() {
        let service = FakeLoginItemService(status: .enabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)

        controller.setEnabled(false)

        XCTAssertEqual(service.unregisterCallCount, 1)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(controller.status, .disabled)
        XCTAssertFalse(controller.isOn)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertNil(controller.errorMessage)
    }

    // MARK: - Failures

    func testRegisterFailureSurfacesTheErrorAndRefreshesTheStatus() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)
        service.registerError = LoginItemTestError(description: "Registration refused")
        service.statusAfterRegisterFailure = .requiresApproval

        controller.setEnabled(true)

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(controller.errorMessage, "Couldn't change launch at login. Registration refused")
        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.isOn)
        XCTAssertTrue(controller.requiresApproval)
        XCTAssertTrue(settings.launchAtLogin)
    }

    func testUnregisterFailureSurfacesTheErrorAndRefreshesTheStatus() {
        let service = FakeLoginItemService(status: .enabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)
        service.unregisterError = LoginItemTestError(description: "Removal refused")
        service.statusAfterUnregisterFailure = .disabled

        controller.setEnabled(false)

        XCTAssertEqual(service.unregisterCallCount, 1)
        XCTAssertEqual(controller.errorMessage, "Couldn't change launch at login. Removal refused")
        XCTAssertEqual(controller.status, .disabled)
        XCTAssertFalse(controller.isOn)
        XCTAssertFalse(settings.launchAtLogin)
    }

    func testASuccessfulToggleClearsAPreviousError() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)
        service.registerError = LoginItemTestError(description: "Registration refused")
        controller.setEnabled(true)
        service.registerError = nil

        controller.setEnabled(true)

        XCTAssertNil(controller.errorMessage)
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertTrue(settings.launchAtLogin)
    }

    func testRefreshPreservesTheErrorFromAFailedToggle() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)
        service.registerError = LoginItemTestError(description: "Registration refused")
        controller.setEnabled(true)

        controller.refresh()

        XCTAssertEqual(controller.errorMessage, "Couldn't change launch at login. Registration refused")
    }

    // MARK: - External changes

    func testRefreshPicksUpAnExternalChangeBothWays() {
        let service = FakeLoginItemService(status: .disabled)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)

        service.status = .requiresApproval
        controller.refresh()

        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.isOn)
        XCTAssertTrue(controller.requiresApproval)
        XCTAssertTrue(settings.launchAtLogin)

        service.status = .disabled
        controller.refresh()

        XCTAssertEqual(controller.status, .disabled)
        XCTAssertFalse(controller.isOn)
        XCTAssertFalse(settings.launchAtLogin)
    }

    // MARK: - Login Items settings

    func testOpenLoginItemsSettingsForwardsExactlyOnce() {
        let service = FakeLoginItemService(status: .requiresApproval)
        let settings = SettingsStore(defaults: defaults)
        let controller = LoginItemController(settings: settings, service: service)

        controller.openLoginItemsSettings()

        XCTAssertEqual(service.openSettingsCallCount, 1)
    }
}

// MARK: - Fakes

@MainActor
private final class FakeLoginItemService: LoginItemService {
    var status: LoginItemStatus
    var statusAfterRegister: LoginItemStatus = .enabled
    var statusAfterRegisterFailure: LoginItemStatus?
    var statusAfterUnregisterFailure: LoginItemStatus?
    var registerError: Error?
    var unregisterError: Error?
    private(set) var registerCallCount = 0
    private(set) var unregisterCallCount = 0
    private(set) var openSettingsCallCount = 0

    init(status: LoginItemStatus) {
        self.status = status
    }

    func register() throws {
        registerCallCount += 1
        if let registerError {
            if let statusAfterRegisterFailure {
                status = statusAfterRegisterFailure
            }
            throw registerError
        }
        status = statusAfterRegister
    }

    func unregister() throws {
        unregisterCallCount += 1
        if let unregisterError {
            if let statusAfterUnregisterFailure {
                status = statusAfterUnregisterFailure
            }
            throw unregisterError
        }
        status = .disabled
    }

    func openLoginItemsSettings() {
        openSettingsCallCount += 1
    }
}

private struct LoginItemTestError: LocalizedError {
    let description: String

    var errorDescription: String? { description }
}
