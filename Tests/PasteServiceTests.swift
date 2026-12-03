import AppKit
import CoreGraphics
import XCTest

@testable import Screenshots

@MainActor
final class PasteServiceTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.paste-service.\(UUID().uuidString)")
        )
    }

    override func tearDown() {
        pasteboard?.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    func testPasteDelayIsTheSpecifiedInterval() {
        XCTAssertEqual(PasteService.pasteDelay, 0.2)
    }

    func testNoTargetCopiesWithoutHidingActivatingOrPosting() throws {
        var order: [String] = []
        let service = PasteService(dependencies: makeDependencies(
            record: { order.append($0) },
            trusted: { _ in true }
        ))

        let outcome = service.deliver(image: try makeImage(), to: nil, pasteboard: pasteboard)

        XCTAssertEqual(outcome, .copied)
        let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertTrue(item.types.contains(.png))
        XCTAssertTrue(item.types.contains(.tiff))
        XCTAssertEqual(order, [], "copy alone must not hide, activate or post")
    }

    func testUntrustedAccessibilityStillCopiesAndAsksForThePrompt() throws {
        var order: [String] = []
        var prompts: [Bool] = []
        let service = PasteService(dependencies: makeDependencies(
            record: { order.append($0) },
            trusted: { prompt in
                prompts.append(prompt)
                return false
            }
        ))

        let outcome = service.deliver(
            image: try makeImage(),
            to: PasteService.Target {
                order.append("activate")
                return true
            },
            pasteboard: pasteboard
        )

        XCTAssertEqual(outcome, .accessibilityRequired)
        let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertTrue(item.types.contains(.png))
        XCTAssertTrue(item.types.contains(.tiff))
        XCTAssertEqual(prompts, [false, true], "check silently first, then prompt once")
        XCTAssertEqual(order, [], "no hide, activate or post without Accessibility")
    }

    func testTrustedAccessibilityActivatesThenHidesThenPostsAfterTheDelay() throws {
        var order: [String] = []
        var prompts: [Bool] = []
        var scheduledDelays: [TimeInterval] = []
        var scheduledAction: (@MainActor () -> Void)?
        let dependencies = PasteService.Dependencies(
            isAccessibilityTrusted: { prompt in
                prompts.append(prompt)
                return true
            },
            hide: { order.append("hide") },
            postCommandV: { order.append("post") },
            schedule: { delay, action in
                scheduledDelays.append(delay)
                scheduledAction = action
            }
        )
        let service = PasteService(dependencies: dependencies)

        let outcome = service.deliver(
            image: try makeImage(),
            to: PasteService.Target {
                order.append("activate")
                return true
            },
            pasteboard: pasteboard
        )

        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(prompts, [false], "a trusted check never asks for the prompt")
        XCTAssertEqual(
            order,
            ["activate", "hide"],
            "a successful activation comes first, then the window hides"
        )
        XCTAssertEqual(scheduledDelays, [0.2])
        let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertTrue(item.types.contains(.png))
        XCTAssertTrue(item.types.contains(.tiff))

        let action = try XCTUnwrap(scheduledAction)
        XCTAssertEqual(order, ["activate", "hide"], "post still waits for the captured action")
        action()
        XCTAssertEqual(order, ["activate", "hide", "post"])
    }

    func testFailedActivationDegradesToCopiedWithoutHidingSchedulingOrPosting() throws {
        var order: [String] = []
        var schedules = 0
        let dependencies = PasteService.Dependencies(
            isAccessibilityTrusted: { _ in true },
            hide: { order.append("hide") },
            postCommandV: { order.append("post") },
            schedule: { _, _ in schedules += 1 }
        )
        let service = PasteService(dependencies: dependencies)

        let outcome = service.deliver(
            image: try makeImage(),
            to: PasteService.Target {
                order.append("activate")
                return false
            },
            pasteboard: pasteboard
        )

        XCTAssertEqual(outcome, .copied)
        let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertTrue(item.types.contains(.png))
        XCTAssertTrue(item.types.contains(.tiff))
        XCTAssertEqual(order, ["activate"], "a failed activation must not hide or post")
        XCTAssertEqual(schedules, 0, "a failed activation must not schedule")
    }

    func testScheduledPasteSurvivesTheServiceBeingReleased() throws {
        var order: [String] = []
        var scheduledAction: (@MainActor () -> Void)?
        let dependencies = PasteService.Dependencies(
            isAccessibilityTrusted: { _ in true },
            hide: { order.append("hide") },
            postCommandV: { order.append("post") },
            schedule: { _, action in scheduledAction = action }
        )
        var service: PasteService? = PasteService(dependencies: dependencies)

        let outcome = service?.deliver(
            image: try makeImage(),
            to: PasteService.Target {
                order.append("activate")
                return true
            },
            pasteboard: pasteboard
        )

        XCTAssertEqual(outcome, .pasted)
        service = nil

        let action = try XCTUnwrap(scheduledAction)
        action()
        XCTAssertEqual(
            order,
            ["activate", "hide", "post"],
            "the scheduled ⌘V must not depend on the service still being alive"
        )
    }

    // MARK: - Helpers

    private func makeDependencies(
        record: @escaping (String) -> Void,
        trusted: @escaping (Bool) -> Bool
    ) -> PasteService.Dependencies {
        PasteService.Dependencies(
            isAccessibilityTrusted: trusted,
            hide: { record("hide") },
            postCommandV: { record("post") },
            schedule: { _, action in action() }
        )
    }

    private func makeImage(width: Int = 2, height: Int = 2) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.systemRed.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
