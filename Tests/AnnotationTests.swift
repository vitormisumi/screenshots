import AppKit
import XCTest

@testable import Screenshots

@MainActor
final class AnnotationTests: XCTestCase {
    // MARK: - Geometry

    func testLineBoundsAndHitTesting() {
        let line = Annotation(
            kind: .line,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 10)],
            color: .red,
            lineWidth: 4
        )

        XCTAssertEqual(line.bounds, CGRect(x: 10, y: 10, width: 100, height: 0))
        XCTAssertTrue(line.hitTest(CGPoint(x: 60, y: 12), tolerance: 2))
        XCTAssertFalse(line.hitTest(CGPoint(x: 60, y: 20), tolerance: 2))
    }

    func testRectangleBoundsHitTestingAndHandles() {
        let rectangle = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 20, y: 30), CGPoint(x: 120, y: 130)],
            color: .red,
            lineWidth: 4
        )

        XCTAssertEqual(rectangle.bounds, CGRect(x: 20, y: 30, width: 100, height: 100))
        XCTAssertTrue(rectangle.hitTest(CGPoint(x: 70, y: 80), tolerance: 2))
        XCTAssertFalse(rectangle.hitTest(CGPoint(x: 210, y: 80), tolerance: 2))

        let handles = rectangle.handlePoints
        XCTAssertEqual(handles.count, 8)
        XCTAssertEqual(handles.first, CGPoint(x: 20, y: 30))
        XCTAssertTrue(handles.contains(CGPoint(x: 70, y: 30)))
    }

    func testHighlighterHitTestAndBounds() {
        let highlighter = Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 10), CGPoint(x: 50, y: 50)],
            color: .yellow,
            lineWidth: 8,
            opacity: 0.35
        )

        XCTAssertTrue(highlighter.hitTest(CGPoint(x: 30, y: 13), tolerance: 1))
        XCTAssertTrue(highlighter.hitTest(CGPoint(x: 52, y: 30), tolerance: 1))
        XCTAssertFalse(highlighter.hitTest(CGPoint(x: 80, y: 80), tolerance: 1))
        XCTAssertEqual(highlighter.handlePoints, [])
    }

    func testFifteenDegreeSnapping() {
        let origin = CGPoint.zero
        let angle = 10 * Double.pi / 180
        let point = CGPoint(x: cos(angle) * 100, y: sin(angle) * 100)

        let snapped = Annotation.snapped(point, from: origin)

        XCTAssertEqual(snapped.x, cos(15 * Double.pi / 180) * 100, accuracy: 0.001)
        XCTAssertEqual(snapped.y, sin(15 * Double.pi / 180) * 100, accuracy: 0.001)

        let cardinal = Annotation.snapped(CGPoint(x: 4, y: -100), from: origin)
        XCTAssertEqual(cardinal.x, 0, accuracy: 0.001)
        XCTAssertEqual(cardinal.y, -hypot(4, 100), accuracy: 0.001)
    }

    func testSquareConstraintPreservesDirection() {
        XCTAssertEqual(
            Annotation.squared(CGPoint(x: 100, y: 40), from: .zero),
            CGPoint(x: 100, y: 100)
        )
        XCTAssertEqual(
            Annotation.squared(CGPoint(x: -30, y: 80), from: CGPoint(x: 10, y: 10)),
            CGPoint(x: -60, y: 80)
        )
    }

    func testCenteredPointMirrorsAroundTheOrigin() {
        XCTAssertEqual(
            Annotation.centeredPoint(for: CGPoint(x: 140, y: 120), around: CGPoint(x: 100, y: 100)),
            CGPoint(x: 60, y: 80)
        )
    }

    func testMoveAndResize() {
        var rectangle = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 30)],
            color: .red,
            lineWidth: 4
        )

        let moved = rectangle.moved(by: CGSize(width: 5, height: -5))
        XCTAssertEqual(moved.bounds, CGRect(x: 15, y: 5, width: 40, height: 20))

        // Bottom-right handle is index 4.
        rectangle = rectangle.resized(handleIndex: 4, to: CGPoint(x: 60, y: 40))
        XCTAssertEqual(rectangle.bounds, CGRect(x: 10, y: 10, width: 50, height: 30))

        var line = Annotation(
            kind: .line,
            points: [.zero, CGPoint(x: 10, y: 10)],
            color: .red,
            lineWidth: 4
        )
        line = line.resized(handleIndex: 1, to: CGPoint(x: 20, y: 0))
        XCTAssertEqual(line.points[1], CGPoint(x: 20, y: 0))
    }

    // MARK: - Editor state and undo

    func testUndoRedoOrdering() throws {
        let state = try makeState()
        let first = makeRectangle(x: 10)
        let second = makeRectangle(x: 40)

        state.beginGesture()
        state.add(first)
        state.endGesture()

        state.beginGesture()
        state.add(second)
        state.endGesture()

        XCTAssertEqual(state.annotations.map(\.id), [first.id, second.id])

        state.undo()
        XCTAssertEqual(state.annotations.map(\.id), [first.id])
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertFalse(state.canUndo)

        state.redo()
        XCTAssertEqual(state.annotations.map(\.id), [first.id])
        state.redo()
        XCTAssertEqual(state.annotations.map(\.id), [first.id, second.id])
        XCTAssertFalse(state.canRedo)
    }

    func testNewGestureClearsRedo() throws {
        let state = try makeState()
        let first = makeRectangle(x: 10)
        state.beginGesture()
        state.add(first)
        state.endGesture()

        state.undo()
        XCTAssertTrue(state.canRedo)

        state.beginGesture()
        state.add(makeRectangle(x: 60))
        state.endGesture()

        XCTAssertFalse(state.canRedo)
    }

    func testUndoStackIsCappedAtOneHundred() throws {
        let state = try makeState()
        for index in 0..<105 {
            state.beginGesture()
            state.add(makeRectangle(x: CGFloat(index)))
            state.endGesture()
        }

        var undoCount = 0
        while state.canUndo {
            state.undo()
            undoCount += 1
        }

        XCTAssertEqual(undoCount, 100)
        XCTAssertEqual(state.annotations.count, 5)
    }

    func testDeleteClearsSelectionAndIsUndoable() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        state.deleteSelected()

        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertNil(state.selectedAnnotationID)
        XCTAssertTrue(state.canUndo)

        state.undo()
        XCTAssertEqual(state.annotations.map(\.id), [rectangle.id])
        XCTAssertNil(state.selectedAnnotationID)
    }

    func testNudgeBurstIsOneUndoStep() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id
        let originalPoints = state.annotations[0].points

        state.beginGesture()
        state.nudgeSelected(by: CGSize(width: 1, height: 0))
        state.nudgeSelected(by: CGSize(width: 1, height: 0))
        state.nudgeSelected(by: CGSize(width: 1, height: 0))
        state.endGesture()

        XCTAssertEqual(state.annotations[0].points[0].x, originalPoints[0].x + 3)

        state.undo()
        XCTAssertEqual(state.annotations[0].points, originalPoints)
    }

    func testFitScaleFitsInsideTheViewAndRespectsBacking() throws {
        let state = try makeState(width: 400, height: 200)

        XCTAssertEqual(
            state.fitScale(for: CGSize(width: 100, height: 100), backingScale: 1),
            0.25,
            accuracy: 0.001
        )
        XCTAssertEqual(
            state.fitScale(for: CGSize(width: 1000, height: 1000), backingScale: 1),
            1,
            accuracy: 0.001
        )
        XCTAssertEqual(
            state.fitScale(for: CGSize(width: 1000, height: 1000), backingScale: 2),
            0.5,
            accuracy: 0.001
        )
    }

    func testToolDefaults() throws {
        let state = try makeState()

        state.tool = .arrow
        XCTAssertEqual(state.width, 4)
        XCTAssertEqual(Double(state.color.usingColorSpace(.sRGB)!.redComponent), 1, accuracy: 0.01)
        XCTAssertEqual(Double(state.color.usingColorSpace(.sRGB)!.greenComponent), 0.231, accuracy: 0.01)

        state.tool = .highlighter
        XCTAssertEqual(state.width, 18)
        XCTAssertEqual(Double(state.color.usingColorSpace(.sRGB)!.greenComponent), 0.839, accuracy: 0.01)
        XCTAssertEqual(Double(state.color.usingColorSpace(.sRGB)!.blueComponent), 0.039, accuracy: 0.01)
    }

    func testNoOpGestureDoesNotRecordUndo() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        // Move and put it back, all inside one gesture.
        state.beginGesture()
        state.update(rectangle.moved(by: CGSize(width: 20, height: 10)))
        state.update(rectangle)
        state.endGesture()

        // The only undo step is the add gesture, not the no-op move.
        XCTAssertTrue(state.canUndo)
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertFalse(state.canUndo)
    }

    func testDeleteClearsRedo() throws {
        let state = try makeState()
        let first = makeRectangle(x: 10)
        let second = makeRectangle(x: 40)

        state.beginGesture()
        state.add(first)
        state.endGesture()
        state.beginGesture()
        state.add(second)
        state.endGesture()

        state.undo()
        XCTAssertTrue(state.canRedo)

        state.selectedAnnotationID = first.id
        state.deleteSelected()

        XCTAssertFalse(state.canRedo)
        XCTAssertTrue(state.annotations.isEmpty)
    }

    func testResizeAcrossTheOppositeEdgeKeepsANormalisedRect() {
        var rectangle = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)],
            color: .red,
            lineWidth: 4
        )

        // Drag the top-left handle past the bottom-right corner.
        rectangle = rectangle.resized(handleIndex: 0, to: CGPoint(x: 120, y: 120))

        XCTAssertEqual(rectangle.bounds, CGRect(x: 80, y: 80, width: 40, height: 40))
        XCTAssertEqual(rectangle.points[0], CGPoint(x: 80, y: 80))
        XCTAssertEqual(rectangle.points[1], CGPoint(x: 120, y: 120))
    }

    func testReassigningTheSameToolKeepsCustomOptions() throws {
        let state = try makeState()
        state.tool = .arrow
        let custom = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        state.color = custom
        state.width = 12

        state.tool = .arrow

        XCTAssertEqual(state.width, 12)
        XCTAssertEqual(state.color, custom)
    }

    func testNudgeAccelerationSteps() {
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 0, shift: false), 1)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 1, shift: false), 2)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 2, shift: false), 3)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 3, shift: false), 5)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 4, shift: false), 8)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 5, shift: false), 12)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 6, shift: false), 18)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 7, shift: false), 26)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 8, shift: false), 36)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 9, shift: false), 48)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 10, shift: false), 64)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 99, shift: false), 64)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: -3, shift: false), 1)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 3, shift: true), 50)
        XCTAssertEqual(NudgeAcceleration.step(repeatCount: 10, shift: true), 640)
    }

    func testStyleChangesApplyToTheSelectionAndStayOutOfUndo() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        let newColor = NSColor(srgbRed: 0.2, green: 0.7, blue: 0.4, alpha: 1)
        state.color = newColor
        state.width = 9

        XCTAssertEqual(state.annotations.count, 1)
        XCTAssertEqual(state.annotations[0].color, newColor)
        XCTAssertEqual(state.annotations[0].lineWidth, 9)

        // Style edits are not undo steps: one undo removes the annotation.
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty)
    }

    func testStyleChangesWithoutSelectionOnlyUpdateOptions() throws {
        let state = try makeState()
        let annotation = makeRectangle(x: 10)
        state.annotations = [annotation]
        state.selectedAnnotationID = nil

        let newColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        state.color = newColor
        state.width = 7

        XCTAssertEqual(state.annotations[0].color, annotation.color)
        XCTAssertEqual(state.annotations[0].lineWidth, annotation.lineWidth)
        XCTAssertEqual(state.color, newColor)
        XCTAssertEqual(state.width, 7)
    }

    func testSelectingAnAnnotationKeepsTheChosenStyleOptions() throws {
        let state = try makeState()
        let highlighter = Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )
        state.annotations = [highlighter]

        let chosen = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.8, alpha: 1)
        state.color = chosen
        state.width = 7

        state.selectedAnnotationID = highlighter.id

        XCTAssertEqual(state.color, chosen, "selection leaves the colour well alone")
        XCTAssertEqual(state.width, 7, "selection leaves the width slider alone")
    }

    func testSelectingAnAnnotationDoesNotRestyleIt() throws {
        let state = try makeState()
        let highlighter = Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )
        state.annotations = [highlighter]
        state.color = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.8, alpha: 1)
        state.width = 7

        state.selectedAnnotationID = highlighter.id

        XCTAssertEqual(state.annotations[0].color, highlighter.color)
        XCTAssertEqual(state.annotations[0].lineWidth, 18)
    }

    func testChangingColourLeavesTheSelectedWidthIntact() throws {
        let state = try makeState()
        let highlighter = Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )
        state.annotations = [highlighter]
        state.selectedAnnotationID = highlighter.id
        // Simulate the toolbar drifting from the selection.
        state.annotations[0].lineWidth = 24

        let newColor = NSColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        state.color = newColor

        XCTAssertEqual(state.annotations[0].color, newColor)
        XCTAssertEqual(state.annotations[0].lineWidth, 24)
    }

    func testChangingWidthLeavesTheSelectedColourIntact() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.annotations = [rectangle]
        state.selectedAnnotationID = rectangle.id
        // Simulate the toolbar drifting from the selection.
        let customColor = NSColor(srgbRed: 0.4, green: 0.1, blue: 0.8, alpha: 1)
        state.annotations[0].color = customColor

        state.width = 12

        XCTAssertEqual(state.annotations[0].lineWidth, 12)
        XCTAssertEqual(state.annotations[0].color, customColor)
    }

    func testSwitchingToolsDoesNotRestyleTheSelection() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        let custom = NSColor(srgbRed: 0.3, green: 0.4, blue: 0.5, alpha: 1)
        state.color = custom
        state.width = 6

        state.tool = .highlighter

        XCTAssertEqual(state.annotations[0].color, custom)
        XCTAssertEqual(state.annotations[0].lineWidth, 6)
        XCTAssertEqual(state.width, 6, "a custom width survives the tool switch")
    }

    func testNudgeBurstTracksDirectionAndRepeats() {
        var burst = NudgeBurst()

        XCTAssertEqual(burst.advance(dx: 1, dy: 0, isRepeat: false), 0, "initial press")
        XCTAssertEqual(burst.advance(dx: 1, dy: 0, isRepeat: true), 1)
        XCTAssertEqual(burst.advance(dx: 1, dy: 0, isRepeat: true), 2)
        XCTAssertEqual(burst.advance(dx: 0, dy: 1, isRepeat: true), 0, "direction change")
        XCTAssertEqual(burst.advance(dx: 0, dy: 1, isRepeat: true), 1)
        XCTAssertEqual(burst.advance(dx: 0, dy: 1, isRepeat: false), 0, "non-repeat press")
        burst.reset()
        XCTAssertEqual(burst.advance(dx: -1, dy: 0, isRepeat: true), 0, "after the burst pause")
    }

    func testStyleChangesNotifyTheCanvas() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.annotations = [rectangle]
        state.selectedAnnotationID = rectangle.id

        var notifications = 0
        state.onAnnotationsChanged = { notifications += 1 }

        state.color = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        XCTAssertEqual(notifications, 1)
        state.width = 11
        XCTAssertEqual(notifications, 2)
    }

    func testStyleEditDuringANudgeBurstSurvivesUndo() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        state.beginGesture()
        state.nudgeSelected(by: CGSize(width: 1, height: 0))
        let nudgedPoints = state.annotations[0].points
        let newColor = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1)

        state.color = newColor

        XCTAssertEqual(state.annotations[0].color, newColor)
        XCTAssertEqual(state.annotations[0].points, nudgedPoints)

        // Undo reverts the nudge geometry but keeps the style edit.
        state.undo()
        XCTAssertEqual(state.annotations[0].points, rectangle.points)
        XCTAssertEqual(state.annotations[0].color, newColor)
    }

    func testStyleEditDuringNudgeKeepsStyleThroughUndoAtTheHistoryCap() throws {
        let state = try makeState()
        for index in 0..<100 {
            state.beginGesture()
            state.add(makeRectangle(x: CGFloat(index)))
            state.endGesture()
        }
        XCTAssertEqual(state.annotations.count, 100)

        let target = state.annotations[0]
        state.selectedAnnotationID = target.id
        state.beginGesture()
        state.nudgeSelected(by: CGSize(width: 2, height: 0))
        let newColor = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1)

        state.color = newColor

        XCTAssertNotEqual(state.annotations[0].points, target.points)

        state.undo()
        XCTAssertEqual(state.annotations[0].points, target.points)
        XCTAssertEqual(state.annotations[0].color, newColor)
    }

    func testColourAndWidthAfterANudgeBothSurviveUndo() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.beginGesture()
        state.add(rectangle)
        state.endGesture()
        state.selectedAnnotationID = rectangle.id

        state.beginGesture()
        state.nudgeSelected(by: CGSize(width: 1, height: 1))
        XCTAssertNotEqual(state.annotations[0].points, rectangle.points)

        let newColor = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        state.color = newColor
        state.width = 13

        state.undo()

        XCTAssertEqual(state.annotations[0].points, rectangle.points)
        XCTAssertEqual(state.annotations[0].color, newColor)
        XCTAssertEqual(state.annotations[0].lineWidth, 13)
    }

    func testChosenColourSurvivesToolSwitches() throws {
        let state = try makeState()
        let blue = NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        state.color = blue

        state.tool = .arrow
        XCTAssertEqual(state.color, blue)
        state.tool = .rectangle
        XCTAssertEqual(state.color, blue)
        state.tool = .highlighter
        XCTAssertEqual(state.color, blue)
        XCTAssertEqual(state.width, 18, "width still follows the tool")
    }

    func testFreshEditorUsesToolColourDefaults() throws {
        let state = try makeState()

        state.tool = .highlighter
        XCTAssertEqual(state.color, EditorState.highlighterColor)
        XCTAssertEqual(state.width, 18)

        state.tool = .arrow
        XCTAssertEqual(state.color, EditorState.defaultStrokeColor)
        XCTAssertEqual(state.width, 4)
    }

    func testChosenWidthSurvivesToolSwitches() throws {
        let state = try makeState()
        state.width = 12

        state.tool = .arrow
        XCTAssertEqual(state.width, 12)
        state.tool = .rectangle
        XCTAssertEqual(state.width, 12)
        state.tool = .highlighter
        XCTAssertEqual(state.width, 12)
        XCTAssertEqual(state.color, EditorState.highlighterColor, "colour still follows its own defaults")
    }

    func testCustomColourAndWidthPersistIndependently() throws {
        let state = try makeState()
        let blue = NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        state.color = blue
        state.width = 9

        state.tool = .highlighter
        XCTAssertEqual(state.color, blue)
        XCTAssertEqual(state.width, 9)

        state.tool = .rectangle
        XCTAssertEqual(state.color, blue)
        XCTAssertEqual(state.width, 9)
    }

    func testWidthChoiceDoesNotLockColour() throws {
        let state = try makeState()
        state.width = 9

        state.tool = .highlighter

        XCTAssertEqual(state.color, EditorState.highlighterColor)
        XCTAssertEqual(state.width, 9)
    }

    func testColourChoiceDoesNotLockWidth() throws {
        let state = try makeState()
        state.color = NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1)

        state.tool = .highlighter

        XCTAssertEqual(state.width, 18)
    }

    // MARK: - Renderer

    func testRenderPreservesImageSize() throws {
        let state = try makeState(width: 200, height: 150)

        let rendered = state.render()

        XCTAssertEqual(rendered.width, 200)
        XCTAssertEqual(rendered.height, 150)
    }

    func testRectangleRendersAsAStroke() throws {
        let state = try makeState(width: 200, height: 150)
        state.annotations = [Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 80)],
            color: annotationRed,
            lineWidth: 4
        )]

        let image = state.render()

        XCTAssertTrue(isRed(pixel(image, x: 70, y: 20)), "top edge")
        XCTAssertFalse(isRed(pixel(image, x: 70, y: 50)), "interior stays clear")
        XCTAssertFalse(isRed(pixel(image, x: 5, y: 5)), "outside stays clear")
    }

    func testLineRendersWithStrokeWidth() throws {
        let state = try makeState(width: 200, height: 150)
        state.annotations = [Annotation(
            kind: .line,
            points: [CGPoint(x: 20, y: 90), CGPoint(x: 180, y: 90)],
            color: annotationRed,
            lineWidth: 4
        )]

        let image = state.render()

        XCTAssertTrue(isRed(pixel(image, x: 100, y: 90)))
        XCTAssertTrue(isRed(pixel(image, x: 100, y: 91)))
        XCTAssertFalse(isRed(pixel(image, x: 100, y: 110)))
    }

    func testArrowRendersAShaftAndFilledHead() throws {
        let state = try makeState(width: 200, height: 150)
        state.annotations = [Annotation(
            kind: .arrow,
            points: [CGPoint(x: 20, y: 40), CGPoint(x: 180, y: 40)],
            color: annotationRed,
            lineWidth: 4
        )]

        let image = state.render()

        XCTAssertTrue(isRed(pixel(image, x: 100, y: 40)), "shaft")
        // Beyond the shaft's base (x = 164) and 3 px off its axis: only the
        // filled arrow head reaches here.
        XCTAssertTrue(isRed(pixel(image, x: 166, y: 43)), "arrow head is wider than the shaft")
    }

    func testHighlighterIsTranslucentAndRoundCapped() throws {
        let state = try makeState(width: 200, height: 150)
        state.annotations = [Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 20, y: 120), CGPoint(x: 180, y: 120)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )]

        let image = state.render()

        let centre = pixel(image, x: 100, y: 120)
        XCTAssertLessThan(centre.b, 220, "yellow highlighter tints the white base")
        XCTAssertGreaterThan(centre.g, 220)
        XCTAssertLessThan(centre.b, 200)

        // Round cap extends past the first point along the line.
        let cap = pixel(image, x: 14, y: 120)
        XCTAssertLessThan(cap.b, 220)

        let outside = pixel(image, x: 100, y: 140)
        XCTAssertGreaterThan(outside.b, 245)
    }

    // MARK: - Helpers

    private let annotationRed = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let annotationYellow = NSColor(srgbRed: 1, green: 0.839, blue: 0.039, alpha: 1)

    private func makeState(width: Int = 200, height: Int = 150) throws -> EditorState {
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
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        return EditorState(image: image)
    }

    private func makeRectangle(x: CGFloat) -> Annotation {
        Annotation(
            kind: .rectangle,
            points: [CGPoint(x: x, y: 10), CGPoint(x: x + 20, y: 30)],
            color: annotationRed,
            lineWidth: 4
        )
    }

    private struct Pixel {
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let index = (y * image.width + x) * 4
        return Pixel(
            r: Int(bytes[index]),
            g: Int(bytes[index + 1]),
            b: Int(bytes[index + 2]),
            a: Int(bytes[index + 3])
        )
    }

    private func isRed(_ pixel: Pixel) -> Bool {
        pixel.r > 200 && pixel.g < 80 && pixel.b < 80
    }
}
