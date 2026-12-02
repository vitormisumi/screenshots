import AppKit

/// Records the last app other than this one that became frontmost, so a paste
/// can return to it. Self means the same process or the same bundle identifier:
/// two processes with one bundle identifier are the same app.
@MainActor
final class PreviousAppTracker {
    struct Identity: Equatable, Sendable {
        let processIdentifier: pid_t
        let bundleIdentifier: String?
    }

    private(set) var lastIdentity: Identity?

    var target: NSRunningApplication? {
        guard let lastIdentity,
              let app = NSRunningApplication(processIdentifier: lastIdentity.processIdentifier),
              !app.isTerminated else {
            return nil
        }
        // A recycled PID can name an unrelated app; when the recorded identity
        // carries a bundle identifier, only that same app is a valid target.
        if let bundleIdentifier = lastIdentity.bundleIdentifier,
           app.bundleIdentifier != bundleIdentifier {
            return nil
        }
        return app
    }

    var isObserving: Bool { observer != nil }

    private let ownIdentity: Identity
    private let center: NotificationCenter
    private let frontmost: () -> NSRunningApplication?
    private var observer: NSObjectProtocol?

    init(
        ownProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        frontmost: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    ) {
        self.ownIdentity = Identity(
            processIdentifier: ownProcessIdentifier,
            bundleIdentifier: ownBundleIdentifier
        )
        self.center = center
        self.frontmost = frontmost
    }

    deinit {
        if let observer {
            center.removeObserver(observer)
        }
    }

    /// Starts observing activations and records the current frontmost app as a
    /// fallback. Calling it again while observing does nothing.
    func start() {
        guard observer == nil else { return }
        observer = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                        as? NSRunningApplication else {
                    return
                }
                self.record(Self.identity(of: app))
            }
        }
        recordFrontmostApp()
    }

    /// Stops observing. Calling it while not observing does nothing.
    func stop() {
        guard let observer else { return }
        center.removeObserver(observer)
        self.observer = nil
    }

    func recordFrontmostApp() {
        guard let app = frontmost() else { return }
        record(Self.identity(of: app))
    }

    func record(_ identity: Identity) {
        guard Self.shouldTrack(identity, own: ownIdentity) else { return }
        lastIdentity = identity
    }

    static func shouldTrack(_ identity: Identity, own: Identity) -> Bool {
        if identity.processIdentifier == own.processIdentifier {
            return false
        }
        if let ownBundleIdentifier = own.bundleIdentifier,
           identity.bundleIdentifier == ownBundleIdentifier {
            return false
        }
        return true
    }

    private static func identity(of app: NSRunningApplication) -> Identity {
        Identity(
            processIdentifier: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier
        )
    }
}
