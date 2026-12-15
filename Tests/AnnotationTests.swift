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
        XCTAssertEqual(state.width, 8, "a custom width below the highlighter range clamps up")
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

    // MARK: - Highlighter width range

    func testWidthRangeIsStandardForOtherToolsAndWidensForTheHighlighter() throws {
        let state = try makeState()
        XCTAssertEqual(EditorState.standardStrokeWidthRange, 1...40)
        XCTAssertEqual(EditorState.highlighterWidthRange, 8...192)

        state.tool = .arrow
        XCTAssertEqual(state.widthRange, 1...40)
        state.tool = .highlighter
        XCTAssertEqual(state.widthRange, 8...192)
        state.tool = .text
        XCTAssertEqual(state.widthRange, 1...40)
        state.tool = .pointer
        XCTAssertEqual(state.widthRange, 1...40)
    }

    func testSelectingAHighlighterWinsOverTheActiveToolRange() throws {
        let state = try makeState()
        let highlighter = Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )
        let rectangle = makeRectangle(x: 10)
        state.annotations = [highlighter, rectangle]
        state.tool = .arrow

        state.selectedAnnotationID = highlighter.id
        XCTAssertEqual(state.widthRange, 8...192, "a selected highlighter widens the slider")

        state.selectedAnnotationID = rectangle.id
        XCTAssertEqual(state.widthRange, 1...40, "other selections fall back to the tool's range")
        state.selectedAnnotationID = nil
        XCTAssertEqual(state.widthRange, 1...40)
    }

    func testSwitchingIntoTheHighlighterClampsACustomWidthUp() throws {
        let state = try makeState()
        state.tool = .arrow
        state.width = 4

        state.tool = .highlighter

        XCTAssertEqual(state.width, 8, "a 4 px stroke grows to the highlighter minimum")
    }

    func testSwitchingOutOfTheHighlighterClampsACustomWidthDown() throws {
        let state = try makeState()
        state.tool = .highlighter
        state.width = 192

        state.tool = .arrow

        XCTAssertEqual(state.width, 40, "a 192 px stroke shrinks to the arrow maximum")
    }

    func testToolSwitchClampingDoesNotRestyleTheSelection() throws {
        let state = try makeState()
        let rectangle = makeRectangle(x: 10)
        state.annotations = [rectangle]
        state.selectedAnnotationID = rectangle.id
        state.tool = .arrow
        state.width = 4

        state.tool = .highlighter

        XCTAssertEqual(state.width, 8)
        XCTAssertEqual(state.annotations[0].lineWidth, 4, "the selection keeps its own width")
    }

    func testHighlighterCreationClampsTheWidthIntoRange() throws {
        let state = try makeState()

        state.width = 4
        XCTAssertEqual(state.makeAnnotation(kind: .highlighter, at: .zero).lineWidth, 8)
        state.width = 96
        XCTAssertEqual(state.makeAnnotation(kind: .highlighter, at: .zero).lineWidth, 96)
        state.width = 200
        XCTAssertEqual(state.makeAnnotation(kind: .highlighter, at: .zero).lineWidth, 192)
    }

    func testRestylingASelectedHighlighterClampsTheWidthIntoRange() throws {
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

        state.width = 2
        XCTAssertEqual(state.annotations[0].lineWidth, 8, "2 px is below the highlighter minimum")

        state.width = 200
        XCTAssertEqual(state.annotations[0].lineWidth, 192, "200 px is above the highlighter maximum")

        XCTAssertFalse(state.canUndo, "restyling stays undo-neutral")
    }

    func testSelectingANonHighlighterCannotBeRestyledPastTheStandardMaximum() throws {
        let state = try makeState()
        let arrow = Annotation(
            kind: .arrow,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)],
            color: annotationRed,
            lineWidth: 4
        )
        state.annotations = [arrow]
        state.selectedAnnotationID = arrow.id
        state.tool = .highlighter

        XCTAssertEqual(
            state.widthRange,
            1...40,
            "a non-highlighter selection keeps the standard range even with the highlighter tool active"
        )

        state.width = 96

        XCTAssertEqual(
            state.annotations[0].lineWidth,
            40,
            "the selected arrow cannot exceed the standard 40 px cap"
        )
    }

    // MARK: - Highlighter smoothing

    func testSmoothedHighlighterPointsPreserveTheEndpoints() {
        let points = [
            CGPoint(x: 10, y: 10),
            CGPoint(x: 60, y: 10),
            CGPoint(x: 60, y: 60),
            CGPoint(x: 120, y: 60),
        ]

        let smoothed = Annotation.smoothedHighlighterPoints(points)

        XCTAssertFalse(smoothed.isEmpty)
        XCTAssertEqual(smoothed.first, points.first, "the stroke still starts on the first point")
        XCTAssertEqual(smoothed.last, points.last, "the stroke still ends on the last point")
    }

    func testSmoothedHighlighterPointsLeaveShortPathsUnchanged() {
        let a = CGPoint(x: 10, y: 10)
        let b = CGPoint(x: 60, y: 40)

        XCTAssertEqual(Annotation.smoothedHighlighterPoints([]), [])
        XCTAssertEqual(Annotation.smoothedHighlighterPoints([a]), [a], "a single point stays a dot")
        XCTAssertEqual(
            Annotation.smoothedHighlighterPoints([a, b]),
            [a, b],
            "a straight two-point stroke has no corner to round"
        )
        XCTAssertEqual(
            Annotation.smoothedHighlighterPoints([a, b, CGPoint(x: 80, y: 10)], iterations: 0),
            [a, b, CGPoint(x: 80, y: 10)],
            "no iterations leaves the path alone"
        )
    }

    func testSmoothedHighlighterPointsRoundTheCornerInward() {
        let corner = CGPoint(x: 100, y: 0)
        let points = [CGPoint(x: 0, y: 0), corner, CGPoint(x: 100, y: 100)]

        let onePass = Annotation.smoothedHighlighterPoints(points, iterations: 1)
        XCTAssertEqual(onePass, [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 25, y: 0),
            CGPoint(x: 75, y: 0),
            CGPoint(x: 100, y: 25),
            CGPoint(x: 100, y: 75),
            CGPoint(x: 100, y: 100),
        ], "each pair contributes a quarter and a three-quarter point")

        let smoothed = Annotation.smoothedHighlighterPoints(points)
        XCTAssertFalse(smoothed.contains(corner), "the sharp corner is rounded off")
        let nearest = smoothed
            .map { hypot($0.x - corner.x, $0.y - corner.y) }
            .min() ?? 0
        XCTAssertGreaterThan(nearest, 6, "the path cuts the corner instead of touching it")
        for point in smoothed {
            XCTAssertLessThanOrEqual(point.x, corner.x + 0.0001, "the stroke does not bulge right")
            XCTAssertGreaterThanOrEqual(point.y, corner.y - 0.0001, "the stroke does not bulge up")
        }
    }

    func testSmoothedHighlighterPointsDoubleTheCountPerPass() {
        let three = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)]
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(three, iterations: 1).count, 6)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(three, iterations: 2).count, 12)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(three, iterations: 3).count, 24)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(three, iterations: 4).count, 48)
        XCTAssertEqual(
            Annotation.smoothedHighlighterPoints(three).count,
            48,
            "four passes are the default"
        )

        let four = three + [CGPoint(x: 20, y: 20)]
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(four, iterations: 1).count, 8)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(four, iterations: 2).count, 16)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(four, iterations: 3).count, 32)
        XCTAssertEqual(Annotation.smoothedHighlighterPoints(four, iterations: 4).count, 64)
        XCTAssertEqual(
            Annotation.smoothedHighlighterPoints(four).count,
            64,
            "four passes are the default"
        )
    }

    func testSmoothedHighlighterPointsKeepAStraightPathStraightAndOrdered() {
        let points = [
            CGPoint(x: 0, y: 20),
            CGPoint(x: 50, y: 20),
            CGPoint(x: 100, y: 20),
        ]

        let smoothed = Annotation.smoothedHighlighterPoints(points)

        XCTAssertEqual(smoothed.first, points.first)
        XCTAssertEqual(smoothed.last, points.last)
        for point in smoothed {
            XCTAssertEqual(point.y, 20, accuracy: 0.0001, "smoothing does not bend a straight run")
        }
        for (first, second) in zip(smoothed, smoothed.dropFirst()) {
            XCTAssertLessThan(first.x, second.x, "the points keep their path order")
        }
    }

    func testHighlighterInputIsDecimatedAtTwoPixels() {
        XCTAssertTrue(
            CanvasView.shouldAppendHighlighterPoint(last: nil, next: CGPoint(x: 40, y: 50)),
            "the first captured point is always kept"
        )
        XCTAssertFalse(
            CanvasView.shouldAppendHighlighterPoint(
                last: CGPoint(x: 10, y: 10),
                next: CGPoint(x: 11.9, y: 10)
            ),
            "a 1.9 px move is below the minimum spacing"
        )
        XCTAssertTrue(
            CanvasView.shouldAppendHighlighterPoint(
                last: CGPoint(x: 10, y: 10),
                next: CGPoint(x: 12, y: 10)
            ),
            "exactly 2 px is kept"
        )
        XCTAssertTrue(
            CanvasView.shouldAppendHighlighterPoint(
                last: CGPoint(x: 10, y: 10),
                next: CGPoint(x: 15, y: 18)
            ),
            "a larger move is kept"
        )
    }

    func testHighlighterSmoothingUsesTwoPassesOnlyForTheLiveAnnotation() {
        let live = UUID()
        let other = UUID()

        XCTAssertEqual(
            AnnotationRenderer.highlighterSmoothingIterations(
                for: live,
                liveAnnotationID: live
            ),
            2,
            "the stroke being dragged uses two passes"
        )
        XCTAssertEqual(
            AnnotationRenderer.highlighterSmoothingIterations(
                for: live,
                liveAnnotationID: other
            ),
            Annotation.defaultHighlighterSmoothingIterations,
            "other highlighters keep the full smoothing"
        )
        XCTAssertEqual(
            AnnotationRenderer.highlighterSmoothingIterations(
                for: live,
                liveAnnotationID: nil
            ),
            Annotation.defaultHighlighterSmoothingIterations,
            "committed and exported strokes keep the full smoothing"
        )
        XCTAssertEqual(Annotation.defaultHighlighterSmoothingIterations, 4)
    }

    // MARK: - Task 5 tools

    func testTextBoundsAndHitTestUseTheBubbleGeometry() {
        let centre = CGPoint(x: 100, y: 100)
        let text = Annotation(
            kind: .text,
            points: [centre],
            fontSize: 24,
            text: "Hello"
        )
        let bubble = text.textBubbleRect
        let glyphs = text.textBounds

        // points[0] is the bubble centre, so bubble and glyph box are both
        // centred on it.
        XCTAssertEqual(bubble.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(bubble.midY, centre.y, accuracy: 0.0001)
        XCTAssertEqual(glyphs.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(glyphs.midY, centre.y, accuracy: 0.0001)
        XCTAssertGreaterThan(glyphs.width, 0)
        XCTAssertGreaterThanOrEqual(glyphs.height, 24)
        XCTAssertEqual(glyphs.minX, bubble.minX + 0.4 * 24, accuracy: 0.0001)
        XCTAssertEqual(glyphs.minY, bubble.minY + 0.25 * 24, accuracy: 0.0001)

        // The annotation bounds are the bubble plus the tail, not the glyph box.
        XCTAssertEqual(text.bounds.minX, bubble.minX, accuracy: 0.0001)
        XCTAssertEqual(text.bounds.minY, bubble.minY, accuracy: 0.0001)
        XCTAssertEqual(text.bounds.maxY, bubble.maxY + 0.35 * 24, accuracy: 0.0001)
        XCTAssertTrue(text.hitTest(centre, tolerance: 0))
        XCTAssertFalse(text.hitTest(CGPoint(x: 100, y: 400), tolerance: 1))
        XCTAssertEqual(text.handlePoints, [])
    }

    func testTextBubbleGeometryMatchesTheApprovedFormulas() {
        let centre = CGPoint(x: 100, y: 100)
        let text = Annotation(
            kind: .text,
            points: [centre],
            fontSize: 48,
            text: "Hi"
        )
        let glyphs = text.textBounds
        let bubble = text.textBubbleRect

        // The bubble is centred on points[0] at glyph box + 2 × padding, with
        // pX = 0.4 * 48 and pY = 0.25 * 48.
        XCTAssertEqual(bubble.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(bubble.midY, centre.y, accuracy: 0.0001)
        XCTAssertEqual(bubble.width, glyphs.width + 38.4, accuracy: 0.0001)
        XCTAssertEqual(bubble.height, glyphs.height + 24, accuracy: 0.0001)

        // The glyphs draw from the bubble's top-left plus the padding.
        XCTAssertEqual(glyphs.minX, bubble.minX + 19.2, accuracy: 0.0001)
        XCTAssertEqual(glyphs.minY, bubble.minY + 12, accuracy: 0.0001)
        XCTAssertEqual(text.textBubbleCornerRadius, 16.8, accuracy: 0.0001)

        let tail = text.textTailPoints
        XCTAssertEqual(tail.count, 3)
        XCTAssertEqual(tail[0].x, 100 - 10.56, accuracy: 0.0001)
        XCTAssertEqual(tail[0].y, bubble.maxY, accuracy: 0.0001)
        XCTAssertEqual(tail[1].x, 100 + 10.56, accuracy: 0.0001)
        XCTAssertEqual(tail[1].y, bubble.maxY, accuracy: 0.0001)
        XCTAssertEqual(tail[2].x, 100, accuracy: 0.0001)
        XCTAssertEqual(tail[2].y, bubble.maxY + 16.8, accuracy: 0.0001)

        XCTAssertEqual(text.bounds, text.textBubbleBounds)
        XCTAssertEqual(text.bounds.minX, bubble.minX)
        XCTAssertEqual(text.bounds.minY, bubble.minY)
        XCTAssertEqual(text.bounds.maxX, bubble.maxX)
        XCTAssertEqual(text.bounds.maxY, bubble.maxY + 16.8, accuracy: 0.0001)
        XCTAssertTrue(
            text.bounds.contains(CGPoint(x: centre.x, y: tail[2].y - 1)),
            "bounds include the tail"
        )
    }

    func testTextBubbleScalesWithTheFontSize() {
        let centre = CGPoint(x: 100, y: 100)
        let small = Annotation(kind: .text, points: [centre], fontSize: 48, text: "Hi")
        let large = Annotation(kind: .text, points: [centre], fontSize: 96, text: "Hi")
        let smallBubble = small.textBubbleRect
        let largeBubble = large.textBubbleRect

        // Doubling the font keeps the bubble centred and doubles the padding.
        XCTAssertEqual(smallBubble.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(smallBubble.midY, centre.y, accuracy: 0.0001)
        XCTAssertEqual(largeBubble.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(largeBubble.midY, centre.y, accuracy: 0.0001)
        XCTAssertEqual(small.textBounds.minX - smallBubble.minX, 19.2, accuracy: 0.0001)
        XCTAssertEqual(large.textBounds.minX - largeBubble.minX, 38.4, accuracy: 0.0001)
        XCTAssertEqual(small.textBounds.minY - smallBubble.minY, 12, accuracy: 0.0001)
        XCTAssertEqual(large.textBounds.minY - largeBubble.minY, 24, accuracy: 0.0001)
        XCTAssertEqual(
            largeBubble.width - large.textBounds.width,
            2 * (smallBubble.width - small.textBounds.width),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            largeBubble.height - large.textBounds.height,
            2 * (smallBubble.height - small.textBounds.height),
            accuracy: 0.0001
        )
        XCTAssertEqual(large.textBubbleCornerRadius, 33.6, accuracy: 0.0001)

        let smallTail = small.textTailPoints
        let largeTail = large.textTailPoints
        XCTAssertEqual(largeTail[0].x, centre.x - 21.12, accuracy: 0.0001)
        XCTAssertEqual(largeTail[1].x, centre.x + 21.12, accuracy: 0.0001)
        XCTAssertEqual(largeTail[2].x, centre.x, accuracy: 0.0001)
        XCTAssertEqual(largeTail[2].y, largeBubble.maxY + 33.6, accuracy: 0.0001)
        XCTAssertEqual(largeBubble.midX - largeTail[0].x, 2 * (smallBubble.midX - smallTail[0].x), accuracy: 0.0001)
        XCTAssertEqual(largeTail[2].y - largeBubble.maxY, 2 * (smallTail[2].y - smallBubble.maxY), accuracy: 0.0001)
    }

    func testTextHitTestCoversTheBubblePaddingAndTail() {
        let centre = CGPoint(x: 100, y: 100)
        let text = Annotation(
            kind: .text,
            points: [centre],
            fontSize: 48,
            text: "Hi"
        )
        let bubble = text.textBubbleRect
        let tailBaseY = bubble.maxY
        let tailTipY = bubble.maxY + 0.35 * 48

        // Horizontal padding band, between the bubble's left edge and the
        // centred glyph box.
        XCTAssertTrue(text.hitTest(CGPoint(x: bubble.minX + 4, y: centre.y), tolerance: 0))
        // Vertical padding band.
        XCTAssertTrue(text.hitTest(CGPoint(x: centre.x, y: bubble.minY + 4), tolerance: 0))
        // Inside the tail.
        XCTAssertTrue(text.hitTest(CGPoint(x: centre.x, y: tailBaseY + 8), tolerance: 0))
        // Outside both the bubble and the tail.
        XCTAssertFalse(text.hitTest(CGPoint(x: bubble.maxX + 40, y: centre.y), tolerance: 0))
        XCTAssertFalse(text.hitTest(CGPoint(x: centre.x, y: tailTipY + 40), tolerance: 0))
        XCTAssertFalse(text.hitTest(CGPoint(x: centre.x + 20, y: tailBaseY + 10), tolerance: 0))

        // Tolerance applies to the bubble edge and to the tail edges.
        XCTAssertTrue(text.hitTest(CGPoint(x: bubble.maxX + 3, y: centre.y), tolerance: 4))
        XCTAssertFalse(text.hitTest(CGPoint(x: bubble.maxX + 3, y: centre.y), tolerance: 1))
        // The sample sits 10 pt below the bubble, beyond the expanded bubble at
        // this tolerance, so only the tail's sloping edge (distance ≈ 6.5) hits.
        XCTAssertTrue(
            text.hitTest(CGPoint(x: centre.x + 12, y: tailBaseY + 10), tolerance: 7),
            "tolerance reaches the tail's sloping edge"
        )
        XCTAssertFalse(
            text.hitTest(CGPoint(x: centre.x + 12, y: tailBaseY + 10), tolerance: 6)
        )

        // Empty text still has a bubble frame for the inline editor, but no hit.
        let empty = Annotation(kind: .text, points: [centre], fontSize: 48)
        XCTAssertFalse(empty.hitTest(centre, tolerance: 8))
    }

    func testFinishTextEditingCommitsAndEmptyCommitRemoves() throws {
        let state = try makeState()
        let text = Annotation(kind: .text, points: [CGPoint(x: 10, y: 10)], fontSize: 24, text: "")
        state.beginGesture()
        state.add(text)
        XCTAssertTrue(state.finishTextEditing(id: text.id, commit: "Hello", isNew: true, original: ""))
        XCTAssertTrue(state.endGesture())
        XCTAssertEqual(state.annotations.first?.text, "Hello")

        let empty = Annotation(kind: .text, points: [CGPoint(x: 20, y: 20)], fontSize: 24)
        state.beginGesture()
        state.add(empty)
        XCTAssertFalse(state.finishTextEditing(id: empty.id, commit: "   ", isNew: true, original: ""))
        XCTAssertFalse(state.endGesture())
        XCTAssertEqual(state.annotations.map(\.id), [text.id])
    }

    func testCancelNewTextRemovesItWithoutAnUndoEntry() throws {
        let state = try makeState()
        state.beginGesture()
        let text = state.makeAnnotation(kind: .text, at: .zero)
        state.add(text)

        XCTAssertFalse(state.finishTextEditing(id: text.id, commit: nil, isNew: true, original: ""))
        XCTAssertFalse(state.endGesture())
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertFalse(state.canUndo)
    }

    func testCancelExistingTextRestoresTheOriginalWithoutAnUndoEntry() throws {
        let state = try makeState()
        let text = Annotation(
            kind: .text,
            points: [CGPoint(x: 10, y: 10)],
            fontSize: 24,
            text: "Hello"
        )
        state.annotations = [text]
        state.beginGesture()

        XCTAssertFalse(state.finishTextEditing(id: text.id, commit: nil, isNew: false, original: "Hello"))
        XCTAssertFalse(state.endGesture())
        XCTAssertEqual(state.annotations.first?.text, "Hello")
        XCTAssertFalse(state.canUndo)
    }

    func testMouseUpEndsGesturesOnlyWithoutInlineText() throws {
        let state = try makeState()
        let canvas = CanvasView(state: state)
        let event = try makeMouseUpEvent()

        state.beginGesture()
        canvas.editingTextID = UUID()
        canvas.mouseUp(with: event)
        XCTAssertTrue(state.isGestureActive, "an open inline editor owns its gesture")

        canvas.editingTextID = nil
        canvas.mouseUp(with: event)
        XCTAssertFalse(state.isGestureActive)
    }

    func testCancelNewTextAfterTheMouseUpLeavesNoUndoEntry() throws {
        let state = try makeState()
        let canvas = CanvasView(state: state)
        let event = try makeMouseUpEvent()

        state.beginGesture()
        let text = state.makeAnnotation(kind: .text, at: .zero)
        state.add(text)
        canvas.editingTextID = text.id
        canvas.mouseUp(with: event)
        XCTAssertTrue(state.isGestureActive, "the inline editor still owns the gesture")

        XCTAssertFalse(state.finishTextEditing(id: text.id, commit: nil, isNew: true, original: ""))
        state.endGesture()
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertFalse(state.canUndo)
    }

    func testExistingTextReEditIsUndoable() throws {
        let state = try makeState()
        let text = Annotation(
            kind: .text,
            points: [CGPoint(x: 10, y: 10)],
            fontSize: 24,
            text: "Hello"
        )
        state.annotations = [text]

        state.beginGesture()
        XCTAssertTrue(
            state.finishTextEditing(id: text.id, commit: "Bye", isNew: false, original: "Hello")
        )
        XCTAssertTrue(state.endGesture())
        XCTAssertEqual(state.annotations.first?.text, "Bye")

        state.undo()
        XCTAssertEqual(state.annotations.first?.text, "Hello")
        state.redo()
        XCTAssertEqual(state.annotations.first?.text, "Bye")
    }

    func testTextCommitIsOneUndoStep() throws {
        let state = try makeState()
        state.beginGesture()
        let text = state.makeAnnotation(kind: .text, at: .zero)
        state.add(text)
        XCTAssertTrue(state.finishTextEditing(id: text.id, commit: "Hi", isNew: true, original: ""))
        XCTAssertTrue(state.endGesture())

        XCTAssertEqual(state.annotations.first?.text, "Hi")
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty, "undo removes the committed text in one step")
        state.redo()
        XCTAssertEqual(state.annotations.first?.text, "Hi")
    }

    func testStyleEditWhileInlineTextIsOpenKeepsTheCommitUndoable() throws {
        let state = try makeState()
        state.beginGesture()
        let text = state.makeAnnotation(kind: .text, at: .zero)
        state.add(text)
        state.isInlineTextEditing = true

        state.width = 14
        XCTAssertTrue(state.isGestureActive, "a style edit must not close the text gesture")
        XCTAssertEqual(state.annotations.first?.lineWidth, 14)

        state.finishTextEditing(id: text.id, commit: "Hi", isNew: true, original: "")
        state.isInlineTextEditing = false
        XCTAssertTrue(state.endGesture())

        state.undo()
        XCTAssertTrue(state.annotations.isEmpty, "one undo removes the text, not just its content")
        state.redo()
        XCTAssertEqual(state.annotations.first?.text, "Hi")
    }

    func testCounterNumberIsReusedAfterDelete() throws {
        let state = try makeState()
        let first = state.makeAnnotation(kind: .counter, at: CGPoint(x: 20, y: 20))
        state.add(first)
        let second = state.makeAnnotation(kind: .counter, at: CGPoint(x: 60, y: 20))
        state.add(second)

        XCTAssertEqual([first.number, second.number], [1, 2])

        state.deleteSelected() // removes the selected second counter
        let third = state.makeAnnotation(kind: .counter, at: CGPoint(x: 100, y: 20))
        state.add(third)

        XCTAssertEqual(third.number, 2, "the highest deleted number is reused")
        XCTAssertEqual(state.annotations.filter { $0.kind == .counter }.map(\.number), [1, 2])

        state.selectedAnnotationID = first.id
        state.deleteSelected() // removes counter 1
        state.selectedAnnotationID = third.id
        state.deleteSelected() // removes counter 2
        XCTAssertTrue(
            state.annotations.filter { $0.kind == .counter }.isEmpty,
            "no counter remains"
        )
        let fourth = state.makeAnnotation(kind: .counter, at: CGPoint(x: 140, y: 20))
        state.add(fourth)

        XCTAssertEqual(fourth.number, 1, "numbering restarts at 1 with no counters left")
    }

    func testCounterNumberIsReusedAfterUndo() throws {
        let state = try makeState()
        state.beginGesture()
        let first = state.makeAnnotation(kind: .counter, at: CGPoint(x: 20, y: 20))
        state.add(first)
        state.endGesture()
        XCTAssertEqual(first.number, 1)

        state.undo()
        XCTAssertTrue(state.annotations.isEmpty)

        state.beginGesture()
        let second = state.makeAnnotation(kind: .counter, at: CGPoint(x: 60, y: 20))
        state.add(second)
        state.endGesture()
        XCTAssertEqual(second.number, 1, "an undone counter number is reused")

        state.beginGesture()
        let third = state.makeAnnotation(kind: .counter, at: CGPoint(x: 100, y: 20))
        state.add(third)
        state.endGesture()
        XCTAssertEqual(third.number, 2)

        state.undo() // removes counter 2, leaves [1]
        XCTAssertEqual(state.annotations.map(\.number), [1])

        state.beginGesture()
        let fourth = state.makeAnnotation(kind: .counter, at: CGPoint(x: 140, y: 20))
        state.add(fourth)
        state.endGesture()
        XCTAssertFalse(state.canRedo, "placing a counter clears the redo that held the higher number")
        XCTAssertEqual(fourth.number, 2, "undoing the highest counter reuses its number")
    }

    func testCounterGeometryAndHitTest() {
        let counter = Annotation(kind: .counter, points: [CGPoint(x: 50, y: 50)], number: 1)

        // points[0] is the anchor; the badge sits up and to the right of it.
        XCTAssertEqual(counter.counterAnchor, CGPoint(x: 50, y: 50))
        XCTAssertEqual(counter.counterDiameter, 48)
        XCTAssertEqual(counter.counterBounds, CGRect(x: 50, y: 2, width: 48, height: 48))
        XCTAssertEqual(counter.bounds, CGRect(x: 50, y: 2, width: 48, height: 48))
        XCTAssertEqual(counter.counterTail, [
            CGPoint(x: 50, y: 50),
            CGPoint(x: 50, y: 26),
            CGPoint(x: 74, y: 50),
        ])

        XCTAssertTrue(counter.hitTest(CGPoint(x: 74, y: 26), tolerance: 0), "circle centre")
        XCTAssertTrue(counter.hitTest(CGPoint(x: 56, y: 44), tolerance: 0), "inside the tail")
        XCTAssertTrue(counter.hitTest(CGPoint(x: 50, y: 50), tolerance: 0), "the anchor itself")
        XCTAssertFalse(counter.hitTest(CGPoint(x: 54, y: 6), tolerance: 0), "empty corner")
        XCTAssertFalse(counter.hitTest(CGPoint(x: 30, y: 30), tolerance: 0))

        XCTAssertTrue(counter.hitTest(CGPoint(x: 100, y: 26), tolerance: 3), "just past the circle edge")
        XCTAssertFalse(counter.hitTest(CGPoint(x: 100, y: 26), tolerance: 0))
        XCTAssertEqual(counter.handlePoints, [])
    }

    func testCounterPinScalesWithTheDiameter() {
        let counter = Annotation(
            kind: .counter,
            points: [CGPoint(x: 50, y: 50)],
            fontSize: 96,
            number: 1
        )

        XCTAssertEqual(counter.counterBounds, CGRect(x: 50, y: -46, width: 96, height: 96))
        XCTAssertEqual(counter.counterTail, [
            CGPoint(x: 50, y: 50),
            CGPoint(x: 50, y: 2),
            CGPoint(x: 98, y: 50),
        ])
        XCTAssertTrue(counter.hitTest(CGPoint(x: 98, y: 2), tolerance: 0), "circle centre")
        XCTAssertFalse(counter.hitTest(CGPoint(x: 52, y: -40), tolerance: 0), "empty corner")
    }

    // MARK: - Counter selection chrome and hover routing

    func testCounterAnchorMarkerIsCentredOnTheAnchorAndScalesWithTheCanvas() {
        let anchor = CGPoint(x: 50, y: 60)

        let atOne = CanvasView.counterAnchorMarkerRect(anchor: anchor, scale: 1)
        XCTAssertEqual(atOne, CGRect(x: 45.5, y: 55.5, width: 9, height: 9))
        XCTAssertEqual(atOne.midX, anchor.x)
        XCTAssertEqual(atOne.midY, anchor.y)

        let atTwo = CanvasView.counterAnchorMarkerRect(anchor: anchor, scale: 2)
        XCTAssertEqual(atTwo, CGRect(x: 47.75, y: 57.75, width: 4.5, height: 4.5))
        XCTAssertEqual(atTwo.midX, anchor.x, "the marker stays centred at any zoom")
        XCTAssertEqual(atTwo.midY, anchor.y)
    }

    func testCountersSkipTheSelectionOutline() {
        XCTAssertFalse(CanvasView.drawsSelectionOutline(for: .counter))
        XCTAssertTrue(CanvasView.drawsSelectionOutline(for: .rectangle))
        XCTAssertTrue(CanvasView.drawsSelectionOutline(for: .text))
        XCTAssertTrue(CanvasView.drawsSelectionOutline(for: .line))
    }

    func testDrawingToolsHoverAndSelectCountersInsteadOfDrawing() {
        for tool in EditorTool.allCases where tool != .text && tool != .pointer {
            XCTAssertEqual(
                CanvasView.hoverCursor(for: tool, overCounter: true),
                .arrow,
                "\(tool.rawValue) shows the arrow over a counter"
            )
            XCTAssertEqual(
                CanvasView.hoverCursor(for: tool, overCounter: false),
                .crosshair,
                "\(tool.rawValue) keeps the crosshair elsewhere"
            )
            XCTAssertTrue(CanvasView.selectsCounterBeforeDrawing(tool: tool, counterHit: true))
            XCTAssertFalse(
                CanvasView.selectsCounterBeforeDrawing(tool: tool, counterHit: false),
                "\(tool.rawValue) still draws when the press misses every counter"
            )
        }

        XCTAssertEqual(CanvasView.hoverCursor(for: .text, overCounter: true), .iBeam)
        XCTAssertEqual(CanvasView.hoverCursor(for: .text, overCounter: false), .iBeam)
        XCTAssertFalse(CanvasView.selectsCounterBeforeDrawing(tool: .text, counterHit: true))

        XCTAssertNil(CanvasView.hoverCursor(for: .pointer, overCounter: true))
        XCTAssertNil(CanvasView.hoverCursor(for: .pointer, overCounter: false))
        XCTAssertFalse(CanvasView.selectsCounterBeforeDrawing(tool: .pointer, counterHit: true))
    }

    func testCounterToolClickOnAnExistingCounterSelectsInsteadOfPlacing() throws {
        let state = try makeState()
        // A window-less canvas maps a zero-location event to the image centre.
        let anchor = CGPoint(x: 100, y: 90)
        let counter = Annotation(kind: .counter, points: [anchor], number: 1)
        state.annotations = [counter]
        state.selectedAnnotationID = nil
        state.tool = .counter
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())

        XCTAssertEqual(state.annotations.count, 1, "the click must not place a second counter")
        XCTAssertEqual(state.selectedAnnotationID, counter.id)
        XCTAssertEqual(state.annotations.first?.counterAnchor, anchor, "selecting must not move the pin")
    }

    func testCounterToolClickOnEmptyCanvasStillPlacesACounter() throws {
        let state = try makeState()
        let counter = Annotation(kind: .counter, points: [CGPoint(x: 10, y: 10)], number: 1)
        state.annotations = [counter]
        state.selectedAnnotationID = nil
        state.tool = .counter
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())

        XCTAssertEqual(state.annotations.count, 2, "an empty press still places a counter")
        XCTAssertEqual(state.selectedAnnotationID, state.annotations.last?.id)
    }

    func testMagnifierPreviewStaysHiddenOverACounterAcrossRefreshAndToolSwitch() throws {
        let state = try makeState()
        // The zero-location event maps to the image centre; this badge is
        // centred there.
        let counter = Annotation(kind: .counter, points: [CGPoint(x: 76, y: 99)], number: 1)
        state.annotations = [counter]
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        canvas.mouseMoved(with: try makeMouseMovedEvent())
        XCTAssertFalse(
            canvas.isMagnifierPreviewActive,
            "no loupe while the click would select the pin"
        )

        canvas.refresh()
        XCTAssertFalse(
            canvas.isMagnifierPreviewActive,
            "a SwiftUI refresh must not bring the loupe back over the pin"
        )

        state.tool = .rectangle
        canvas.keyDown(with: try makeKeyEvent(characters: "g", keyCode: 5))
        XCTAssertEqual(state.tool, .magnifier)
        XCTAssertFalse(
            canvas.isMagnifierPreviewActive,
            "a keyboard tool switch must not bring the loupe back over the pin"
        )
    }

    func testMagnifierPreviewActivatesOffACounterAcrossRefresh() throws {
        let state = try makeState()
        let counter = Annotation(kind: .counter, points: [CGPoint(x: 10, y: 10)], number: 1)
        state.annotations = [counter]
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        canvas.mouseMoved(with: try makeMouseMovedEvent())
        XCTAssertTrue(
            canvas.isMagnifierPreviewActive,
            "the loupe follows the cursor off the pin"
        )

        canvas.refresh()
        XCTAssertTrue(canvas.isMagnifierPreviewActive)

        canvas.mouseExited(with: try makeMouseExitedEvent())
        XCTAssertFalse(canvas.isMagnifierPreviewActive, "leaving the canvas hides the loupe")
    }

    func testMovingCanvasToAnotherWindowDropsTheStaleHover() throws {
        let state = try makeState()
        state.tool = .magnifier
        let canvas = CanvasView(state: state)
        canvas.mouseMoved(with: try makeMouseMovedEvent())
        XCTAssertTrue(canvas.isMagnifierPreviewActive, "the loupe follows the cursor")

        // Moving to a non-nil window is still a window change: the tracked
        // point belongs to the old window and must not survive it.
        let otherWindow = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        canvas.viewWillMove(toWindow: otherWindow)
        XCTAssertFalse(
            canvas.isMagnifierPreviewActive,
            "a canvas moved between windows must not keep a stale hover or loupe"
        )
    }

    func testDrawingToolCounterPressMovesTheCounterNotTheOverlyingAnnotation() throws {
        let state = try makeState()
        let anchor = CGPoint(x: 76, y: 99)
        let counter = Annotation(kind: .counter, points: [anchor], number: 1)
        // The line is on top of the pin, so the generic topmost pick would take
        // the line instead of the counter.
        let line = Annotation(
            kind: .line,
            points: [CGPoint(x: 50, y: 75), CGPoint(x: 150, y: 75)],
            color: .blue,
            lineWidth: 4
        )
        state.annotations = [counter, line]
        state.selectedAnnotationID = nil
        state.tool = .counter
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 10, y: 0)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        XCTAssertEqual(state.selectedAnnotationID, counter.id)
        XCTAssertEqual(
            state.annotations.first { $0.id == counter.id }?.counterAnchor,
            CGPoint(x: 86, y: 99),
            "the press moves the counter under it"
        )
        XCTAssertEqual(
            state.annotations.first { $0.id == line.id }?.bounds,
            line.bounds,
            "the overlying line must not move"
        )
    }

    func testDrawingToolCounterPressMovesTheCounterNotTheSelectedHandle() throws {
        let state = try makeState()
        let anchor = CGPoint(x: 76, y: 99)
        let counter = Annotation(kind: .counter, points: [anchor], number: 1)
        // The rectangle's top-left handle sits exactly on the press point.
        let rectangle = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 100, y: 75), CGPoint(x: 160, y: 115)],
            color: .green,
            lineWidth: 4
        )
        state.annotations = [counter, rectangle]
        state.selectedAnnotationID = rectangle.id
        state.tool = .rectangle
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 10, y: 0)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        XCTAssertEqual(state.selectedAnnotationID, counter.id)
        XCTAssertEqual(
            state.annotations.first { $0.id == counter.id }?.counterAnchor,
            CGPoint(x: 86, y: 99),
            "the press moves the counter under it"
        )
        XCTAssertEqual(
            state.annotations.first { $0.id == rectangle.id }?.bounds,
            rectangle.bounds,
            "the selected handle must not resize instead"
        )
    }

    func testResolvedHoverCursorPrefersCountersAndHandles() {
        // The pointer tool over a selected handle shows a resize cursor.
        XCTAssertEqual(
            CanvasView.resolvedHoverCursor(for: .pointer, overCounter: false, handleIndex: 4),
            .resize(4)
        )
        // With no handle under the cursor the pointer tool falls back to the
        // arrow.
        XCTAssertEqual(
            CanvasView.resolvedHoverCursor(for: .pointer, overCounter: false, handleIndex: nil),
            .arrow
        )
        // Drawing tools keep their own cursor off a handle; over a counter the
        // arrow always wins.
        XCTAssertEqual(
            CanvasView.resolvedHoverCursor(for: .rectangle, overCounter: false, handleIndex: nil),
            .crosshair
        )
        XCTAssertEqual(
            CanvasView.resolvedHoverCursor(for: .text, overCounter: false, handleIndex: nil),
            .iBeam
        )
        for tool in EditorTool.allCases where tool != .text && tool != .pointer {
            XCTAssertEqual(
                CanvasView.resolvedHoverCursor(for: tool, overCounter: true, handleIndex: 0),
                .arrow,
                "\(tool.rawValue) shows the arrow over a counter even above a handle"
            )
        }
    }

    func testCounterSelectionDrawsTheAnchorMarkerWithoutAnOutline() throws {
        let counter = Annotation(kind: .counter, points: [CGPoint(x: 60, y: 80)], number: 1)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 160,
            height: 160,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 160, height: 160))
        context.saveGState()
        context.translateBy(x: 0, y: 160)
        context.scaleBy(x: 1, y: -1)
        CanvasView.drawSelection(for: counter, in: context, scale: 1, backingScale: 1)
        context.restoreGState()
        let layer = try XCTUnwrap(context.makeImage())

        let centre = pixel(layer, x: 60, y: 80)
        XCTAssertGreaterThan(centre.r, 240)
        XCTAssertGreaterThan(centre.g, 240)
        XCTAssertGreaterThan(centre.b, 240)
        XCTAssertEqual(centre.a, 255, "the anchor pixel is opaque white")

        // The marker is centred on the anchor: samples inside are opaque.
        for point in [
            CGPoint(x: 57, y: 80), CGPoint(x: 63, y: 80),
            CGPoint(x: 60, y: 77), CGPoint(x: 60, y: 83),
        ] {
            XCTAssertEqual(
                pixel(layer, x: Int(point.x), y: Int(point.y)).a,
                255,
                "the marker is centred on the anchor"
            )
        }
        // ... and nothing is drawn past the marker.
        for point in [
            CGPoint(x: 54, y: 80), CGPoint(x: 66, y: 80),
            CGPoint(x: 60, y: 74), CGPoint(x: 60, y: 86),
        ] {
            XCTAssertEqual(
                pixel(layer, x: Int(point.x), y: Int(point.y)).a,
                0,
                "no outline is drawn beyond the anchor marker"
            )
        }
        // The badge spans x 60...108, y 32...80; the generic accent outline
        // would land on its edge. Just outside it stays transparent.
        XCTAssertEqual(
            pixel(layer, x: 109, y: 56).a,
            0,
            "no accent outline is stroked around the counter bounds"
        )
    }

    func testCounterToolUsesTheNumberedCircleSymbol() {
        XCTAssertEqual(EditorTool.counter.symbolName, "1.circle")
    }

    func testToolGroupsFlattenToAllCasesInOrder() {
        XCTAssertEqual(
            EditorTool.groups.flatMap(\.tools),
            EditorTool.allCases,
            "the groups cover every tool in toolbar order"
        )
        XCTAssertEqual(
            EditorTool.groups.map(\.tools),
            [
                [.pointer],
                [.arrow, .line, .rectangle],
                [.highlighter, .text, .counter, .ruler],
                [.blur, .erase],
                [.spotlight, .zoom, .magnifier],
            ],
            "the control-bar groups list their tools in toolbar order"
        )

        for group in EditorTool.groups {
            XCTAssertFalse(group.tools.isEmpty, "\(group) has no tools")
        }

        XCTAssertEqual(EditorTool.groups.first?.tools.first, .pointer)
    }

    func testRulerLengthAndLabel() {
        let ruler = Annotation(
            kind: .ruler,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 10)],
            lineWidth: 4
        )
        XCTAssertEqual(ruler.rulerLength, 100, accuracy: 0.001)
        XCTAssertEqual(ruler.rulerLabel, "100 px")
        XCTAssertEqual(ruler.handlePoints.count, 2)

        let diagonal = Annotation(
            kind: .ruler,
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 40)],
            lineWidth: 4
        )
        XCTAssertEqual(diagonal.rulerLength, 50, accuracy: 0.001)
        XCTAssertEqual(diagonal.rulerLabel, "50 px")
    }

    func testNewToolHandlesAndHitTests() {
        for kind in [AnnotationKind.blur, .erase, .spotlight, .zoom] {
            let annotation = Annotation(
                kind: kind,
                points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 60)]
            )
            XCTAssertEqual(annotation.handlePoints.count, 8, "\(kind)")
            XCTAssertTrue(annotation.hitTest(CGPoint(x: 50, y: 40), tolerance: 0), "\(kind)")
            XCTAssertFalse(annotation.hitTest(CGPoint(x: 150, y: 40), tolerance: 0), "\(kind)")
        }

        // A legacy `.magnifier` without geometry draws nothing, not a lens.
        let legacyMagnifier = Annotation(
            kind: .magnifier,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 60)]
        )
        XCTAssertEqual(legacyMagnifier.handlePoints, [])
        XCTAssertEqual(legacyMagnifier.bounds, .zero)
        XCTAssertFalse(legacyMagnifier.hitTest(CGPoint(x: 50, y: 40), tolerance: 0))
    }

    func testToolOptionDefaultsAndAnnotationOptions() throws {
        let state = try makeState()

        XCTAssertEqual(state.textSize, 48)
        XCTAssertEqual(state.counterSize, 48)
        XCTAssertEqual(state.blurRadius, 12)
        XCTAssertEqual(state.zoomFactor, 2)
        XCTAssertEqual(state.spotlightShape, .ellipse)

        XCTAssertEqual(state.makeAnnotation(kind: .text, at: .zero).fontSize, 48)
        XCTAssertEqual(state.makeAnnotation(kind: .counter, at: .zero).fontSize, 48)
        XCTAssertEqual(state.makeAnnotation(kind: .blur, at: .zero).blurRadius, 12)
        XCTAssertEqual(state.makeAnnotation(kind: .zoom, at: .zero).zoomFactor, 2)
        XCTAssertEqual(state.makeAnnotation(kind: .spotlight, at: .zero).spotlightShape, .ellipse)

        state.textSize = 96
        state.counterSize = 72
        state.blurRadius = 24
        state.zoomFactor = 3
        state.spotlightShape = .rectangle

        XCTAssertEqual(state.makeAnnotation(kind: .text, at: .zero).fontSize, 96)
        XCTAssertEqual(state.makeAnnotation(kind: .counter, at: .zero).fontSize, 72)
        XCTAssertEqual(state.makeAnnotation(kind: .blur, at: .zero).blurRadius, 24)
        XCTAssertEqual(state.makeAnnotation(kind: .zoom, at: .zero).zoomFactor, 3)
        XCTAssertEqual(state.makeAnnotation(kind: .spotlight, at: .zero).spotlightShape, .rectangle)
    }

    func testOptionValuesClampToDocumentedRangesWhenAnnotationsAreCreated() throws {
        let state = try makeState()

        state.textSize = 4
        XCTAssertEqual(state.makeAnnotation(kind: .text, at: .zero).fontSize, 12)
        state.textSize = 500
        XCTAssertEqual(state.makeAnnotation(kind: .text, at: .zero).fontSize, 240)

        state.counterSize = 1
        XCTAssertEqual(state.makeAnnotation(kind: .counter, at: .zero).fontSize, 24)
        state.counterSize = 200
        XCTAssertEqual(state.makeAnnotation(kind: .counter, at: .zero).fontSize, 96)

        state.blurRadius = 1
        XCTAssertEqual(state.makeAnnotation(kind: .blur, at: .zero).blurRadius, 4)
        state.blurRadius = 99
        XCTAssertEqual(state.makeAnnotation(kind: .blur, at: .zero).blurRadius, 40)

        state.zoomFactor = 0.5
        XCTAssertEqual(state.makeAnnotation(kind: .zoom, at: .zero).zoomFactor, 1.5)
        state.zoomFactor = 9
        XCTAssertEqual(state.makeAnnotation(kind: .zoom, at: .zero).zoomFactor, 4)
    }

    func testSelectingAnAnnotationSyncsTypeSpecificOptionsOnly() throws {
        let state = try makeState()
        state.color = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        state.width = 9
        let chosenColor = state.color
        let chosenWidth = state.width

        let text = Annotation(
            kind: .text,
            points: [.zero],
            color: .green,
            lineWidth: 1,
            fontSize: 120,
            text: "Hi"
        )
        let counter = Annotation(
            kind: .counter,
            points: [.zero],
            lineWidth: 2,
            fontSize: 72,
            number: 1
        )
        let blur = Annotation(
            kind: .blur,
            points: [.zero, CGPoint(x: 10, y: 10)],
            lineWidth: 3,
            blurRadius: 30
        )
        let zoom = Annotation(
            kind: .zoom,
            points: [.zero, CGPoint(x: 10, y: 10)],
            lineWidth: 4,
            zoomFactor: 3.5
        )
        let magnifier = Annotation(
            kind: .magnifier,
            points: [.zero, CGPoint(x: 10, y: 10)],
            lineWidth: 5,
            zoomFactor: 1.75
        )
        let spotlight = Annotation(
            kind: .spotlight,
            points: [.zero, CGPoint(x: 10, y: 10)],
            lineWidth: 6,
            spotlightShape: .rectangle
        )
        let arrow = Annotation(
            kind: .arrow,
            points: [.zero, CGPoint(x: 10, y: 10)],
            color: .purple,
            lineWidth: 7
        )
        state.annotations = [text, counter, blur, zoom, magnifier, spotlight, arrow]

        state.selectedAnnotationID = text.id
        XCTAssertEqual(state.textSize, 120)
        state.selectedAnnotationID = counter.id
        XCTAssertEqual(state.counterSize, 72)
        state.selectedAnnotationID = blur.id
        XCTAssertEqual(state.blurRadius, 30)
        state.selectedAnnotationID = zoom.id
        XCTAssertEqual(state.zoomFactor, 3.5)
        state.selectedAnnotationID = magnifier.id
        XCTAssertEqual(
            state.zoomFactor,
            3.5,
            "the magnifier no longer drives the zoom option"
        )
        state.selectedAnnotationID = spotlight.id
        XCTAssertEqual(state.spotlightShape, .rectangle)
        state.selectedAnnotationID = arrow.id
        XCTAssertEqual(state.zoomFactor, 3.5, "unrelated kinds leave options alone")

        XCTAssertEqual(state.color, chosenColor, "selection never syncs colour")
        XCTAssertEqual(state.width, chosenWidth, "selection never syncs width")
    }

    func testOptionControlsUpdateTheSelectedAnnotationUndoNeutrally() throws {
        let state = try makeState()
        var repaints = 0
        state.onAnnotationsChanged = { repaints += 1 }

        let text = Annotation(kind: .text, points: [.zero], fontSize: 48, text: "Hi")
        state.annotations = [text]
        state.selectedAnnotationID = text.id
        state.textSize = 200
        XCTAssertEqual(state.annotations.first?.fontSize, 200)
        XCTAssertFalse(state.canUndo)

        let counter = Annotation(kind: .counter, points: [.zero], number: 1)
        state.annotations = [counter]
        state.selectedAnnotationID = counter.id
        state.counterSize = 96
        XCTAssertEqual(state.annotations.first?.fontSize, 96)

        let blur = Annotation(
            kind: .blur,
            points: [.zero, CGPoint(x: 10, y: 10)]
        )
        state.annotations = [blur]
        state.selectedAnnotationID = blur.id
        state.blurRadius = 33
        XCTAssertEqual(state.annotations.first?.blurRadius, 33)

        let zoom = Annotation(
            kind: .zoom,
            points: [.zero, CGPoint(x: 10, y: 10)]
        )
        state.annotations = [zoom]
        state.selectedAnnotationID = zoom.id
        state.zoomFactor = 3
        XCTAssertEqual(state.annotations.first?.zoomFactor, 3)

        let magnifier = Annotation(
            kind: .magnifier,
            points: [.zero, CGPoint(x: 10, y: 10)]
        )
        state.annotations = [magnifier]
        state.selectedAnnotationID = magnifier.id
        state.zoomFactor = 1.5
        XCTAssertEqual(
            state.annotations.first?.zoomFactor,
            2,
            "the zoom option no longer edits a magnifier"
        )
        XCTAssertEqual(state.magnifierFactor, 2, accuracy: 0.0001)

        let spotlight = Annotation(
            kind: .spotlight,
            points: [.zero, CGPoint(x: 10, y: 10)]
        )
        state.annotations = [spotlight]
        state.selectedAnnotationID = spotlight.id
        state.spotlightShape = .rectangle
        XCTAssertEqual(state.annotations.first?.spotlightShape, .rectangle)

        XCTAssertFalse(state.canUndo, "option edits stay out of the undo history")
        XCTAssertGreaterThanOrEqual(repaints, 5)
    }

    func testTextSizeChangeUpdatesBoundsAndHitTesting() throws {
        let state = try makeState()
        let text = Annotation(
            kind: .text,
            points: [CGPoint(x: 10, y: 10)],
            fontSize: 48,
            text: "Wide"
        )
        state.annotations = [text]
        state.selectedAnnotationID = text.id
        let small = state.annotations[0].bounds

        state.textSize = 200
        let large = state.annotations[0].bounds

        XCTAssertGreaterThan(large.width, small.width)
        XCTAssertGreaterThan(large.height, small.height)
        XCTAssertTrue(state.annotations[0].hitTest(
            CGPoint(x: large.maxX - 2, y: large.midY),
            tolerance: 0
        ))
    }

    func testOptionContextFallsBackToTheToolWhenSelectionHasNoControl() {
        XCTAssertEqual(EditorView.preferredOptionKind(selected: .arrow, tool: .text), .text)
        XCTAssertEqual(EditorView.preferredOptionKind(selected: .rectangle, tool: .counter), .counter)
        XCTAssertEqual(EditorView.preferredOptionKind(selected: .text, tool: .arrow), .text)
        XCTAssertEqual(EditorView.preferredOptionKind(selected: .spotlight, tool: .blur), .spotlight)
        XCTAssertEqual(EditorView.preferredOptionKind(selected: nil, tool: .magnifier), .magnifier)
        XCTAssertNil(EditorView.preferredOptionKind(selected: .arrow, tool: .arrow))
        XCTAssertNil(EditorView.preferredOptionKind(selected: .erase, tool: nil))
        XCTAssertNil(EditorView.preferredOptionKind(selected: nil, tool: nil))
    }

    func testOptionSlidersSpeakTheirUnits() {
        XCTAssertEqual(EditorView.spokenOptionValue("24", unit: "points"), "24 points")
        XCTAssertEqual(EditorView.spokenOptionValue("8", unit: "pixels"), "8 pixels")
        XCTAssertEqual(EditorView.spokenOptionValue("1.5", unit: "times"), "1.5 times")
    }

    func testEditorColorAccessibilityValue() {
        XCTAssertEqual(
            EditorView.hexString(for: NSColor(srgbRed: 1, green: 0.231, blue: 0.188, alpha: 1)),
            "#FF3B30"
        )
        XCTAssertEqual(EditorView.hexString(for: .white), "#FFFFFF")
        XCTAssertEqual(EditorView.hexString(for: .black), "#000000")
        XCTAssertEqual(
            EditorView.hexString(
                for: NSColor(displayP3Red: 1.2, green: -0.2, blue: 0.5, alpha: 1)
            ),
            "#FF0080"
        )
    }

    func testMagnifierFactorLabelFormatsOneDecimal() {
        XCTAssertEqual(EditorView.magnifierFactorLabel(2), "2.0×")
        XCTAssertEqual(EditorView.magnifierFactorLabel(1.75), "1.8×")
        XCTAssertEqual(EditorView.magnifierFactorLabel(2.5), "2.5×")
    }

    func testTextSizeChangeNotifiesAnOpenInlineEditor() throws {
        let state = try makeState()
        let text = Annotation(kind: .text, points: [.zero], fontSize: 48, text: "Hi")
        state.annotations = [text]
        state.selectedAnnotationID = text.id

        var notifications = 0
        state.onInlineTextStyleChanged = { notifications += 1 }

        state.textSize = 120
        XCTAssertEqual(state.annotations.first?.fontSize, 120)
        XCTAssertEqual(notifications, 0, "no refresh without an open field")

        state.isInlineTextEditing = true
        state.textSize = 160
        XCTAssertEqual(state.annotations.first?.fontSize, 160)
        XCTAssertEqual(notifications, 1)

        state.color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        XCTAssertEqual(notifications, 2, "colour changes refresh the field too")
        XCTAssertFalse(state.canUndo, "option edits stay undo-neutral")
    }

    func testInlineTextFieldFrameIncludesTheBubblePaddingBothWays() throws {
        let smallFont = NSFont.systemFont(ofSize: 48)
        let largeFont = NSFont.systemFont(ofSize: 240)
        let smallPadding = CGSize(width: 0.4 * 48, height: 0.25 * 48)
        let largePadding = CGSize(width: 0.4 * 240, height: 0.25 * 240)

        let small = TextEditingOverlay.fieldFrame(
            text: "Hello",
            font: smallFont,
            padding: smallPadding
        )
        let large = TextEditingOverlay.fieldFrame(
            text: "Hello",
            font: largeFont,
            padding: largePadding
        )

        let smallGlyphs = ("Hello" as NSString).size(withAttributes: [.font: smallFont])
        let largeGlyphs = ("Hello" as NSString).size(withAttributes: [.font: largeFont])
        let smallLine = ceil(smallFont.ascender - smallFont.descender + smallFont.leading)
        let largeLine = ceil(largeFont.ascender - largeFont.descender + largeFont.leading)

        // The frame is the glyph box plus the bubble padding on both sides.
        XCTAssertEqual(
            small.width,
            ceil(smallGlyphs.width) + 2 * smallPadding.width,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            small.height,
            max(ceil(smallGlyphs.height), smallLine) + 2 * smallPadding.height,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            large.width,
            ceil(largeGlyphs.width) + 2 * largePadding.width,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            large.height,
            max(ceil(largeGlyphs.height), largeLine) + 2 * largePadding.height,
            accuracy: 0.0001
        )
        XCTAssertGreaterThan(large.width, small.width)
        XCTAssertGreaterThan(large.height, small.height)

        let empty = TextEditingOverlay.fieldFrame(
            text: "",
            font: smallFont,
            padding: smallPadding
        )
        XCTAssertGreaterThanOrEqual(empty.width, 2 * smallPadding.width)
        XCTAssertGreaterThanOrEqual(empty.height, smallLine + 2 * smallPadding.height)

        // The field frame must agree with the renderer's committed bubble, not
        // merely with this test's own copy of the formula.
        for fontSize in [48.0, 240.0] {
            let annotation = Annotation(
                kind: .text,
                points: [CGPoint(x: 20, y: 20)],
                fontSize: fontSize,
                text: "Hi"
            )
            let rendererPadding = annotation.textBubblePadding(scaledBy: 1)
            let fieldFrame = TextEditingOverlay.fieldFrame(
                text: "Hi",
                font: NSFont.systemFont(ofSize: fontSize),
                padding: rendererPadding
            )
            XCTAssertEqual(
                fieldFrame.size.width,
                annotation.textBubbleRect.size.width,
                accuracy: 0.0001,
                "the inline field and the committed bubble agree at \(fontSize) pt"
            )
            XCTAssertEqual(
                fieldFrame.size.height,
                annotation.textBubbleRect.size.height,
                accuracy: 0.0001,
                "the inline field and the committed bubble agree at \(fontSize) pt"
            )
        }
    }

    func testInlineTextFieldTracksTheBubbleStyleAndStaysCentredOnTheBubbleCentre() throws {
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        let overlay = TextEditingOverlay()
        let anchor = CGPoint(x: 320, y: 300)
        let largeFont = NSFont.systemFont(ofSize: 240)
        let smallFont = NSFont.systemFont(ofSize: 48)
        let largePadding = CGSize(width: 0.4 * 240, height: 0.25 * 240)
        let smallPadding = CGSize(width: 0.4 * 48, height: 0.25 * 48)
        let largeTail = (halfBase: 0.22 * 240.0, height: 0.35 * 240.0)
        let smallTail = (halfBase: 0.22 * 48.0, height: 0.35 * 48.0)
        let bubbleColor = NSColor(srgbRed: 0.2, green: 0.6, blue: 0.3, alpha: 1)

        overlay.begin(
            at: anchor,
            in: host,
            text: "Hello",
            font: largeFont,
            textColor: .white,
            background: bubbleColor,
            padding: largePadding,
            cornerRadius: 0.35 * 240,
            tailHalfBase: largeTail.halfBase,
            tailHeight: largeTail.height,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let background = try XCTUnwrap(
            host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView
        )
        let largeFrame = TextEditingOverlay.fieldFrame(
            text: "Hello",
            font: largeFont,
            padding: largePadding
        )
        XCTAssertEqual(field.frame.size, largeFrame.size)
        XCTAssertEqual(
            field.frame.midX,
            anchor.x,
            accuracy: 0.0001,
            "the frame grows outwards from the bubble centre"
        )
        XCTAssertEqual(
            field.frame.midY,
            anchor.y,
            accuracy: 0.0001,
            "the frame grows outwards from the bubble centre"
        )
        XCTAssertEqual(field.textColor, .white)
        XCTAssertFalse(field.drawsBackground, "the field itself is transparent")
        XCTAssertNil(field.layer?.backgroundColor, "the field layer no longer paints the bubble")
        try assertBubbleBackground(background, color: bubbleColor, radius: 0.35 * 240)
        XCTAssertEqual(background.tailHalfBase, largeTail.halfBase, accuracy: 0.0001)
        XCTAssertEqual(background.tailHeight, largeTail.height, accuracy: 0.0001)

        let cell = try XCTUnwrap(field.cell as? TextEditingOverlay.InsetTextFieldCell)
        XCTAssertEqual(cell.textInsets.left, largePadding.width, accuracy: 0.0001)
        XCTAssertEqual(
            cell.textInsets.right,
            largePadding.width - 2,
            accuracy: 0.0001,
            "the right inset reserves a 2 pt caret allowance inside the padding"
        )
        XCTAssertEqual(cell.textInsets.top, largePadding.height, accuracy: 0.0001)
        XCTAssertEqual(cell.textInsets.bottom, largePadding.height, accuracy: 0.0001)

        let textRect = cell.drawingRect(forBounds: field.bounds)
        XCTAssertEqual(textRect.minX, field.bounds.minX + largePadding.width, accuracy: 0.0001)
        XCTAssertEqual(textRect.minY, field.bounds.minY + largePadding.height, accuracy: 0.0001)
        XCTAssertEqual(
            textRect.width,
            field.bounds.width - largePadding.width - (largePadding.width - 2),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            textRect.height,
            field.bounds.height - 2 * largePadding.height,
            accuracy: 0.0001
        )

        // Shrinking recomputes the size and, because the bubble centre is
        // fixed, pulls the origin in by half the size delta on both axes.
        overlay.update(
            font: smallFont,
            textColor: .white,
            background: bubbleColor,
            padding: smallPadding,
            cornerRadius: 0.35 * 48,
            tailHalfBase: smallTail.halfBase,
            tailHeight: smallTail.height
        )
        let smallFrame = TextEditingOverlay.fieldFrame(
            text: "Hello",
            font: smallFont,
            padding: smallPadding
        )
        XCTAssertEqual(field.frame.size, smallFrame.size, "the frame shrinks back with the font")
        XCTAssertEqual(field.frame.midX, anchor.x, accuracy: 0.0001, "the centre is unchanged")
        XCTAssertEqual(field.frame.midY, anchor.y, accuracy: 0.0001, "the centre is unchanged")
        XCTAssertGreaterThan(field.frame.minX, anchor.x - largePadding.width)
        XCTAssertGreaterThan(field.frame.minY, anchor.y - largePadding.height)
        XCTAssertEqual(field.font?.pointSize, 48)
        try assertBubbleBackground(background, color: bubbleColor, radius: 0.35 * 48)
        XCTAssertEqual(background.tailHalfBase, smallTail.halfBase, accuracy: 0.0001)
        XCTAssertEqual(background.tailHeight, smallTail.height, accuracy: 0.0001)
        XCTAssertEqual(background.frame.origin.y, field.frame.origin.y, accuracy: 0.0001)
        XCTAssertEqual(background.frame.height, field.frame.height + smallTail.height, accuracy: 0.0001)
        let updatedCell = try XCTUnwrap(field.cell as? TextEditingOverlay.InsetTextFieldCell)
        XCTAssertEqual(updatedCell.textInsets.left, smallPadding.width, accuracy: 0.0001)
        XCTAssertEqual(
            updatedCell.textInsets.right,
            smallPadding.width - 2,
            accuracy: 0.0001
        )

        // A live colour change re-tints the open bubble.
        let newColor = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.2, alpha: 1)
        overlay.update(
            font: smallFont,
            textColor: .white,
            background: newColor,
            padding: smallPadding,
            cornerRadius: 0.35 * 48,
            tailHalfBase: smallTail.halfBase,
            tailHeight: smallTail.height
        )
        try assertBubbleBackground(background, color: newColor, radius: 0.35 * 48)
        XCTAssertEqual(field.textColor, .white)
    }

    func testInlineTextFieldRehomesTheFieldEditorOnFontChange() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 700, height: 700),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let overlay = TextEditingOverlay()
        let anchor = CGPoint(x: 320, y: 300)
        let largeFont = NSFont.systemFont(ofSize: 240)
        let smallFont = NSFont.systemFont(ofSize: 48)
        let largePadding = CGSize(width: 0.4 * 240, height: 0.25 * 240)
        let smallPadding = CGSize(width: 0.4 * 48, height: 0.25 * 48)

        overlay.begin(
            at: anchor,
            in: host,
            text: "Hello",
            font: largeFont,
            textColor: .white,
            background: .green,
            padding: largePadding,
            cornerRadius: 0.35 * 240,
            tailHalfBase: 0.22 * 240,
            tailHeight: 0.35 * 240,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let editor = try XCTUnwrap(
            field.currentEditor() as? NSTextView,
            "a window-backed field creates a field editor"
        )

        overlay.update(
            font: smallFont,
            textColor: .white,
            background: .green,
            padding: smallPadding,
            cornerRadius: 0.35 * 48,
            tailHalfBase: 0.22 * 48,
            tailHeight: 0.35 * 48
        )

        // The editor must follow the shrunken field's text rect instead of
        // keeping the frame captured at `begin`.
        let textRect = try XCTUnwrap(field.cell?.drawingRect(forBounds: field.bounds))
        let expected = try XCTUnwrap(host.convert(textRect, from: field))
        let editorInHost = try XCTUnwrap(editor.superview?.convert(editor.frame, to: host))
        XCTAssertEqual(editorInHost.origin.x, expected.origin.x, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.origin.y, expected.origin.y, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.size.width, expected.size.width, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.size.height, expected.size.height, accuracy: 0.0001)
    }

    func testInlineTextFieldGrowsSymmetricallyWhileTypingAndRestoresWhenDeleting() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 700, height: 700),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let overlay = TextEditingOverlay()
        let anchor = CGPoint(x: 160, y: 360)
        let font = NSFont.systemFont(ofSize: 48)
        let padding = CGSize(width: 0.4 * 48, height: 0.25 * 48)
        let tailHeight = 0.35 * 48.0

        overlay.begin(
            at: anchor,
            in: host,
            text: "",
            font: font,
            textColor: .white,
            background: .green,
            padding: padding,
            cornerRadius: 0.35 * 48,
            tailHalfBase: 0.22 * 48,
            tailHeight: tailHeight,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let background = try XCTUnwrap(
            host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView
        )
        let editor = try XCTUnwrap(
            field.currentEditor() as? NSTextView,
            "a window-backed field creates a field editor"
        )
        let initial = TextEditingOverlay.fieldFrame(text: "", font: font, padding: padding)
        let initialFrame = CGRect(
            x: anchor.x - initial.width / 2,
            y: anchor.y - initial.height / 2,
            width: initial.width,
            height: initial.height
        )
        XCTAssertEqual(field.frame, initialFrame)
        XCTAssertEqual(field.frame.midX, anchor.x, accuracy: 0.0001)
        XCTAssertEqual(field.frame.midY, anchor.y, accuracy: 0.0001)

        // Typing must resize the bubble immediately and grow it equally left
        // and right around the fixed anchor, not only on commit.
        editor.insertText("Hello world", replacementRange: editor.selectedRange())

        let typed = field.stringValue
        XCTAssertEqual(typed, "Hello world", "the fresh keystrokes reach the field")
        let typedFrame = TextEditingOverlay.fieldFrame(text: typed, font: font, padding: padding)

        XCTAssertEqual(
            field.frame.width,
            typedFrame.width,
            accuracy: 0.5,
            "the bubble follows the typed text instead of staying at its initial size"
        )
        XCTAssertGreaterThan(field.frame.width, initial.width, "the bubble grows while typing")
        XCTAssertEqual(
            field.frame.height,
            initial.height,
            accuracy: 0.0001,
            "typing stays single-line"
        )
        XCTAssertEqual(field.frame.midX, anchor.x, accuracy: 0.0001, "growth stays centred")
        XCTAssertEqual(field.frame.midY, anchor.y, accuracy: 0.0001, "typing stays centred")
        XCTAssertEqual(
            anchor.x - field.frame.minX,
            field.frame.maxX - anchor.x,
            accuracy: 0.0001,
            "the bubble grows equally left and right"
        )
        XCTAssertLessThan(
            field.frame.origin.x,
            initialFrame.origin.x,
            "growth moves the left edge out"
        )
        XCTAssertEqual(
            background.frame,
            CGRect(
                x: field.frame.minX,
                y: field.frame.minY,
                width: field.frame.width,
                height: field.frame.height + tailHeight
            )
        )

        // The live field editor must follow the grown text rect.
        let textRect = try XCTUnwrap(field.cell?.drawingRect(forBounds: field.bounds))
        let expected = try XCTUnwrap(host.convert(textRect, from: field))
        let editorInHost = try XCTUnwrap(editor.superview?.convert(editor.frame, to: host))
        XCTAssertEqual(editorInHost.origin.x, expected.origin.x, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.origin.y, expected.origin.y, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.size.width, expected.size.width, accuracy: 0.0001)
        XCTAssertEqual(editorInHost.size.height, expected.size.height, accuracy: 0.0001)

        // Deleting back to empty restores the frame captured at `begin`.
        editor.insertText(
            "",
            replacementRange: NSRange(location: 0, length: (typed as NSString).length)
        )
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(field.frame, initialFrame, "the bubble shrinks back as text is deleted")
        XCTAssertEqual(background.frame.height, initialFrame.height + tailHeight, accuracy: 0.0001)
    }

    func testInlineTextFieldIsCentredOnTheBubbleAnchorAtEverySize() throws {
        let anchor = CGPoint(x: 320, y: 260)

        for fontSize in [48.0, 240.0] {
            let host = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 700))
            let overlay = TextEditingOverlay()
            let padding = CGSize(width: 0.4 * fontSize, height: 0.25 * fontSize)

            overlay.begin(
                at: anchor,
                in: host,
                text: "Hello",
                font: NSFont.systemFont(ofSize: fontSize),
                textColor: .white,
                background: .systemGreen,
                padding: padding,
                cornerRadius: 0.35 * fontSize,
                tailHalfBase: 0.22 * fontSize,
                tailHeight: 0.35 * fontSize,
                onCommit: { _ in },
                onCancel: {}
            )

            let field = try XCTUnwrap(
                host.subviews.first { $0 is NSTextField } as? NSTextField
            )
            XCTAssertEqual(
                field.frame.midX,
                anchor.x,
                accuracy: 0.0001,
                "the bubble is centred horizontally at \(fontSize) pt"
            )
            XCTAssertEqual(
                field.frame.midY,
                anchor.y,
                accuracy: 0.0001,
                "the bubble is centred vertically at \(fontSize) pt"
            )
            XCTAssertEqual(
                field.frame.size,
                TextEditingOverlay.fieldFrame(
                    text: "Hello",
                    font: NSFont.systemFont(ofSize: fontSize),
                    padding: padding
                ).size
            )
        }
    }

    func testLiveBubbleBackgroundSitsBehindTheFieldAndPassesClicksThrough() throws {
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        let overlay = TextEditingOverlay()
        let anchor = CGPoint(x: 300, y: 280)
        let fontSize = 48.0
        let tailHeight = 0.35 * fontSize
        let bubbleColor = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1)

        overlay.begin(
            at: anchor,
            in: host,
            text: "Hi",
            font: NSFont.systemFont(ofSize: fontSize),
            textColor: .white,
            background: bubbleColor,
            padding: CGSize(width: 0.4 * fontSize, height: 0.25 * fontSize),
            cornerRadius: 0.35 * fontSize,
            tailHalfBase: 0.22 * fontSize,
            tailHeight: tailHeight,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let background = try XCTUnwrap(
            host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView,
            "the live bubble owns a background view drawn behind the field"
        )
        let fieldIndex = try XCTUnwrap(host.subviews.firstIndex(of: field))
        let backgroundIndex = try XCTUnwrap(host.subviews.firstIndex(of: background))
        XCTAssertEqual(backgroundIndex + 1, fieldIndex, "the background sits directly behind the field")
        XCTAssertTrue(background.isFlipped, "the background draws in the canvas's y-down space")
        XCTAssertEqual(
            background.frame,
            CGRect(
                x: field.frame.minX,
                y: field.frame.minY,
                width: field.frame.width,
                height: field.frame.height + tailHeight
            ),
            "the background adds the tail below the field"
        )
        XCTAssertEqual(background.tailHeight, tailHeight, accuracy: 0.0001)
        XCTAssertNil(
            background.hitTest(CGPoint(x: background.frame.midX, y: background.frame.midY)),
            "the background lets bubble clicks reach the canvas"
        )
        XCTAssertNil(
            background.hitTest(CGPoint(x: background.frame.midX, y: background.frame.maxY - 1)),
            "a click in the tail still commits through the canvas"
        )
    }

    func testLiveBubbleBackgroundDrawsTheBubbleOnTopAndTheTailBelow() throws {
        let background = BubbleBackgroundView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        background.fillColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        background.cornerRadius = 10
        background.tailHalfBase = 12
        background.tailHeight = 20

        let rep = try XCTUnwrap(
            background.bitmapImageRepForCachingDisplay(in: background.bounds)
        )
        background.cacheDisplay(in: background.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / background.bounds.width

        func sample(_ point: CGPoint) throws -> Pixel {
            let colour = try XCTUnwrap(
                rep.colorAt(x: Int((point.x * scale).rounded()), y: Int((point.y * scale).rounded()))
            )
            let srgb = try XCTUnwrap(colour.usingColorSpace(.sRGB))
            return Pixel(
                r: Int((srgb.redComponent * 255).rounded()),
                g: Int((srgb.greenComponent * 255).rounded()),
                b: Int((srgb.blueComponent * 255).rounded()),
                a: Int((srgb.alphaComponent * 255).rounded())
            )
        }

        // Frame height 60 = 40 pt bubble + 20 pt tail. The view is flipped, so
        // the bubble fills the top part and the tail hangs below it.
        let bubble = try sample(CGPoint(x: 50, y: 35))
        XCTAssertEqual(bubble.a, 255, "the top part is the filled bubble")
        XCTAssertGreaterThan(bubble.r, 200)
        XCTAssertLessThan(bubble.g, 100)

        let tail = try sample(CGPoint(x: 50, y: 50))
        XCTAssertEqual(tail.a, 255, "the tail is drawn below the bubble")
        XCTAssertGreaterThan(tail.r, 200)

        let besideTail = try sample(CGPoint(x: 10, y: 50))
        XCTAssertEqual(besideTail.a, 0, "nothing is drawn beside the tail")
    }

    func testSharedTextBubbleDrawingPaintsTheBubbleAndTailOnly() throws {
        let annotation = Annotation(
            kind: .text,
            points: [CGPoint(x: 80, y: 70)],
            color: annotationRed,
            fontSize: 48,
            text: "Hi"
        )
        let size = CGSize(width: 200, height: 200)
        let helperLayer = try renderTextBubbleHelper(annotation, size: size)
        let committedLayer = try renderAnnotationLayer(
            [annotation],
            size: size,
            image: try makeState().image
        )

        let bubble = annotation.textBubbleRect
        let tail = annotation.textTailPoints
        let bubbleSample = CGPoint(x: bubble.minX + 5, y: bubble.midY)
        let tailSample = CGPoint(
            x: bubble.midX,
            y: bubble.maxY + (tail[2].y - bubble.maxY) / 2
        )

        // The committed renderer fills the bubble and tail through the same
        // helper, so both layers agree wherever the glyphs are not on top.
        for (name, layer) in [("helper", helperLayer), ("committed", committedLayer)] {
            XCTAssertTrue(
                isRed(pixel(layer, x: Int(bubbleSample.x), y: Int(bubbleSample.y))),
                "\(name) draws the bubble fill"
            )
            XCTAssertTrue(
                isRed(pixel(layer, x: Int(tailSample.x), y: Int(tailSample.y))),
                "\(name) draws the tail fill"
            )
        }

        let outside = pixel(
            helperLayer,
            x: Int(bubble.minX) - 5,
            y: Int(bubble.midY)
        )
        XCTAssertEqual(outside.a, 0, "the helper leaves everything outside the shape transparent")
    }

    func testLiveBubbleReTintAndRemovalOnCommitAndCancel() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 700, height: 700),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let overlay = TextEditingOverlay()
        let anchor = CGPoint(x: 260, y: 240)
        let fontSize = 48.0
        let padding = CGSize(width: 0.4 * fontSize, height: 0.25 * fontSize)
        var committed: String?

        func begin() {
            overlay.begin(
                at: anchor,
                in: host,
                text: "Hi",
                font: NSFont.systemFont(ofSize: fontSize),
                textColor: .white,
                background: .green,
                padding: padding,
                cornerRadius: 0.35 * fontSize,
                tailHalfBase: 0.22 * fontSize,
                tailHeight: 0.35 * fontSize,
                onCommit: { committed = $0 },
                onCancel: { committed = nil }
            )
        }

        func views() -> (field: NSTextField?, background: BubbleBackgroundView?) {
            (
                host.subviews.first { $0 is NSTextField } as? NSTextField,
                host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView
            )
        }

        begin()
        var (field, background) = views()
        let fieldView = try XCTUnwrap(field)
        let backgroundView = try XCTUnwrap(background)

        // A live colour change re-tints only the background; the glyphs stay white.
        let newColor = NSColor(srgbRed: 0.95, green: 0.3, blue: 0.1, alpha: 1)
        overlay.update(
            font: NSFont.systemFont(ofSize: fontSize),
            textColor: .white,
            background: newColor,
            padding: padding,
            cornerRadius: 0.35 * fontSize,
            tailHalfBase: 0.22 * fontSize,
            tailHeight: 0.35 * fontSize
        )
        try assertBubbleBackground(backgroundView, color: newColor, radius: 0.35 * fontSize)
        XCTAssertEqual(fieldView.textColor, .white)

        // Cancelling removes both views.
        _ = overlay.control(
            fieldView,
            textView: try XCTUnwrap(fieldView.currentEditor() as? NSTextView),
            doCommandBy: #selector(NSResponder.cancelOperation(_:))
        )
        (field, background) = views()
        XCTAssertNil(field, "cancel removes the field")
        XCTAssertNil(background, "cancel removes the bubble background")
        XCTAssertFalse(overlay.isEditing)

        // Committing removes both views too.
        begin()
        (field, background) = views()
        let commitField = try XCTUnwrap(field)
        XCTAssertNotNil(background)
        XCTAssertTrue(
            overlay.control(
                commitField,
                textView: try XCTUnwrap(commitField.currentEditor() as? NSTextView),
                doCommandBy: #selector(NSResponder.insertNewline(_:))
            )
        )
        (field, background) = views()
        XCTAssertNil(field, "commit removes the field")
        XCTAssertNil(background, "commit removes the bubble background")
        XCTAssertEqual(committed, "Hi")
        XCTAssertFalse(overlay.isEditing)
    }

    func testCommittedBubbleMatchesTheLiveFieldFrameInImageSpace() throws {
        let annotation = Annotation(
            kind: .text,
            points: [CGPoint(x: 120, y: 90)],
            color: .systemRed,
            fontSize: 48,
            text: "Hello"
        )
        let scale: CGFloat = 1
        let layoutOrigin = CGPoint(x: 37.5, y: 21)
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 400))
        let overlay = TextEditingOverlay()
        let anchor = CGPoint(
            x: layoutOrigin.x + annotation.points[0].x * scale,
            y: layoutOrigin.y + annotation.points[0].y * scale
        )
        let tail = annotation.textTailMetrics(scaledBy: scale)

        overlay.begin(
            at: anchor,
            in: host,
            text: annotation.text,
            font: annotation.textFont,
            textColor: .white,
            background: annotation.color,
            padding: annotation.textBubblePadding(scaledBy: scale),
            cornerRadius: annotation.textBubbleCornerRadius(scaledBy: scale),
            tailHalfBase: tail.halfBase,
            tailHeight: tail.height,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let background = try XCTUnwrap(
            host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView
        )
        let live = CGRect(
            x: (field.frame.minX - layoutOrigin.x) / scale,
            y: (field.frame.minY - layoutOrigin.y) / scale,
            width: field.frame.width / scale,
            height: field.frame.height / scale
        )
        let committed = annotation.textBubbleRect

        XCTAssertEqual(live.midX, committed.midX, accuracy: 0.5, "the centres agree")
        XCTAssertEqual(live.midY, committed.midY, accuracy: 0.5, "the centres agree")
        XCTAssertEqual(live.width, committed.width, accuracy: 1, "the widths agree within rounding")
        XCTAssertEqual(live.height, committed.height, accuracy: 1, "the heights agree within rounding")
        XCTAssertEqual(
            background.frame.height - field.frame.height,
            annotation.textTailMetrics(scaledBy: scale).height,
            accuracy: 0.0001,
            "the live tail matches the committed tail height"
        )
    }

    func testAnnotationsToDrawOmitsOnlyTheAnnotationBeingEdited() {
        let first = Annotation(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)])
        let editing = Annotation(kind: .text, points: [CGPoint(x: 20, y: 20)], text: "Hi")
        let last = Annotation(kind: .arrow, points: [CGPoint(x: 30, y: 30), CGPoint(x: 40, y: 40)])
        let all = [first, editing, last]

        XCTAssertEqual(
            CanvasView.annotationsToDraw(all, editingID: nil).map(\.id),
            [first.id, editing.id, last.id],
            "with nothing open every annotation draws"
        )
        XCTAssertEqual(
            CanvasView.annotationsToDraw(all, editingID: editing.id).map(\.id),
            [first.id, last.id],
            "only the annotation being edited is omitted, in the original order"
        )
        XCTAssertEqual(
            CanvasView.annotationsToDraw(all, editingID: UUID()).map(\.id),
            [first.id, editing.id, last.id],
            "an unknown editing id leaves the list untouched"
        )
        XCTAssertEqual(
            CanvasView.annotationsToDraw([], editingID: editing.id),
            [],
            "an empty list stays empty"
        )
    }

    func testSelectionChromeHidesForTheAnnotationBeingEdited() {
        let selected = UUID()

        XCTAssertFalse(
            CanvasView.selectionVisible(selectedID: selected, editingID: selected),
            "the edited annotation must not show stale selection chrome"
        )
        XCTAssertTrue(
            CanvasView.selectionVisible(selectedID: selected, editingID: nil),
            "normal selection stays visible"
        )
        XCTAssertTrue(
            CanvasView.selectionVisible(selectedID: selected, editingID: UUID()),
            "another annotation editing does not hide the selection"
        )
        XCTAssertFalse(
            CanvasView.selectionVisible(selectedID: nil, editingID: nil),
            "nothing selected draws no chrome"
        )
    }

    func testImagePointToViewPointFollowsTheLayout() {
        let imagePoint = CGPoint(x: 90, y: 70)

        XCTAssertEqual(
            CanvasView.viewPoint(
                forImagePoint: imagePoint,
                scale: 1,
                origin: CGPoint(x: 37.5, y: 21)
            ),
            CGPoint(x: 127.5, y: 91),
            "a 1:1 layout offsets the image point by the layout origin"
        )
        XCTAssertEqual(
            CanvasView.viewPoint(
                forImagePoint: imagePoint,
                scale: 0.5,
                origin: CGPoint(x: 10, y: 20)
            ),
            CGPoint(x: 55, y: 55),
            "a half-scale layout scales the image point before offsetting it"
        )
    }

    func testRepositioningTheLiveFieldMovesFramesAndKeepsText() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 700, height: 700),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let overlay = TextEditingOverlay()
        let largeFont = NSFont.systemFont(ofSize: 48)
        let largePadding = CGSize(width: 0.4 * 48, height: 0.25 * 48)
        overlay.begin(
            at: CGPoint(x: 120, y: 140),
            in: host,
            text: "Hello",
            font: largeFont,
            textColor: .white,
            background: .green,
            padding: largePadding,
            cornerRadius: 0.35 * 48,
            tailHalfBase: 0.22 * 48,
            tailHeight: 0.35 * 48,
            onCommit: { _ in },
            onCancel: {}
        )

        let field = try XCTUnwrap(host.subviews.first { $0 is NSTextField } as? NSTextField)
        let background = try XCTUnwrap(
            host.subviews.first { $0 is BubbleBackgroundView } as? BubbleBackgroundView
        )
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectedRange = NSRange(location: 2, length: 0)

        let smallFont = NSFont.systemFont(ofSize: 24)
        let smallPadding = CGSize(width: 0.4 * 24, height: 0.25 * 24)
        let newCentre = CGPoint(x: 250, y: 320)
        overlay.reposition(
            center: newCentre,
            font: smallFont,
            padding: smallPadding,
            cornerRadius: 0.35 * 24,
            tailHalfBase: 0.22 * 24,
            tailHeight: 0.35 * 24
        )

        let expected = TextEditingOverlay.fieldFrame(
            text: "Hello",
            font: smallFont,
            padding: smallPadding
        )
        XCTAssertEqual(field.frame.size, expected.size)
        XCTAssertEqual(field.frame.midX, newCentre.x, accuracy: 0.0001)
        XCTAssertEqual(field.frame.midY, newCentre.y, accuracy: 0.0001)
        XCTAssertEqual(background.frame.origin.x, field.frame.origin.x, accuracy: 0.0001)
        XCTAssertEqual(background.frame.origin.y, field.frame.origin.y, accuracy: 0.0001)
        XCTAssertEqual(background.frame.width, field.frame.width, accuracy: 0.0001)
        XCTAssertEqual(
            background.frame.height,
            field.frame.height + 0.35 * 24,
            accuracy: 0.0001,
            "the background follows the field and its new tail"
        )
        XCTAssertEqual(field.stringValue, "Hello", "repositioning never drops the in-progress text")
        XCTAssertEqual(field.font?.pointSize, 24)
        XCTAssertEqual(editor.font?.pointSize, 24, "the field editor adopts the new font")
        XCTAssertEqual(
            editor.selectedRange(),
            NSRange(location: 2, length: 0),
            "the caret and selection are preserved"
        )
        XCTAssertTrue(overlay.isEditing, "repositioning never commits or cancels")
    }

    func testLiveFieldAtSmallScaleMatchesTheCommittedBubbleSize() throws {
        let scale: CGFloat = 0.17
        let annotation = Annotation(
            kind: .text,
            points: [CGPoint(x: 60, y: 50)],
            fontSize: 48,
            text: "Hello"
        )
        let effectiveScale = max(annotation.fontSize * scale, 9) / annotation.fontSize
        let style = CanvasView.inlineTextStyle(for: annotation, scale: scale)

        XCTAssertEqual(style.font.pointSize, 9, accuracy: 0.0001, "the 9 pt floor still applies")
        XCTAssertEqual(
            style.padding,
            annotation.textBubblePadding(scaledBy: effectiveScale),
            "padding follows the clamped scale, not the raw one"
        )
        XCTAssertEqual(
            style.cornerRadius,
            annotation.textBubbleCornerRadius(scaledBy: effectiveScale),
            accuracy: 0.0001
        )
        let committedTail = annotation.textTailMetrics(scaledBy: effectiveScale)
        XCTAssertEqual(style.tailHalfBase, committedTail.halfBase, accuracy: 0.0001)
        XCTAssertEqual(style.tailHeight, committedTail.height, accuracy: 0.0001)

        let field = TextEditingOverlay.fieldFrame(
            text: annotation.text,
            font: style.font,
            padding: style.padding
        )
        let committed = annotation.textBubbleRect.size
        // The committed glyphs are measured at 48 pt while the live ones sit at
        // the 9 pt floor, so the width can differ by a few points of optical
        // rounding; the bubble padding around them is what parity pins.
        XCTAssertEqual(
            field.width,
            committed.width * effectiveScale,
            accuracy: 4,
            "the live field is the committed bubble at the clamped scale"
        )
        XCTAssertEqual(
            field.height,
            committed.height * effectiveScale,
            accuracy: 1,
            "the live field is the committed bubble at the clamped scale"
        )

        let liveGlyphs = (annotation.text as NSString).size(withAttributes: [.font: style.font])
        XCTAssertLessThanOrEqual(
            liveGlyphs.width,
            field.width - 2 * style.padding.width + 0.0001,
            "the enlarged glyphs stay inside the field"
        )
        XCTAssertLessThanOrEqual(
            liveGlyphs.height,
            field.height - 2 * style.padding.height + 0.0001,
            "the enlarged glyphs stay inside the field"
        )
    }

    func testCounterDiameterFollowsTheOptionAndSelection() throws {
        let state = try makeState()
        let counter = state.makeAnnotation(kind: .counter, at: CGPoint(x: 100, y: 100))
        XCTAssertEqual(counter.fontSize, 48)
        XCTAssertEqual(counter.counterBounds, CGRect(x: 100, y: 52, width: 48, height: 48))
        XCTAssertEqual(counter.counterFontSize, 26.4, accuracy: 0.001)

        state.add(counter)
        XCTAssertEqual(state.counterSize, 48)
        state.counterSize = 96

        let updated = try XCTUnwrap(state.annotations.first)
        XCTAssertEqual(updated.fontSize, 96)
        XCTAssertEqual(updated.counterBounds, CGRect(x: 100, y: 4, width: 96, height: 96))
        XCTAssertEqual(updated.counterFontSize, 52.8, accuracy: 0.001)
        XCTAssertTrue(updated.hitTest(CGPoint(x: 140, y: 40), tolerance: 0))

        XCTAssertEqual(
            state.makeAnnotation(kind: .counter, at: CGPoint(x: 10, y: 10)).fontSize,
            96,
            "new counters use the selected size"
        )
    }

    func testTextToolClickPlacesTextAndSwitchesToPointer() throws {
        let state = try makeState()
        state.tool = .text
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())

        XCTAssertEqual(state.tool, .pointer, "placing text switches the tool to Pointer")
        let text = try XCTUnwrap(state.annotations.last)
        XCTAssertEqual(state.annotations.count, 1)
        XCTAssertEqual(text.kind, .text)
        XCTAssertEqual(canvas.editingTextID, text.id, "the field stays open after the switch")
        XCTAssertTrue(state.isInlineTextEditing, "the gesture keeps editing")
        XCTAssertTrue(canvas.subviews.contains { $0 is NSTextField })
    }

    func testTextToolClickOnExistingTextReEditsAndSwitchesToPointer() throws {
        let state = try makeState()
        // The zero-location press maps to (100, 75); this bubble covers it.
        let text = Annotation(
            kind: .text,
            points: [CGPoint(x: 90, y: 70)],
            fontSize: 48,
            text: "Hi"
        )
        state.annotations = [text]
        state.tool = .text
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())

        XCTAssertEqual(state.tool, .pointer, "a Text-tool re-edit switches to Pointer")
        XCTAssertEqual(state.annotations.count, 1, "no second annotation is stacked")
        XCTAssertEqual(canvas.editingTextID, text.id, "the existing text is re-opened")
        XCTAssertTrue(state.isInlineTextEditing)
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(field.stringValue, "Hi")
    }

    func testPointerToolClickStillDoesNotCreateText() throws {
        let state = try makeState()
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())

        XCTAssertEqual(state.tool, .pointer, "pointer behaviour is unchanged")
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertNil(canvas.editingTextID)
    }

    func testLiveTextFieldReanchorsOnCanvasResizeAndSkipsTheRepeatPass() throws {
        let state = try makeState(width: 200, height: 150)
        let canvas = CanvasView(state: state)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        state.tool = .text

        // The press lands at the canvas centre, so the text anchor is the
        // image point (100, 75) under the 1:1 fit.
        canvas.mouseDown(
            with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: 200, y: 150))
        )

        let annotation = try XCTUnwrap(state.annotations.first)
        XCTAssertEqual(annotation.kind, .text)
        XCTAssertTrue(state.isInlineTextEditing, "the text tool leaves its field open")
        let imagePoint = try XCTUnwrap(annotation.points.first)
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)

        let initialScale = state.fitScale(
            for: canvas.bounds.size,
            backingScale: canvas.window?.backingScaleFactor ?? 1
        )
        XCTAssertEqual(initialScale, 1, accuracy: 0.0001, "the initial fit is 1:1")
        let initialOrigin = CGPoint(
            x: (canvas.bounds.width - state.imageSize.width * initialScale) / 2,
            y: (canvas.bounds.height - state.imageSize.height * initialScale) / 2
        )
        let initialCentre = CanvasView.viewPoint(
            forImagePoint: imagePoint,
            scale: initialScale,
            origin: initialOrigin
        )
        XCTAssertEqual(field.frame.midX, initialCentre.x, accuracy: 0.0001)
        XCTAssertEqual(field.frame.midY, initialCentre.y, accuracy: 0.0001)
        let initialWidth = field.frame.width

        // Halving the canvas halves the fit. The live field must follow the
        // image point under the new layout and scale its size with it.
        canvas.setFrameSize(CGSize(width: 100, height: 75))
        let newScale = state.fitScale(
            for: canvas.bounds.size,
            backingScale: canvas.window?.backingScaleFactor ?? 1
        )
        XCTAssertEqual(newScale, 0.5, accuracy: 0.0001)
        let newOrigin = CGPoint(
            x: (canvas.bounds.width - state.imageSize.width * newScale) / 2,
            y: (canvas.bounds.height - state.imageSize.height * newScale) / 2
        )
        let newCentre = CanvasView.viewPoint(
            forImagePoint: imagePoint,
            scale: newScale,
            origin: newOrigin
        )
        XCTAssertEqual(field.frame.midX, newCentre.x, accuracy: 0.0001)
        XCTAssertEqual(field.frame.midY, newCentre.y, accuracy: 0.0001)
        let style = CanvasView.inlineTextStyle(for: annotation, scale: newScale)
        let expectedSize = TextEditingOverlay.fieldFrame(
            text: field.stringValue,
            font: style.font,
            padding: style.padding
        ).size
        XCTAssertEqual(field.frame.width, expectedSize.width, accuracy: 0.0001)
        XCTAssertEqual(field.frame.height, expectedSize.height, accuracy: 0.0001)
        XCTAssertLessThan(field.frame.width, initialWidth, "the bubble shrinks with the fit")

        // A second pass at the same size changes nothing: the stored anchor
        // guard skips it, so even a field frame out of step with that anchor
        // stays put instead of being corrected.
        field.frame = field.frame.offsetBy(dx: 25, dy: 10)
        let nudged = field.frame
        canvas.setFrameSize(CGSize(width: 100, height: 75))
        XCTAssertEqual(field.frame, nudged, "an unchanged layout does not reposition again")
    }

    func testRulerLabelRoundsImagePixelsAndIgnoresTheViewScale() throws {
        let state = try makeState(width: 800, height: 400)
        let ruler = Annotation(
            kind: .ruler,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 210.4, y: 10)],
            lineWidth: 2
        )

        // A half-size fitted view must not change the image-pixel label.
        XCTAssertEqual(
            state.fitScale(for: CGSize(width: 400, height: 200)),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(ruler.rulerLength, 200.4, accuracy: 0.001)
        XCTAssertEqual(ruler.rulerLabel, "200 px")
        XCTAssertEqual(ruler.handlePoints.count, 2)
    }

    func testRulerLabelSitsBesideTheLineAndStaysUpright() {
        let labelSize = CGSize(width: 40, height: 12)

        let horizontal = Annotation(
            kind: .ruler,
            points: [CGPoint(x: 10, y: 50), CGPoint(x: 110, y: 50)],
            lineWidth: 4
        )
        let horizontalOrigin = horizontal.rulerLabelOrigin(labelSize: labelSize)
        XCTAssertEqual(horizontalOrigin?.x, 40)
        XCTAssertLessThanOrEqual(horizontalOrigin!.y + labelSize.height, 50, "label sits above")

        let vertical = Annotation(
            kind: .ruler,
            points: [CGPoint(x: 50, y: 10), CGPoint(x: 50, y: 110)],
            lineWidth: 4
        )
        let verticalOrigin = vertical.rulerLabelOrigin(labelSize: labelSize)
        XCTAssertEqual(verticalOrigin?.y, 54, "label is vertically centred on the line")
        XCTAssertGreaterThan(verticalOrigin!.x, 50, "label sits to the right, not across the line")
    }

    func testRectToolsUseTheSquareConstraint() {
        for kind in [AnnotationKind.rectangle, .blur, .erase, .spotlight, .zoom] {
            XCTAssertTrue(Annotation(kind: kind).usesSquareConstraint, "\(kind)")
        }
        for kind in [AnnotationKind.line, .arrow, .ruler, .magnifier] {
            XCTAssertFalse(Annotation(kind: kind).usesSquareConstraint, "\(kind)")
        }
    }

    func testTextHitRoutingFindsOnlyTheTopmostText() throws {
        let state = try makeState()
        let back = Annotation(
            kind: .text,
            points: [CGPoint(x: 10, y: 10)],
            fontSize: 24,
            text: "Back"
        )
        let shape = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 80, y: 40)],
            color: .red,
            lineWidth: 4
        )
        let front = Annotation(
            kind: .text,
            points: [CGPoint(x: 10, y: 10)],
            fontSize: 24,
            text: "Front"
        )
        state.annotations = [back, shape, front]

        XCTAssertEqual(state.textAnnotation(at: CGPoint(x: 12, y: 14), tolerance: 2)?.id, front.id)

        state.annotations = [shape]
        XCTAssertNil(state.textAnnotation(at: CGPoint(x: 40, y: 20), tolerance: 2))
        XCTAssertNil(state.textAnnotation(at: CGPoint(x: 200, y: 200), tolerance: 2))
    }

    func testCounterRendersAtItsStoredDiameter() throws {
        let state = try makeState(width: 160, height: 160)
        state.annotations = [Annotation(
            kind: .counter,
            points: [CGPoint(x: 40, y: 120)],
            color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            fontSize: 80,
            number: 1
        )]

        let image = state.render()

        // The 80 px badge spans x 40..120 and y 40..120 above the anchor.
        XCTAssertTrue(isRed(pixel(image, x: 50, y: 60)), "80 px badge reaches x=40")
        XCTAssertGreaterThan(pixel(image, x: 140, y: 140).r, 245, "outside the badge stays white")
    }

    func testCounterRendersAsAPinAnchoredAtTheClickPoint() throws {
        let anchor = CGPoint(x: 50, y: 50)
        let counter = Annotation(
            kind: .counter,
            points: [anchor],
            color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            fontSize: 48,
            number: 1
        )
        let state = try makeState(width: 120, height: 80)

        // Draw the annotation layer on its own transparent context so empty
        // parts of the bounds stay distinguishable from the badge fill.
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 120,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 120, height: 80))
        context.saveGState()
        context.translateBy(x: 0, y: 80)
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw([counter], in: context, image: state.image)
        context.restoreGState()
        let layer = try XCTUnwrap(context.makeImage())

        XCTAssertTrue(isRed(pixel(layer, x: 58, y: 30)), "badge circle is filled")
        XCTAssertTrue(isRed(pixel(layer, x: 54, y: 46)), "the tail is filled too")
        XCTAssertEqual(pixel(layer, x: 54, y: 6).a, 0, "the empty corner stays transparent")
        XCTAssertEqual(pixel(layer, x: 30, y: 30).a, 0, "outside the pin stays transparent")

        // The white numeral sits inside the circle: some pixel there is white.
        var numeralPixelFound = false
        for x in 60..<88 {
            for y in 10..<42 {
                let sample = pixel(layer, x: x, y: y)
                if sample.r > 240, sample.g > 240, sample.b > 240, sample.a == 255 {
                    numeralPixelFound = true
                }
            }
        }
        XCTAssertTrue(numeralPixelFound, "the numeral is drawn white inside the circle")
    }

    func testExportRendererDrawsThePinWithoutSelectionChrome() throws {
        let anchor = CGPoint(x: 50, y: 50)
        let counter = Annotation(
            kind: .counter,
            points: [anchor],
            color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            fontSize: 48,
            number: 1
        )
        let state = try makeState(width: 120, height: 80)

        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 120,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 120, height: 80))
        context.saveGState()
        context.translateBy(x: 0, y: 80)
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw([counter], in: context, image: state.image)
        context.restoreGState()
        let layer = try XCTUnwrap(context.makeImage())

        // Export leaves selection chrome behind: the pin is the only thing in
        // the layer. The 9 pt anchor marker is centred on the anchor, so its
        // rect is x/y 45.5...54.5. The probe 3 px left of the anchor sits
        // inside that rect but outside the pin, which only covers x >= 50 and
        // y <= 50; it is on the marker's vertical centre line, so the rounded
        // corner does not exclude it.
        XCTAssertEqual(
            pixel(layer, x: Int(anchor.x) - 3, y: Int(anchor.y)).a,
            0,
            "the export must not draw the white anchor marker"
        )
        XCTAssertTrue(
            isRed(pixel(layer, x: Int(anchor.x) + 2, y: Int(anchor.y) - 2)),
            "the pin still renders in the annotation colour at its tail"
        )
    }

    func testCounterDragKeepsBadgeGeometry() {
        let counter = Annotation(
            kind: .counter,
            points: [CGPoint(x: 50, y: 50)],
            number: 7
        )
        let moved = counter.moved(by: CGSize(width: 15, height: -10))
        XCTAssertEqual(moved.points, [CGPoint(x: 65, y: 40)])
        XCTAssertEqual(moved.number, 7)
        XCTAssertEqual(moved.counterAnchor, CGPoint(x: 65, y: 40))
        XCTAssertEqual(moved.counterBounds.origin, CGPoint(x: 65, y: -8))
        XCTAssertEqual(moved.counterTail, [
            CGPoint(x: 65, y: 40),
            CGPoint(x: 65, y: 16),
            CGPoint(x: 89, y: 40),
        ])
        XCTAssertEqual(
            moved.counterBounds.offsetBy(dx: -15, dy: 10),
            counter.counterBounds,
            "every part of the pin moves by the same delta"
        )
    }

    func testMagnifierToolPlacesA160PointSourceWithATwoTimesTarget() throws {
        let state = try makeState(width: 800, height: 600)
        XCTAssertEqual(EditorTool.magnifier.annotationKind, .magnifier)

        let magnifier = state.makeAnnotation(kind: .magnifier, at: CGPoint(x: 200, y: 300))
        XCTAssertEqual(magnifier.kind, .magnifier)
        XCTAssertTrue(magnifier.points.isEmpty, "the two-circle magnifier has no legacy points")

        let geometry = try XCTUnwrap(magnifier.magnifierGeometry)
        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 200, y: 300))
        XCTAssertEqual(geometry.sourceRadius, 80, "the source diameter is 160 px")
        XCTAssertEqual(geometry.targetRadius, 160, "the target is 2x the source")
        XCTAssertEqual(geometry.targetCenter, CGPoint(x: 464, y: 300))
        XCTAssertEqual(magnifier.magnificationFactor, 2, accuracy: 0.0001)

        XCTAssertEqual(
            magnifier.magnifierSourceRect,
            CGRect(x: 120, y: 220, width: 160, height: 160)
        )
        XCTAssertEqual(
            magnifier.magnifierTargetRect,
            CGRect(x: 304, y: 140, width: 320, height: 320)
        )
        XCTAssertEqual(
            magnifier.bounds,
            magnifier.magnifierSourceRect.union(magnifier.magnifierTargetRect)
        )
        XCTAssertEqual(magnifier.handlePoints.count, 16, "8 handles per circle")
        XCTAssertFalse(
            magnifier.usesSquareConstraint,
            "a magnifier circle is always square; Shift is irrelevant"
        )
    }

    func testMagnifierDefaultGeometryDerivesTheTargetFromTheRadii() {
        let geometry = Annotation.defaultMagnifierGeometry(
            sourceCenter: CGPoint(x: 200, y: 150)
        )

        XCTAssertEqual(geometry.sourceRadius, 80, accuracy: 0.0001)
        XCTAssertEqual(geometry.targetRadius, 160, accuracy: 0.0001)
        XCTAssertEqual(geometry.targetCenter.y, 150, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.targetCenter.x,
            200 + 80 + Annotation.defaultMagnifierGap + 160,
            accuracy: 0.0001,
            "the target starts to the right of the source, separated by the gap"
        )

        let annotation = Annotation(kind: .magnifier, magnifierGeometry: geometry)
        XCTAssertEqual(annotation.magnificationFactor, 2, accuracy: 0.0001)
        XCTAssertEqual(
            annotation.bounds,
            CGRect(x: 120, y: -10, width: 504, height: 320)
        )

        // A tiny or non-positive factor still magnifies a little.
        let tiny = Annotation.defaultMagnifierGeometry(
            sourceCenter: .zero,
            sourceDiameter: 0,
            factor: 0
        )
        XCTAssertEqual(tiny.sourceRadius, Annotation.minimumMagnifierRadius)
        XCTAssertEqual(
            tiny.targetRadius,
            Annotation.minimumMagnifierRadius * 0.1,
            accuracy: 0.0001
        )
    }

    func testMagnifierGeometryClampsTheTargetInsideTheImage() {
        let geometry = Annotation.defaultMagnifierGeometry(
            sourceCenter: CGPoint(x: 10, y: 10),
            imageSize: CGSize(width: 300, height: 300)
        )

        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 10, y: 10))
        XCTAssertEqual(geometry.targetRadius, 160, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.targetCenter,
            CGPoint(x: 160, y: 160),
            "the target centre is pulled inside the image where it fits"
        )

        // A roomy image leaves the derived x untouched; y still keeps the
        // target circle inside the top edge.
        let roomy = Annotation.defaultMagnifierGeometry(
            sourceCenter: CGPoint(x: 10, y: 10),
            imageSize: CGSize(width: 1000, height: 1000)
        )
        XCTAssertEqual(roomy.targetCenter, CGPoint(x: 274, y: 160))
    }

    func testMagnifierHitTestingCoversBothCirclesAndTheConnector() {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        XCTAssertEqual(
            magnifier.magnifierConnectorEndpoints?.start,
            CGPoint(x: 140, y: 100)
        )
        XCTAssertEqual(
            magnifier.magnifierConnectorEndpoints?.end,
            CGPoint(x: 220, y: 100)
        )

        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 100, y: 100), tolerance: 0), "source centre")
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 100, y: 60), tolerance: 0), "source edge")
        XCTAssertFalse(magnifier.hitTest(CGPoint(x: 100, y: 58), tolerance: 0))
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 300, y: 100), tolerance: 0), "target centre")
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 300, y: 20), tolerance: 0), "target edge")
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 180, y: 100), tolerance: 0), "connector")
        XCTAssertTrue(
            magnifier.hitTest(CGPoint(x: 180, y: 101), tolerance: 0),
            "the connector is 3 px wide"
        )
        XCTAssertFalse(magnifier.hitTest(CGPoint(x: 180, y: 103), tolerance: 0))
        XCTAssertFalse(magnifier.hitTest(CGPoint(x: 10, y: 10), tolerance: 0))

        // Tolerance expands both the rings and the connector.
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 180, y: 105), tolerance: 4))
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 100, y: 55), tolerance: 5))
        XCTAssertFalse(magnifier.hitTest(CGPoint(x: 100, y: 54), tolerance: 5))
    }

    func testMagnifierMovesBothCirclesOrOneAtATime() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        let moved = magnifier.moved(by: CGSize(width: 10, height: 20))
        XCTAssertEqual(moved.magnifierGeometry?.sourceCenter, CGPoint(x: 110, y: 120))
        XCTAssertEqual(moved.magnifierGeometry?.targetCenter, CGPoint(x: 310, y: 120))
        XCTAssertEqual(moved.magnifierGeometry?.sourceRadius, 40)
        XCTAssertEqual(moved.magnifierGeometry?.targetRadius, 80)

        let sourceMoved = magnifier.movedMagnifierSource(by: CGSize(width: -5, height: 0))
        XCTAssertEqual(sourceMoved.magnifierGeometry?.sourceCenter, CGPoint(x: 95, y: 100))
        XCTAssertEqual(sourceMoved.magnifierGeometry?.targetCenter, CGPoint(x: 300, y: 100))

        let targetMoved = magnifier.movedMagnifierTarget(by: CGSize(width: 0, height: 10))
        XCTAssertEqual(targetMoved.magnifierGeometry?.sourceCenter, CGPoint(x: 100, y: 100))
        XCTAssertEqual(targetMoved.magnifierGeometry?.targetCenter, CGPoint(x: 300, y: 110))
    }

    func testMagnifierResizingEachCircleLeavesTheOtherAlone() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        // Handle 4 is the source circle's bottom-right corner; its opposite
        // (0) is fixed at (60, 60). A corner drag uses the square side, not
        // the diagonal.
        let sourceResized = magnifier.resized(handleIndex: 4, to: CGPoint(x: 180, y: 180))
        let sourceGeometry = try XCTUnwrap(sourceResized.magnifierGeometry)
        XCTAssertEqual(sourceGeometry.sourceCenter.x, 120, accuracy: 0.0001)
        XCTAssertEqual(sourceGeometry.sourceCenter.y, 120, accuracy: 0.0001)
        XCTAssertEqual(sourceGeometry.sourceRadius, 60, accuracy: 0.0001)
        XCTAssertEqual(
            sourceGeometry.targetCenter,
            geometry.targetCenter,
            "resizing the source never resizes the target"
        )
        XCTAssertEqual(sourceGeometry.targetRadius, geometry.targetRadius)

        // Handle 12 is the target circle's bottom-right corner; its opposite
        // (8) is fixed at (220, 20).
        let targetResized = magnifier.resized(handleIndex: 12, to: CGPoint(x: 400, y: 200))
        let targetGeometry = try XCTUnwrap(targetResized.magnifierGeometry)
        XCTAssertEqual(targetGeometry.targetCenter.x, 310, accuracy: 0.0001)
        XCTAssertEqual(targetGeometry.targetCenter.y, 110, accuracy: 0.0001)
        XCTAssertEqual(targetGeometry.targetRadius, 90, accuracy: 0.0001)
        XCTAssertEqual(targetGeometry.sourceCenter, geometry.sourceCenter)
        XCTAssertEqual(
            targetGeometry.sourceRadius,
            geometry.sourceRadius,
            "resizing the target never resizes the source"
        )

        // Collapsing a circle clamps the radius at the documented minimum.
        let collapsed = magnifier.resized(handleIndex: 0, to: CGPoint(x: 140, y: 140))
        XCTAssertEqual(
            try XCTUnwrap(collapsed.magnifierGeometry).sourceRadius,
            Annotation.minimumMagnifierRadius,
            accuracy: 0.0001
        )
    }

    func testMagnifierCornerResizeAtRestLeavesTheCircleUnchanged() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        for index in [0, 2, 4, 6] {
            let handle = magnifier.handlePoints[index]
            let resized = try XCTUnwrap(
                magnifier.resized(handleIndex: index, to: handle).magnifierGeometry
            )
            XCTAssertEqual(
                resized.sourceCenter,
                geometry.sourceCenter,
                "source corner \(index) does not jump"
            )
            XCTAssertEqual(resized.sourceRadius, geometry.sourceRadius, accuracy: 0.0001)
            XCTAssertEqual(resized.targetCenter, geometry.targetCenter)
            XCTAssertEqual(resized.targetRadius, geometry.targetRadius)
        }

        for index in [8, 10, 12, 14] {
            let handle = magnifier.handlePoints[index]
            let resized = try XCTUnwrap(
                magnifier.resized(handleIndex: index, to: handle).magnifierGeometry
            )
            XCTAssertEqual(
                resized.targetCenter,
                geometry.targetCenter,
                "target corner \(index) does not jump"
            )
            XCTAssertEqual(resized.targetRadius, geometry.targetRadius, accuracy: 0.0001)
            XCTAssertEqual(resized.sourceCenter, geometry.sourceCenter)
            XCTAssertEqual(resized.sourceRadius, geometry.sourceRadius)
        }
    }

    func testMagnifierEdgeResizeAtRestLeavesTheCircleUnchanged() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        for index in [1, 3, 5, 7] {
            let handle = magnifier.handlePoints[index]
            let resized = try XCTUnwrap(
                magnifier.resized(handleIndex: index, to: handle).magnifierGeometry
            )
            XCTAssertEqual(
                resized.sourceCenter,
                geometry.sourceCenter,
                "source edge \(index) does not move the centre"
            )
            XCTAssertEqual(resized.sourceRadius, geometry.sourceRadius, accuracy: 0.0001)
            XCTAssertEqual(resized.targetCenter, geometry.targetCenter)
            XCTAssertEqual(resized.targetRadius, geometry.targetRadius)
        }

        for index in [9, 11, 13, 15] {
            let handle = magnifier.handlePoints[index]
            let resized = try XCTUnwrap(
                magnifier.resized(handleIndex: index, to: handle).magnifierGeometry
            )
            XCTAssertEqual(
                resized.targetCenter,
                geometry.targetCenter,
                "target edge \(index) does not move the centre"
            )
            XCTAssertEqual(resized.targetRadius, geometry.targetRadius, accuracy: 0.0001)
            XCTAssertEqual(resized.sourceCenter, geometry.sourceCenter)
            XCTAssertEqual(resized.sourceRadius, geometry.sourceRadius)
        }
    }

    func testMagnifierCornerResizeUsesTheSquareSide() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        // Handle 0 sits at (60, 60); its opposite corner (4) is fixed at
        // (140, 140). Dragging out to (40, 40) gives a side of 100, so the
        // radius is 50 and the centre sits 50 back from the fixed corner.
        let outward = try XCTUnwrap(
            magnifier.resized(handleIndex: 0, to: CGPoint(x: 40, y: 40)).magnifierGeometry
        )
        XCTAssertEqual(outward.sourceRadius, 50, accuracy: 0.0001)
        XCTAssertEqual(outward.sourceCenter, CGPoint(x: 90, y: 90))

        // A non-square drag takes the larger axis as the side.
        let stretched = try XCTUnwrap(
            magnifier.resized(handleIndex: 4, to: CGPoint(x: 200, y: 180)).magnifierGeometry
        )
        XCTAssertEqual(stretched.sourceRadius, 70, accuracy: 0.0001)
        XCTAssertEqual(stretched.sourceCenter, CGPoint(x: 130, y: 130))

        // Dragging past the fixed corner flips the centre to the other side.
        let flipped = try XCTUnwrap(
            magnifier.resized(handleIndex: 0, to: CGPoint(x: 200, y: 200)).magnifierGeometry
        )
        XCTAssertEqual(flipped.sourceRadius, 30, accuracy: 0.0001)
        XCTAssertEqual(flipped.sourceCenter, CGPoint(x: 170, y: 170))
    }

    func testMagnifierCornerResizeAtMinimumRadiusKeepsTheFixedCornerOnTheBounds() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        // Handle 0 dragged onto the fixed corner (4 at (140, 140)) clamps to
        // the minimum radius. The centre stays one clamped radius back, so the
        // fixed corner is still on the circle's bounding box.
        let collapsed = try XCTUnwrap(
            magnifier.resized(handleIndex: 0, to: CGPoint(x: 140, y: 140)).magnifierGeometry
        )
        XCTAssertEqual(
            collapsed.sourceRadius,
            Annotation.minimumMagnifierRadius,
            accuracy: 0.0001
        )
        XCTAssertEqual(collapsed.sourceCenter, CGPoint(x: 136, y: 136))
        XCTAssertEqual(
            abs(collapsed.sourceCenter.x - 140),
            collapsed.sourceRadius,
            accuracy: 0.0001,
            "the fixed corner stays on the bounding box horizontally"
        )
        XCTAssertEqual(
            abs(collapsed.sourceCenter.y - 140),
            collapsed.sourceRadius,
            accuracy: 0.0001,
            "the fixed corner stays on the bounding box vertically"
        )
    }

    func testMagnifierEdgeResizeKeepsTheFixedEdgeMidpoint() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        // Handle 5 is the source's bottom edge midpoint at (100, 140); its
        // opposite (1) is fixed at (100, 60). The distance is the diameter.
        let resized = try XCTUnwrap(
            magnifier.resized(handleIndex: 5, to: CGPoint(x: 100, y: 220)).magnifierGeometry
        )
        XCTAssertEqual(resized.sourceRadius, 80, accuracy: 0.0001)
        XCTAssertEqual(resized.sourceCenter, CGPoint(x: 100, y: 140))
        XCTAssertEqual(resized.targetCenter, geometry.targetCenter)
        XCTAssertEqual(resized.targetRadius, geometry.targetRadius)
    }

    func testMagnifierOverlappingCirclesHaveNoConnector() {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 150, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)

        XCTAssertNil(magnifier.magnifierConnectorEndpoints)
        XCTAssertNil(Annotation.magnifierConnectorEndpoints(for: geometry))

        // Both circles still hit-test normally without a connector.
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 100, y: 100), tolerance: 0))
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 150, y: 100), tolerance: 0))
        XCTAssertTrue(magnifier.hitTest(CGPoint(x: 100, y: 55), tolerance: 0))
        XCTAssertFalse(magnifier.hitTest(CGPoint(x: 100, y: 30), tolerance: 0))

        // Touching circles have no connector either.
        let touching = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 180, y: 100),
            targetRadius: 40
        )
        XCTAssertNil(Annotation.magnifierConnectorEndpoints(for: touching))

        // A small gap brings the connector back.
        let apart = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 190, y: 100),
            targetRadius: 40
        )
        XCTAssertEqual(
            Annotation.magnifierConnectorEndpoints(for: apart)?.start,
            CGPoint(x: 140, y: 100)
        )
        XCTAssertEqual(
            Annotation.magnifierConnectorEndpoints(for: apart)?.end,
            CGPoint(x: 150, y: 100)
        )
    }

    func testMagnifierFactorFollowsTheSelectedGeometry() throws {
        let state = try makeState(width: 800, height: 600)
        XCTAssertEqual(
            state.magnifierFactor,
            Annotation.defaultMagnifierFactor,
            accuracy: 0.0001,
            "no selection falls back to the default factor"
        )

        let rectangle = makeRectangle(x: 10)
        state.annotations = [rectangle]
        state.selectedAnnotationID = rectangle.id
        XCTAssertEqual(
            state.magnifierFactor,
            Annotation.defaultMagnifierFactor,
            accuracy: 0.0001
        )

        let magnifier = state.makeAnnotation(kind: .magnifier, at: CGPoint(x: 200, y: 300))
        state.add(magnifier)
        XCTAssertEqual(state.magnifierFactor, 2, accuracy: 0.0001)

        var tripled = magnifier
        tripled.magnifierGeometry = Annotation.defaultMagnifierGeometry(
            sourceCenter: CGPoint(x: 200, y: 300),
            factor: 3,
            imageSize: state.imageSize
        )
        state.update(tripled)
        XCTAssertEqual(state.magnifierFactor, 3, accuracy: 0.0001)

        // A magnifier without geometry also falls back.
        var legacy = magnifier
        legacy.magnifierGeometry = nil
        state.update(legacy)
        XCTAssertEqual(
            state.magnifierFactor,
            Annotation.defaultMagnifierFactor,
            accuracy: 0.0001
        )
    }

    func testSelectingAMagnifierLeavesTheZoomFactorAlone() throws {
        let state = try makeState(width: 800, height: 600)
        state.zoomFactor = 2.5

        var magnifier = state.makeAnnotation(kind: .magnifier, at: CGPoint(x: 200, y: 300))
        var geometry = try XCTUnwrap(magnifier.magnifierGeometry)
        geometry.targetRadius = geometry.sourceRadius * 3
        magnifier.magnifierGeometry = geometry
        state.add(magnifier)

        XCTAssertEqual(
            state.zoomFactor,
            2.5,
            "selecting a magnifier no longer writes its factor into the zoom option"
        )
        XCTAssertEqual(state.magnifierFactor, 3, accuracy: 0.0001)

        state.zoomFactor = 4
        XCTAssertEqual(
            state.annotations.first?.magnifierGeometry,
            geometry,
            "changing the zoom option leaves the magnifier geometry alone"
        )
    }

    func testMagnifierOptionReadoutIsDerivedAndIgnoresTheZoomFactor() throws {
        let state = try makeState(width: 800, height: 600)
        var magnifier = state.makeAnnotation(kind: .magnifier, at: CGPoint(x: 200, y: 300))
        var geometry = try XCTUnwrap(magnifier.magnifierGeometry)
        geometry.targetRadius = geometry.sourceRadius * 2.5
        magnifier.magnifierGeometry = geometry
        state.add(magnifier)

        XCTAssertEqual(state.magnifierFactor, 2.5, accuracy: 0.0001)
        XCTAssertEqual(EditorView.magnifierFactorLabel(state.magnifierFactor), "2.5×")

        state.zoomFactor = 3.5
        XCTAssertEqual(
            state.magnifierFactor,
            2.5,
            accuracy: 0.0001,
            "the magnifier readout is derived from its circles, not the zoom slider"
        )
        XCTAssertEqual(EditorView.magnifierFactorLabel(state.magnifierFactor), "2.5×")
    }

    func testMagnifierDestinationRectMapsTheSourceOntoTheTarget() {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 50, y: 50),
            sourceRadius: 25,
            targetCenter: CGPoint(x: 150, y: 50),
            targetRadius: 50
        )

        XCTAssertEqual(
            AnnotationRenderer.magnifierDestinationRect(
                imageSize: CGSize(width: 100, height: 100),
                geometry: geometry
            ),
            CGRect(x: 50, y: -50, width: 200, height: 200)
        )
    }

    func testMagnifierTinyDragFallsBackByTheShortestSide() {
        XCTAssertTrue(CanvasView.shouldUseDefaultMagnifierRect(
            for: CGRect(x: 0, y: 0, width: 200, height: 2)
        ))
        XCTAssertTrue(CanvasView.shouldUseDefaultMagnifierRect(
            for: CGRect(x: 0, y: 0, width: 2, height: 200)
        ))
        XCTAssertTrue(CanvasView.shouldUseDefaultMagnifierRect(
            for: CGRect(x: 0, y: 0, width: 3.9, height: 200)
        ))
        XCTAssertFalse(CanvasView.shouldUseDefaultMagnifierRect(
            for: CGRect(x: 0, y: 0, width: 4, height: 200)
        ))
        XCTAssertFalse(CanvasView.shouldUseDefaultMagnifierRect(
            for: CGRect(x: 0, y: 0, width: 160, height: 160)
        ))
    }

    func testMagnifierDragPlacementFollowsTheDragRectAndRecordsOneUndoStep() throws {
        let state = try makeState(width: 800, height: 600)
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        // With zero bounds the fit maps the event origin to the image centre
        // and a screen-down drag needs a negative window y, so this covers
        // image (400, 300) to (440, 320).
        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 40, y: -20)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        let annotation = try XCTUnwrap(state.annotations.first)
        XCTAssertEqual(annotation.kind, .magnifier)
        let geometry = try XCTUnwrap(annotation.magnifierGeometry)
        XCTAssertEqual(
            geometry.sourceCenter,
            CGPoint(x: 420, y: 310),
            "the source is centred on the drag rect"
        )
        XCTAssertEqual(geometry.sourceRadius, 10, accuracy: 0.0001, "the source radius is the shortest side / 2")
        XCTAssertEqual(geometry.targetRadius, 20, accuracy: 0.0001, "the target stays at 2x")
        XCTAssertEqual(annotation.magnificationFactor, 2, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.targetCenter,
            Annotation.defaultMagnifierGeometry(
                sourceCenter: CGPoint(x: 420, y: 310),
                sourceDiameter: 20,
                imageSize: state.imageSize
            ).targetCenter,
            "the target is auto-placed and clamped inside the image"
        )

        XCTAssertEqual(state.annotations.count, 1)
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty, "the whole placement is one undo step")
        XCTAssertFalse(state.canUndo)
    }

    func testMagnifierClickAndTinyDragFallBackToTheDefaultSource() throws {
        for drag in [CGPoint.zero, CGPoint(x: 2, y: 1)] {
            let state = try makeState(width: 800, height: 600)
            state.tool = .magnifier
            let canvas = CanvasView(state: state)

            canvas.mouseDown(with: try makeMouseDownEvent())
            if drag != .zero {
                canvas.mouseDragged(with: try makeMouseDraggedEvent(location: drag))
            }
            canvas.mouseUp(with: try makeMouseUpEvent())

            let geometry = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
            XCTAssertEqual(
                geometry.sourceCenter,
                CGPoint(x: 400, y: 300),
                "the fallback source is centred on the press point"
            )
            XCTAssertEqual(geometry.sourceRadius, 80, "the fallback source is 160 px wide")
            XCTAssertEqual(geometry.targetRadius, 160, "the fallback target stays at 2x")
        }
    }

    func testMagnifierDragPlacementSwitchesToPointerAndHidesThePreview() throws {
        let state = try makeState(width: 800, height: 600)
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        // Zero bounds map the event origin to image (400, 300); the drag then
        // places the lens off-centre like a real placement.
        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 40, y: -20)))
        XCTAssertTrue(canvas.isMagnifierPreviewActive, "the live loupe follows the drag")
        canvas.mouseUp(with: try makeMouseUpEvent())

        XCTAssertEqual(state.tool, .pointer, "placing a magnifier hands over to the pointer tool")
        XCTAssertEqual(state.annotations.count, 1)
        XCTAssertEqual(state.selectedAnnotationID, state.annotations.first?.id)
        XCTAssertFalse(
            canvas.isMagnifierPreviewActive,
            "the live two-circle preview must disappear once the lens is placed"
        )
    }

    func testMagnifierClickAndTinyDragAlsoSwitchToPointer() throws {
        for drag in [CGPoint.zero, CGPoint(x: 2, y: 1)] {
            let state = try makeState(width: 800, height: 600)
            state.tool = .magnifier
            let canvas = CanvasView(state: state)

            canvas.mouseDown(with: try makeMouseDownEvent())
            if drag != .zero {
                canvas.mouseDragged(with: try makeMouseDraggedEvent(location: drag))
            }
            canvas.mouseUp(with: try makeMouseUpEvent())

            XCTAssertEqual(state.tool, .pointer, "a click or tiny drag still places a magnifier")
            XCTAssertEqual(state.annotations.count, 1)
            XCTAssertEqual(state.selectedAnnotationID, state.annotations.first?.id)
        }
    }

    func testSecondClickAfterMagnifierPlacementDoesNotAddAnotherMagnifier() throws {
        let state = try makeState(width: 800, height: 600)
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseUp(with: try makeMouseUpEvent())
        XCTAssertEqual(state.tool, .pointer)
        XCTAssertEqual(state.annotations.count, 1)

        // Image (40, 40) maps to this window point under the zero-bounds fit,
        // far from the lens placed at the image centre.
        canvas.mouseDown(with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: -360, y: 260)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        XCTAssertEqual(
            state.annotations.count,
            1,
            "a second click after placement must not add another magnifier"
        )
    }

    func testPointerCanMoveTheMagnifierPlacedByTheMagnifierTool() throws {
        let state = try makeState(width: 800, height: 600)
        state.tool = .magnifier
        let canvas = CanvasView(state: state)

        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseUp(with: try makeMouseUpEvent())
        let placed = try XCTUnwrap(state.annotations.first)
        let geometry = try XCTUnwrap(placed.magnifierGeometry)

        // The pointer tool now owns the canvas; press the source centre at the
        // event origin and drag it 10 image px right.
        canvas.mouseDown(with: try makeMouseDownEvent())
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 10, y: 0)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        XCTAssertEqual(state.tool, .pointer)
        XCTAssertEqual(state.annotations.count, 1)
        XCTAssertEqual(state.selectedAnnotationID, placed.id)
        let moved = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
        XCTAssertEqual(
            moved.sourceCenter,
            CGPoint(x: geometry.sourceCenter.x + 10, y: geometry.sourceCenter.y),
            "pointer drags still move the placed magnifier"
        )
        XCTAssertEqual(
            moved.targetCenter,
            geometry.targetCenter,
            "dragging inside the source moves only the source circle"
        )
    }

    func testPointerDragInsideTheMagnifierSourceMovesOnlyTheSource() throws {
        let state = try makeState(width: 400, height: 300)
        let magnifier = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )
        state.annotations = [magnifier]
        state.tool = .pointer
        let canvas = CanvasView(state: state)

        // The zero-bounds fit maps image (100, 100) to event (-100, 50); a
        // screen-down drag needs a decreasing window y.
        canvas.mouseDown(with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: -100, y: 50)))
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: -90, y: 45)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        let geometry = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 110, y: 105), "the press moves the source circle")
        XCTAssertEqual(geometry.targetCenter, CGPoint(x: 300, y: 100), "the target stays put")
        XCTAssertEqual(geometry.targetRadius, 60, "the target never resizes")
        XCTAssertEqual(state.annotations.first?.id, magnifier.id)
        XCTAssertEqual(state.selectedAnnotationID, magnifier.id)

        state.undo()
        XCTAssertEqual(
            state.annotations.first?.magnifierGeometry,
            magnifier.magnifierGeometry,
            "the drag is one undo step"
        )
    }

    func testPointerDragInsideTheMagnifierTargetMovesOnlyTheTarget() throws {
        let state = try makeState(width: 400, height: 300)
        let magnifier = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )
        state.annotations = [magnifier]
        state.tool = .pointer
        let canvas = CanvasView(state: state)

        // Image (300, 100) maps to event (100, 50).
        canvas.mouseDown(with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: 100, y: 50)))
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 110, y: 45)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        let geometry = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 100, y: 100), "the source stays put")
        XCTAssertEqual(geometry.sourceRadius, 40, "the source never resizes")
        XCTAssertEqual(geometry.targetCenter, CGPoint(x: 310, y: 105), "the press moves the target circle")
    }

    func testPointerDragOnTheMagnifierConnectorMovesBothCircles() throws {
        let state = try makeState(width: 400, height: 300)
        let magnifier = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )
        state.annotations = [magnifier]
        state.tool = .pointer
        let canvas = CanvasView(state: state)

        // The connector runs from (140, 100) to (240, 100); its midpoint maps
        // to event (-10, 50).
        canvas.mouseDown(with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: -10, y: 50)))
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 0, y: 45)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        let geometry = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 110, y: 105), "the pair moves together")
        XCTAssertEqual(geometry.targetCenter, CGPoint(x: 310, y: 105))
        XCTAssertEqual(geometry.sourceRadius, 40)
        XCTAssertEqual(geometry.targetRadius, 60)
    }

    func testMagnifierDragRoutingMovesTheTargetWhenTheCirclesOverlap() {
        let separated = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: CGPoint(x: 100, y: 100), in: separated),
            .source
        )
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: CGPoint(x: 300, y: 100), in: separated),
            .target
        )
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: CGPoint(x: 200, y: 100), in: separated),
            .both,
            "a connector press moves the pair"
        )

        let overlapping = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 180, y: 100),
                targetRadius: 60
            )
        )
        // (130, 100) is inside both circles; the target draws on top.
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: CGPoint(x: 130, y: 100), in: overlapping),
            .target
        )
    }

    func testMagnifierDragRoutingUsesTheHitToleranceAtTheRingRim() {
        let magnifier = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )

        // Three points outside the target rim: the canvas tolerance still
        // accepts the press, so it must move only the target.
        let targetRim = CGPoint(x: 300 + 60 + 3, y: 100)
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: targetRim, in: magnifier, tolerance: 4),
            .target
        )
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: targetRim, in: magnifier),
            .both,
            "without tolerance the rim press is outside both rings"
        )

        // Same for the source rim.
        let sourceRim = CGPoint(x: 100, y: 100 + 40 + 3)
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: sourceRim, in: magnifier, tolerance: 4),
            .source
        )
        XCTAssertEqual(
            CanvasView.magnifierDragTarget(at: sourceRim, in: magnifier),
            .both
        )
    }

    func testMagnifierTargetHandlesUseTheSameCursorsAsTheSourceHandles() {
        for index in 0..<8 {
            XCTAssertEqual(
                CanvasView.resizePosition(forHandle: index + 8),
                CanvasView.resizePosition(forHandle: index),
                "target handle \(index + 8) matches source handle \(index)"
            )
        }
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 0), .topLeft)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 1), .top)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 2), .topRight)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 3), .right)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 4), .bottomRight)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 5), .bottom)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 6), .bottomLeft)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 7), .left)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 8), .topLeft)
        XCTAssertEqual(CanvasView.resizePosition(forHandle: 15), .left)
    }

    func testSelectedMagnifierChromeVisitsBothRingsAndAllHandles() throws {
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 40,
            targetCenter: CGPoint(x: 300, y: 100),
            targetRadius: 80
        )
        let magnifier = Annotation(kind: .magnifier, magnifierGeometry: geometry)
        XCTAssertEqual(magnifier.handlePoints.count, 16, "two rings expose 8 handles each")

        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 500,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 500, height: 300))
        context.saveGState()
        context.translateBy(x: 0, y: 300)
        context.scaleBy(x: 1, y: -1)
        let drawn = CanvasView.drawSelection(
            for: magnifier,
            in: context,
            scale: 1,
            backingScale: 1
        )
        context.restoreGState()

        XCTAssertEqual(drawn, 16, "the chrome visits every handle")
        XCTAssertNotNil(context.makeImage())
    }

    func testSelectedMagnifierTargetHandleResizesInsteadOfMovingTheBody() throws {
        let state = try makeState(width: 400, height: 300)
        let magnifier = Annotation(
            kind: .magnifier,
            magnifierGeometry: Annotation.MagnifierGeometry(
                sourceCenter: CGPoint(x: 100, y: 100),
                sourceRadius: 40,
                targetCenter: CGPoint(x: 300, y: 100),
                targetRadius: 60
            )
        )
        state.annotations = [magnifier]
        state.selectedAnnotationID = magnifier.id
        state.tool = .pointer
        let canvas = CanvasView(state: state)

        // Index 9 is the target's top-mid handle at (300, 40), which also sits
        // on the target circle's rim: the handle must win over the body.
        XCTAssertEqual(magnifier.handlePoints[9], CGPoint(x: 300, y: 40))
        canvas.mouseDown(with: try makeMouseEvent(.leftMouseDown, location: CGPoint(x: 100, y: 110)))
        canvas.mouseDragged(with: try makeMouseDraggedEvent(location: CGPoint(x: 100, y: 130)))
        canvas.mouseUp(with: try makeMouseUpEvent())

        let geometry = try XCTUnwrap(state.annotations.first?.magnifierGeometry)
        // Dragging the top edge up to y = 20 against the fixed bottom edge at
        // y = 160 gives a 140 px diameter, centred halfway.
        XCTAssertEqual(geometry.targetCenter, CGPoint(x: 300, y: 90))
        XCTAssertEqual(geometry.targetRadius, 70, accuracy: 0.0001)
        XCTAssertEqual(geometry.sourceCenter, CGPoint(x: 100, y: 100), "the source is untouched")
        XCTAssertEqual(geometry.sourceRadius, 40, accuracy: 0.0001)
        XCTAssertEqual(state.selectedAnnotationID, magnifier.id, "the annotation stays selected")
    }

    func testMagnifierExportMagnifiesTheSourceInsideTheTarget() throws {
        let state = try makeState(width: 400, height: 200) { context in
            // A 4 px red dot at top-left (80, 90): the context is bottom-left,
            // so y = 200 - 92 = 108.
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 78, y: 108, width: 4, height: 4))
        }
        let geometry = Annotation.MagnifierGeometry(
            sourceCenter: CGPoint(x: 100, y: 100),
            sourceRadius: 50,
            targetCenter: CGPoint(x: 250, y: 100),
            targetRadius: 100
        )
        state.annotations = [Annotation(
            kind: .magnifier,
            color: .black,
            magnifierGeometry: geometry
        )]

        let image = state.render()

        // 2x maps the source dot at (80, 90) to (210, 80) inside the target.
        XCTAssertTrue(isRed(pixel(image, x: 210, y: 80)), "the dot appears magnified in the target")
        XCTAssertTrue(
            isRed(pixel(image, x: 80, y: 90)),
            "the source circle keeps the untouched image underneath"
        )
        XCTAssertGreaterThan(pixel(image, x: 20, y: 20).r, 245, "outside both circles is unchanged")
        XCTAssertGreaterThan(pixel(image, x: 380, y: 20).r, 245)
    }

    func testBlurChangesOnlyItsRegionAndLeavesAnnotationsCrisp() throws {
        let state = try makeState(width: 120, height: 80) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 40, y: 20, width: 40, height: 40))
        }
        let blur = Annotation(
            kind: .blur,
            points: [CGPoint(x: 30, y: 10), CGPoint(x: 90, y: 70)],
            blurRadius: 12
        )
        let crisp = Annotation(
            kind: .rectangle,
            points: [CGPoint(x: 30, y: 74), CGPoint(x: 90, y: 78)],
            color: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1),
            lineWidth: 3
        )
        state.annotations = [blur, crisp]

        let image = state.render()

        let blurredCentre = pixel(image, x: 60, y: 40)
        XCTAssertGreaterThan(blurredCentre.g, 20, "the red block is blurred into its white surroundings")

        let untouched = pixel(image, x: 10, y: 10)
        XCTAssertGreaterThan(untouched.r, 245)
        XCTAssertGreaterThan(untouched.g, 245)

        let crispBlue = pixel(image, x: 60, y: 74)
        XCTAssertGreaterThan(crispBlue.b, 200, "later annotations stay crisp over the blur")
        XCTAssertLessThan(crispBlue.r, 80)
    }

    func testBlurRegionEdgesAreOpaqueAndBlurred() throws {
        let state = try makeState(width: 120, height: 80) { context in
            // The red block starts exactly on the blur rect's left edge, so a
            // correct blur mixes in the white content just outside the rect.
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 50, y: 20, width: 30, height: 40))
        }
        let blur = Annotation(
            kind: .blur,
            points: [CGPoint(x: 50, y: 20), CGPoint(x: 90, y: 60)],
            blurRadius: 8
        )

        // Draw the annotation layer on its own transparent context so the
        // blur's own alpha is visible, not hidden by the base image beneath it.
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 120,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 120, height: 80))
        context.saveGState()
        context.translateBy(x: 0, y: 80)
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw([blur], in: context, image: state.image)
        context.restoreGState()
        let layer = try XCTUnwrap(context.makeImage())

        let edge = pixel(layer, x: 50, y: 40)
        XCTAssertEqual(edge.a, 255, "the blur's edge must be fully opaque")
        XCTAssertGreaterThan(edge.g, 20, "the edge blends with the white content outside the rect")
        XCTAssertLessThan(edge.g, 255)

        let interior = pixel(layer, x: 70, y: 40)
        XCTAssertEqual(interior.a, 255)
        XCTAssertEqual(pixel(layer, x: 30, y: 40).a, 0, "outside the rect stays transparent")
    }

    func testEraseFillsExactlyItsRegion() throws {
        let state = try makeState(width: 120, height: 80)
        let green = NSColor(srgbRed: 0.1, green: 0.8, blue: 0.2, alpha: 1)
        state.annotations = [Annotation(
            kind: .erase,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 60, y: 40)],
            color: green
        )]

        let image = state.render()

        let inside = pixel(image, x: 40, y: 30)
        XCTAssertLessThan(inside.r, 60)
        XCTAssertGreaterThan(inside.g, 180)
        let outside = pixel(image, x: 10, y: 10)
        XCTAssertGreaterThan(outside.r, 245)
    }

    func testSpotlightLeavesTheHoleUndimmedForBothShapes() throws {
        for shape in [SpotlightShape.ellipse, .rectangle] {
            let state = try makeState(width: 120, height: 80) { context in
                context.setFillColor(CGColor(srgbRed: 1, green: 0.5, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
            }
            state.annotations = [Annotation(
                kind: .spotlight,
                points: [CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 60)],
                spotlightShape: shape
            )]

            let image = state.render()
            let centre = pixel(image, x: 60, y: 40)
            let outside = pixel(image, x: 5, y: 5)

            XCTAssertGreaterThan(centre.r, 240, "\(shape) hole is undimmed")
            XCTAssertLessThan(outside.r, 140, "\(shape) outside is dimmed")
        }
    }

    func testZoomGeometryAndMagnifiedPixels() throws {
        XCTAssertEqual(
            AnnotationRenderer.zoomDestinationRect(
                imageSize: CGSize(width: 100, height: 100),
                lensCenter: CGPoint(x: 50, y: 50),
                factor: 2
            ),
            CGRect(x: -50, y: -50, width: 200, height: 200)
        )

        let state = try makeState(width: 100, height: 100) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 44, y: 44, width: 4, height: 4))
        }
        state.annotations = [Annotation(
            kind: .zoom,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)],
            zoomFactor: 2
        )]

        let image = state.render()
        // The dot sits at image (45, 53); a 2x lens centred at (50, 50) moves it
        // to (40, 56), where the untransformed image is white.
        XCTAssertTrue(isRed(pixel(image, x: 40, y: 56)))
        XCTAssertGreaterThan(pixel(image, x: 50, y: 50).r, 200)
        XCTAssertGreaterThan(pixel(image, x: 5, y: 5).r, 245)
    }

    func testTextRendersAsAColouredBubbleWithAWhiteTail() throws {
        let centre = CGPoint(x: 100, y: 80)
        let text = Annotation(
            kind: .text,
            points: [centre],
            color: annotationRed,
            fontSize: 48,
            text: "Hi"
        )
        let size = CGSize(width: 200, height: 160)
        let state = try makeState(width: 200, height: 160)
        let layer = try renderAnnotationLayer(
            [text],
            size: size,
            image: state.image
        )

        let bubble = text.textBubbleRect
        let glyphs = text.textBounds

        // The glyph box sits centred inside the bubble.
        XCTAssertEqual(glyphs.midX, bubble.midX, accuracy: 0.0001)
        XCTAssertEqual(glyphs.midY, bubble.midY, accuracy: 0.0001)
        XCTAssertEqual(glyphs.midX, centre.x, accuracy: 0.0001)

        // Left padding band, between the bubble's left edge and the glyph box.
        XCTAssertTrue(
            isRed(pixel(layer, x: Int(bubble.minX) + 4, y: Int(centre.y))),
            "the bubble fills the padding around the glyphs"
        )
        // Inside the tail.
        XCTAssertTrue(
            isRed(pixel(layer, x: Int(centre.x), y: Int(bubble.maxY + 8))),
            "the tail shares the bubble fill"
        )
        // Outside the bubble and the tail.
        XCTAssertEqual(
            pixel(layer, x: Int(bubble.minX) - 10, y: Int(centre.y)).a,
            0,
            "outside the bubble stays transparent"
        )
        XCTAssertEqual(
            pixel(layer, x: Int(centre.x), y: Int(bubble.maxY + 20)).a,
            0,
            "below the tail stays transparent"
        )

        // Glyph pixels inside the bubble are white and start at the derived
        // glyph origin, not at the bubble's left edge.
        var whiteGlyphFound = false
        var glyphMinX = Int.max
        for x in Int(glyphs.minX)..<Int(glyphs.maxX) {
            for y in Int(glyphs.minY)..<Int(glyphs.maxY) {
                let sample = pixel(layer, x: x, y: y)
                if sample.r > 240, sample.g > 240, sample.b > 240, sample.a == 255 {
                    whiteGlyphFound = true
                    glyphMinX = min(glyphMinX, x)
                }
            }
        }
        XCTAssertTrue(whiteGlyphFound, "the glyphs are drawn white on the bubble")
        XCTAssertNotEqual(glyphMinX, Int.max)
        XCTAssertLessThanOrEqual(
            abs(glyphMinX - Int(glyphs.minX)),
            4,
            "the glyphs start at the derived glyph origin"
        )
        XCTAssertTrue(
            isRed(pixel(layer, x: glyphMinX - 4, y: Int(centre.y))),
            "the padding just left of the first glyph pixel is still bubble colour"
        )
    }

    func testTextGlyphsStayCentredOnTheAnchorAsTheStringWidthChanges() throws {
        let centre = CGPoint(x: 210, y: 100)
        let size = CGSize(width: 420, height: 220)
        let state = try makeState(width: 420, height: 220)

        func render(_ string: String) throws -> (layer: CGImage, annotation: Annotation) {
            let text = Annotation(
                kind: .text,
                points: [centre],
                color: annotationRed,
                fontSize: 48,
                text: string
            )
            return (try renderAnnotationLayer([text], size: size, image: state.image), text)
        }

        let hi = try render("Hi")
        let hello = try render("Hello world")

        // The full bubble and tail must fit on the layer, or the ink scan
        // below cannot measure their true extent.
        for annotation in [hi.annotation, hello.annotation] {
            XCTAssertGreaterThanOrEqual(annotation.bounds.minX, 0)
            XCTAssertLessThanOrEqual(annotation.bounds.maxX, size.width)
            XCTAssertGreaterThanOrEqual(annotation.bounds.minY, 0)
            XCTAssertLessThanOrEqual(annotation.bounds.maxY, size.height)
        }

        // Both bubbles keep their midX on the click point, and the wider one
        // grows symmetrically outwards.
        XCTAssertEqual(hi.annotation.textBubbleRect.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(hello.annotation.textBubbleRect.midX, centre.x, accuracy: 0.0001)
        XCTAssertLessThan(
            hello.annotation.textBubbleRect.minX,
            hi.annotation.textBubbleRect.minX,
            "the wider bubble reaches further left"
        )
        XCTAssertGreaterThan(
            hello.annotation.textBubbleRect.maxX,
            hi.annotation.textBubbleRect.maxX,
            "the wider bubble reaches further right"
        )

        func inkExtent(_ image: CGImage, bubble: CGRect) -> (min: Int, max: Int) {
            let bytes = rgbaBytes(of: image)
            var minX = Int.max
            var maxX = Int.min
            // Clamp the scan to the layer: a bubble that overhangs the edge
            // would otherwise read outside its row through `pixel`.
            let xRange = max(0, Int(bubble.minX))..<min(image.width, Int(bubble.maxX))
            let yRange = max(0, Int(bubble.minY))..<min(image.height, Int(bubble.maxY))
            guard xRange.lowerBound < xRange.upperBound,
                  yRange.lowerBound < yRange.upperBound else {
                return (minX, maxX)
            }
            for x in xRange {
                for y in yRange {
                    let sample = pixel(bytes, width: image.width, x: x, y: y)
                    guard sample.r > 240, sample.g > 240, sample.b > 240, sample.a == 255 else {
                        continue
                    }
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
            return (minX, maxX)
        }

        let hiInk = inkExtent(hi.layer, bubble: hi.annotation.textBubbleRect)
        let helloInk = inkExtent(hello.layer, bubble: hello.annotation.textBubbleRect)
        XCTAssertNotEqual(hiInk.min, Int.max, "the short string renders glyphs")
        XCTAssertNotEqual(helloInk.min, Int.max, "the long string renders glyphs")
        XCTAssertLessThan(helloInk.min, hiInk.min, "the wider string's ink starts further left")
        XCTAssertGreaterThan(helloInk.max, hiInk.max, "and ends further right")
        XCTAssertEqual(
            CGFloat(hiInk.min + hiInk.max) / 2,
            centre.x,
            accuracy: 12,
            "the 'Hi' ink stays centred on the anchor"
        )
        XCTAssertEqual(
            CGFloat(helloInk.min + helloInk.max) / 2,
            centre.x,
            accuracy: 12,
            "the 'Hello world' ink stays centred on the anchor"
        )
    }

    func testTextRendersAtLargeFontInsideTheBubbleWithTheTail() throws {
        let centre = CGPoint(x: 300, y: 280)
        let text = Annotation(
            kind: .text,
            points: [centre],
            color: annotationRed,
            fontSize: 240,
            text: "Hi"
        )
        let size = CGSize(width: 600, height: 600)
        let state = try makeState(width: 600, height: 600)
        let layer = try renderAnnotationLayer([text], size: size, image: state.image)

        let bubble = text.textBubbleRect
        let tailLength = 0.35 * 240
        XCTAssertEqual(bubble.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(bubble.midY, centre.y, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(bubble.maxX, size.width)
        XCTAssertLessThanOrEqual(bubble.maxY + tailLength, size.height)

        // Every white pixel on the transparent layer is a glyph pixel, and it
        // stays inside the bubble: the 240 pt glyph image is not clipped or
        // spilled into the padding.
        let bytes = rgbaBytes(of: layer)
        var whitePixels = 0
        for x in 0..<layer.width {
            for y in 0..<layer.height {
                let sample = pixel(bytes, width: layer.width, x: x, y: y)
                guard sample.r > 240, sample.g > 240, sample.b > 240, sample.a == 255 else {
                    continue
                }
                whitePixels += 1
                XCTAssertTrue(
                    bubble.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)),
                    "glyph pixel (\(x), \(y)) stays inside the bubble"
                )
            }
        }
        XCTAssertGreaterThan(whitePixels, 1_000, "the glyphs still render at 240 pt")

        // The tail hangs below the bubble with the same fill.
        XCTAssertTrue(
            isRed(pixel(layer, x: Int(bubble.midX), y: Int(bubble.maxY + tailLength / 2))),
            "the tail is visible below the large bubble"
        )
        XCTAssertEqual(
            pixel(layer, x: Int(bubble.midX), y: Int(bubble.maxY + tailLength) + 6).a,
            0,
            "nothing is drawn past the tail tip"
        )
        XCTAssertTrue(text.bounds.contains(CGPoint(x: bubble.midX, y: bubble.maxY + 1)))
    }

    func testTextRendersUpright() throws {
        let centre = CGPoint(x: 80, y: 70)
        let state = try makeState(width: 160, height: 160)
        state.annotations = [Annotation(
            kind: .text,
            points: [centre],
            color: .black,
            fontSize: 64,
            text: "T"
        )]

        let image = state.render()
        let annotation = state.annotations[0]
        let glyphs = annotation.textBounds
        let font = annotation.textFont
        let glyphTop = Int(glyphs.minY) + Int((font.ascender - font.capHeight).rounded())
        XCTAssertEqual(glyphs.midX, centre.x, accuracy: 0.0001)
        XCTAssertEqual(glyphs.midY, centre.y, accuracy: 0.0001)

        // White glyph pixels against the dark bubble. Only the glyph box is
        // sampled, so the white page behind the bubble cannot count.
        func whiteCount(fromY top: Int, toY bottom: Int) -> Int {
            var count = 0
            for y in top..<bottom {
                for x in Int(glyphs.minX)..<Int(glyphs.maxX) {
                    let sample = pixel(image, x: x, y: y)
                    if sample.r > 240, sample.g > 240, sample.b > 240 {
                        count += 1
                    }
                }
            }
            return count
        }

        let topBand = whiteCount(fromY: glyphTop, toY: glyphTop + 8)
        let bottomBand = whiteCount(fromY: glyphTop + 30, toY: glyphTop + 50)
        XCTAssertGreaterThan(topBand, 0)
        XCTAssertGreaterThan(topBand, bottomBand, "the T bar is at the top, so the glyph is upright")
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

    func testJitteryHighlighterKeepsOneUniformTint() throws {
        let state = try makeState(width: 440, height: 220)
        var points: [CGPoint] = []
        for (index, x) in stride(from: 20, through: 380, by: 4).enumerated() {
            let offset: CGFloat = index.isMultiple(of: 2) ? 4 : -4
            points.append(CGPoint(x: CGFloat(x), y: 100 + offset))
        }
        state.annotations = [Annotation(
            kind: .highlighter,
            points: points,
            color: annotationYellow,
            lineWidth: 80,
            opacity: 0.35
        )]

        let image = state.render()
        let bytes = rgbaBytes(of: image)

        // A single 0.35 yellow tint over white has a blue channel near 169. A
        // stroke outline that composites its own overlap repeatedly drops far
        // below that in the middle of a jittery run.
        var minimumBlue = 255
        for x in stride(from: 60, to: 340, by: 2) {
            for y in stride(from: 88, through: 112, by: 2) {
                minimumBlue = min(
                    minimumBlue,
                    pixel(bytes, width: image.width, x: x, y: y).b
                )
            }
        }
        XCTAssertGreaterThanOrEqual(
            minimumBlue,
            160,
            "one highlighter stroke must keep a single tint where its outline overlaps itself"
        )
    }

    func testLiveHighlighterStillRendersWithTwoPassSmoothing() throws {
        let state = try makeState(width: 200, height: 150)
        let highlighter = Annotation(
            kind: .highlighter,
            points: [
                CGPoint(x: 20, y: 120),
                CGPoint(x: 100, y: 120),
                CGPoint(x: 180, y: 120),
            ],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )
        state.annotations = [highlighter]

        let live = try renderAnnotationLayer(
            [highlighter],
            size: CGSize(width: 200, height: 150),
            image: state.image,
            liveAnnotationID: highlighter.id
        )
        let stroke = pixel(live, x: 100, y: 120)
        XCTAssertGreaterThan(stroke.a, 0, "the live highlighter still paints its stroke")
        XCTAssertGreaterThan(stroke.g, stroke.b, "the stroke keeps the highlighter yellow tint")
    }

    func testHighlighterRendersTheSmoothedCorner() throws {
        let state = try makeState(width: 200, height: 150)
        let corner = CGPoint(x: 150, y: 120)
        state.annotations = [Annotation(
            kind: .highlighter,
            points: [CGPoint(x: 30, y: 120), corner, CGPoint(x: 150, y: 20)],
            color: annotationYellow,
            lineWidth: 18,
            opacity: 0.35
        )]

        let image = state.render()

        // The raw corner would be painted; the smoothed path cuts it inward by
        // more than the stroke's half-width, so the corner pixel stays white.
        XCTAssertGreaterThan(
            pixel(image, x: Int(corner.x), y: Int(corner.y)).b,
            245,
            "the sharp corner is rounded off instead of drawn"
        )
        XCTAssertLessThan(
            pixel(image, x: 90, y: 120).b,
            220,
            "the stroke still paints the straight run into the corner"
        )
    }

    // MARK: - Persistence coding

    func testAnnotationJSONRoundTripsEveryKindAndField() throws {
        let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.6)
        let annotations = AnnotationKind.allCases.enumerated().map { index, kind in
            Annotation(
                id: UUID(),
                kind: kind,
                points: [
                    CGPoint(x: 1.5 + CGFloat(index), y: 2.25),
                    CGPoint(x: 30.5, y: 40.75),
                ],
                color: color,
                lineWidth: 7.5,
                opacity: 0.4,
                fontSize: 31,
                text: "Hello \(index)",
                number: index + 1,
                blurRadius: 17,
                zoomFactor: 2.5,
                spotlightShape: index.isMultiple(of: 2) ? .ellipse : .rectangle,
                magnifierGeometry: kind == .magnifier
                    ? Annotation.MagnifierGeometry(
                        sourceCenter: CGPoint(x: 10, y: 20),
                        sourceRadius: 30,
                        targetCenter: CGPoint(x: 100, y: 120),
                        targetRadius: 60
                    )
                    : nil
            )
        }

        let data = try JSONEncoder().encode(annotations)
        let decoded = try JSONDecoder().decode([Annotation].self, from: data)

        XCTAssertEqual(decoded, annotations)
        XCTAssertEqual(Set(decoded.map(\.kind)), Set(AnnotationKind.allCases))
    }

    func testAnnotationColorEncodesAndDecodesAsSRGB() throws {
        let color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)
        let annotation = Annotation(
            kind: .rectangle,
            points: [.zero, CGPoint(x: 10, y: 10)],
            color: color
        )

        let data = try JSONEncoder().encode(annotation)
        let decoded = try JSONDecoder().decode(Annotation.self, from: data)

        XCTAssertEqual(decoded.color.colorSpace, .sRGB)
        let actual = try XCTUnwrap(decoded.color.usingColorSpace(.sRGB))
        XCTAssertEqual(actual.redComponent, 0.2, accuracy: 0.0001)
        XCTAssertEqual(actual.greenComponent, 0.4, accuracy: 0.0001)
        XCTAssertEqual(actual.blueComponent, 0.6, accuracy: 0.0001)
        XCTAssertEqual(actual.alphaComponent, 0.8, accuracy: 0.0001)
    }

    // MARK: - Helpers

    private let annotationRed = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let annotationYellow = NSColor(srgbRed: 1, green: 0.839, blue: 0.039, alpha: 1)

    private func makeState(
        width: Int = 200,
        height: Int = 150,
        draw: ((CGContext) -> Void)? = nil
    ) throws -> EditorState {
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
        draw?(context)
        let image = try XCTUnwrap(context.makeImage())
        return EditorState(image: image)
    }

    private func makeMouseUpEvent() throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
    }

    private func makeMouseDownEvent() throws -> NSEvent {
        try makeMouseEvent(.leftMouseDown)
    }

    private func makeMouseDraggedEvent(location: CGPoint) throws -> NSEvent {
        try makeMouseEvent(.leftMouseDragged, location: location)
    }

    private func makeMouseMovedEvent(location: CGPoint = .zero) throws -> NSEvent {
        try makeMouseEvent(.mouseMoved, location: location)
    }

    private func makeMouseExitedEvent() throws -> NSEvent {
        try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseExited,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            trackingNumber: 0,
            userData: nil
        ))
    }

    private func makeMouseEvent(
        _ type: NSEvent.EventType,
        location: CGPoint = .zero
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0
        ))
    }

    private func makeKeyEvent(characters: String, keyCode: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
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

    /// Draws just the annotation layer on a transparent context, so a bubble
    /// fill and its glyphs can be told apart from untouched pixels.
    private func renderAnnotationLayer(
        _ annotations: [Annotation],
        size: CGSize,
        image: CGImage,
        liveAnnotationID: UUID? = nil
    ) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(origin: .zero, size: size))
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(
            annotations,
            in: context,
            image: image,
            liveAnnotationID: liveAnnotationID
        )
        context.restoreGState()
        return try XCTUnwrap(context.makeImage())
    }

    /// Reads an image into an sRGB RGBA buffer once, for scans that sample
    /// thousands of pixels.
    private func rgbaBytes(of image: CGImage) -> [UInt8] {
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
        return bytes
    }

    private func pixel(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> Pixel {
        let index = (y * width + x) * 4
        return Pixel(
            r: Int(bytes[index]),
            g: Int(bytes[index + 1]),
            b: Int(bytes[index + 2]),
            a: Int(bytes[index + 3])
        )
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        pixel(rgbaBytes(of: image), width: image.width, x: x, y: y)
    }

    private func assertBubbleBackground(
        _ background: BubbleBackgroundView,
        color: NSColor,
        radius: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let actual = try XCTUnwrap(
            background.fillColor.usingColorSpace(.sRGB),
            file: file,
            line: line
        )
        let expected = try XCTUnwrap(color.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(background.cornerRadius, radius, accuracy: 0.0001, file: file, line: line)
    }

    /// Draws only the shared bubble/tail helper on a transparent layer, the
    /// same way the renderer and the live background call it.
    private func renderTextBubbleHelper(
        _ annotation: Annotation,
        size: CGSize
    ) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(origin: .zero, size: size))
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        AnnotationRenderer.drawTextBubble(
            bubble: annotation.textBubbleRect,
            tail: annotation.textTailPoints,
            color: annotation.color,
            cornerRadius: annotation.textBubbleCornerRadius,
            in: context
        )
        context.restoreGState()
        return try XCTUnwrap(context.makeImage())
    }

    private func isRed(_ pixel: Pixel) -> Bool {
        pixel.r > 200 && pixel.g < 80 && pixel.b < 80
    }
}
