import AppKit
import XCTest

@testable import Screenshots

@MainActor
final class PreviousAppTrackerTests: XCTestCase {
    private var center: NotificationCenter!
    private var tracker: PreviousAppTracker!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        center = NotificationCenter()
        tracker = PreviousAppTracker(
            ownProcessIdentifier: ProcessInfo.processInfo.processIdentifier,
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            center: center,
            frontmost: { nil }
        )
    }

    override func tearDown() {
        tracker?.stop()
        tracker = nil
        center = nil
        super.tearDown()
    }

    // MARK: - shouldTrack

    func testShouldTrackRejectsTheSameProcess() {
        let own = PreviousAppTracker.Identity(processIdentifier: 42, bundleIdentifier: "dev.vitor.screenshots")
        let other = PreviousAppTracker.Identity(processIdentifier: 42, bundleIdentifier: "com.example.other")

        XCTAssertFalse(PreviousAppTracker.shouldTrack(other, own: own))
    }

    func testShouldTrackRejectsTheSameBundleIdentifierOnAnotherProcess() {
        let own = PreviousAppTracker.Identity(processIdentifier: 42, bundleIdentifier: "dev.vitor.screenshots")
        let other = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "dev.vitor.screenshots")

        XCTAssertFalse(PreviousAppTracker.shouldTrack(other, own: own))
    }

    func testShouldTrackAcceptsADifferentProcessAndBundle() {
        let own = PreviousAppTracker.Identity(processIdentifier: 42, bundleIdentifier: "dev.vitor.screenshots")
        let other = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "com.apple.finder")

        XCTAssertTrue(PreviousAppTracker.shouldTrack(other, own: own))
    }

    func testShouldTrackAcceptsAnotherNilBundleAppWhenOurBundleIsNil() {
        let own = PreviousAppTracker.Identity(processIdentifier: 42, bundleIdentifier: nil)
        let other = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: nil)

        XCTAssertTrue(
            PreviousAppTracker.shouldTrack(other, own: own),
            "a nil own bundle must not make every nil-bundle app count as self"
        )
    }

    // MARK: - record

    func testRecordIgnoresSelfAndKeepsThePreviousTarget() {
        let previous = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "com.apple.finder")
        tracker.record(previous)

        tracker.record(PreviousAppTracker.Identity(
            processIdentifier: ProcessInfo.processInfo.processIdentifier,
            bundleIdentifier: Bundle.main.bundleIdentifier
        ))

        XCTAssertEqual(tracker.lastIdentity, previous)
    }

    func testRecordIgnoresAnotherProcessWithOurBundleIdentifier() {
        tracker.record(PreviousAppTracker.Identity(
            processIdentifier: 999,
            bundleIdentifier: Bundle.main.bundleIdentifier
        ))

        XCTAssertNil(tracker.lastIdentity)
    }

    func testRecordKeepsADifferentIdentity() {
        let identity = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "com.apple.finder")

        tracker.record(identity)

        XCTAssertEqual(tracker.lastIdentity, identity)
    }

    // MARK: - Observation lifecycle

    func testStartIsIdempotentAndStopIsIdempotent() {
        XCTAssertFalse(tracker.isObserving)

        tracker.start()
        XCTAssertTrue(tracker.isObserving)
        tracker.start()
        XCTAssertTrue(tracker.isObserving)

        tracker.stop()
        XCTAssertFalse(tracker.isObserving)
        tracker.stop()
        XCTAssertFalse(tracker.isObserving)

        tracker.start()
        XCTAssertTrue(tracker.isObserving, "start works again after stop")
        tracker.stop()
    }

    // MARK: - target

    func testTargetIsNilForAnUnknownProcess() {
        tracker.record(PreviousAppTracker.Identity(processIdentifier: 999_999, bundleIdentifier: "does.not.exist"))

        XCTAssertNil(tracker.target)
    }

    func testTargetResolvesARunningApp() throws {
        let finder = try finderIfRunning()
        tracker.record(PreviousAppTracker.Identity(
            processIdentifier: finder.processIdentifier,
            bundleIdentifier: finder.bundleIdentifier
        ))

        let target = try XCTUnwrap(tracker.target)
        XCTAssertEqual(target.processIdentifier, finder.processIdentifier)
        XCTAssertEqual(target.bundleIdentifier, finder.bundleIdentifier)
    }

    func testTargetResolvesANilBundleIdentityByProcessIdentifier() throws {
        let finder = try finderIfRunning()
        tracker.record(PreviousAppTracker.Identity(
            processIdentifier: finder.processIdentifier,
            bundleIdentifier: nil
        ))

        XCTAssertEqual(
            tracker.target?.processIdentifier,
            finder.processIdentifier,
            "a nil recorded bundle means resolve by PID alone"
        )
    }

    func testTargetIsNilWhenTheRecordedBundleIdentifierDoesNotMatch() throws {
        let finder = try finderIfRunning()
        tracker.record(PreviousAppTracker.Identity(
            processIdentifier: finder.processIdentifier,
            bundleIdentifier: "com.example.recycled"
        ))

        XCTAssertNil(
            tracker.target,
            "a recycled PID must not resolve to an unrelated app"
        )
    }

    // MARK: - Frontmost provider

    func testStartRecordsTheProvidedFrontmostApp() throws {
        let finder = try finderIfRunning()
        let tracker = makeTracker(frontmost: { finder })
        defer { tracker.stop() }

        tracker.start()

        XCTAssertEqual(
            tracker.lastIdentity,
            PreviousAppTracker.Identity(
                processIdentifier: finder.processIdentifier,
                bundleIdentifier: finder.bundleIdentifier
            )
        )
    }

    func testStartIgnoresAProvidedSelfAppAndKeepsThePreviousTarget() {
        let previous = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "com.apple.finder")
        let tracker = makeTracker(frontmost: { NSRunningApplication.current })
        defer { tracker.stop() }
        tracker.record(previous)

        tracker.start()

        XCTAssertEqual(tracker.lastIdentity, previous)
    }

    func testRecordFrontmostAppWithNoFrontmostAppChangesNothing() {
        let previous = PreviousAppTracker.Identity(processIdentifier: 7, bundleIdentifier: "com.apple.finder")
        let tracker = makeTracker(frontmost: { nil })
        tracker.record(previous)

        tracker.recordFrontmostApp()

        XCTAssertEqual(tracker.lastIdentity, previous)
    }

    // MARK: - Notifications

    func testPostingOurOwnActivationDoesNotChangeTheRecordedIdentity() {
        tracker.start()
        let before = tracker.lastIdentity

        postActivation(of: NSRunningApplication.current)
        drainMainRunLoop()

        XCTAssertEqual(tracker.lastIdentity, before)
    }

    func testPostingAnotherAppRecordsItFromTheWorkspaceUserInfo() throws {
        let finder = try finderIfRunning()
        tracker.start()

        postActivation(of: finder)
        drainMainRunLoop()

        XCTAssertEqual(
            tracker.lastIdentity,
            PreviousAppTracker.Identity(
                processIdentifier: finder.processIdentifier,
                bundleIdentifier: finder.bundleIdentifier
            )
        )
    }

    // MARK: - Helpers

    private func makeTracker(
        frontmost: @escaping () -> NSRunningApplication?
    ) -> PreviousAppTracker {
        PreviousAppTracker(
            ownProcessIdentifier: ProcessInfo.processInfo.processIdentifier,
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            center: center,
            frontmost: frontmost
        )
    }

    private func finderIfRunning() throws -> NSRunningApplication {
        guard let finder = NSWorkspace.shared.runningApplications.first(
            where: { $0.bundleIdentifier == "com.apple.finder" }
        ) else {
            throw XCTSkip("Finder is not running")
        }
        try XCTSkipIf(finder.isTerminated, "Finder is terminated")
        return finder
    }

    private func postActivation(of app: NSRunningApplication) {
        center.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
    }

    /// The observer is queued on the main operation queue, so give the run loop
    /// a turn to deliver a notification posted from the test.
    private func drainMainRunLoop() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}
