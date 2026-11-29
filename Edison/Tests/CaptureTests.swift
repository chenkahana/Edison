import Foundation
#if canImport(AppKit)
import AppKit
#endif

#if canImport(Testing)
import Testing
@testable import Edison

struct CaptureTests {
    private let screenBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("Filename template expands date and time tokens")
    func filenameTemplateExpandsTokens() {
        var settings = AppSettings.default
        settings.capture.filenameTemplate = "Capture {date} {time}"

        let name = settings.defaultFileName(at: Date(timeIntervalSince1970: 1_700_000_000))

        #expect(name.contains("Capture"))
        #expect(name.contains("2023"))
    }

    @MainActor
    @Test("Screenshot session undo and redo preserve annotation history")
    func screenshotSessionUndoRedo() {
        let draft = ScreenshotDraft(
            baseImageData: makeTestImageData(),
            fileNameHint: "Test"
        )
        let session = ScreenshotSession(draft: draft)
        var snapshot = session.currentSnapshot
        snapshot.annotations.append(.rectangle(CGRect(x: 10, y: 10, width: 20, height: 12), style: .default))
        session.commit(snapshot: snapshot)

        #expect(session.currentSnapshot.annotations.count == 1)
        #expect(session.canUndo)

        session.undo()
        #expect(session.currentSnapshot.annotations.isEmpty)
        #expect(session.canRedo)

        session.redo()
        #expect(session.currentSnapshot.annotations.count == 1)
    }

    @MainActor
    @Test("Screenshot session records commit state")
    func screenshotSessionCommitState() {
        let draft = ScreenshotDraft(
            baseImageData: makeTestImageData(),
            fileNameHint: "Test"
        )
        let session = ScreenshotSession(draft: draft)

        #expect(session.hasUnsavedChanges)

        session.recordCommit(itemID: UUID())

        #expect(!session.hasUnsavedChanges)
    }

    // MARK: - Area-drag modifiers (P42 / E47)

    @Test("Normal area drag computes standardized rect and clamps to display bounds")
    func areaDragNormalAndBoundsClamping() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 100, y: 100), bounds: screenBounds)
        #expect(drag.selectionRect == nil)

        drag.updatePointer(CGPoint(x: 220, y: 180))
        #expect(drag.selectionRect == CGRect(x: 100, y: 100, width: 120, height: 80))

        drag.updatePointer(CGPoint(x: 1400, y: -50))
        #expect(drag.selectionRect == CGRect(x: 100, y: 0, width: 900, height: 100))
    }

    @Test("Space mid-drag moves rect while preserving size, clamps to bounds, and releases without jumping")
    func areaDragSpaceMovesWithoutJump() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 100, y: 100), bounds: screenBounds)
        drag.updatePointer(CGPoint(x: 200, y: 160))
        #expect(drag.rect == CGRect(x: 100, y: 100, width: 100, height: 60))

        drag.setModifiers(.space)
        #expect(drag.rect == CGRect(x: 100, y: 100, width: 100, height: 60))

        drag.updatePointer(CGPoint(x: 250, y: 190))
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))

        drag.updatePointer(CGPoint(x: 1500, y: 1200))
        #expect(drag.rect == CGRect(x: 900, y: 740, width: 100, height: 60))

        drag.updatePointer(CGPoint(x: -200, y: -200))
        #expect(drag.rect == CGRect(x: 0, y: 0, width: 100, height: 60))

        drag.updatePointer(CGPoint(x: 250, y: 190))
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))
        drag.setModifiers([])
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))

        drag.updatePointer(CGPoint(x: 280, y: 210))
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 130, height: 80))
    }

    @Test("Space release after negative-direction drag keeps opposite anchor without jumping")
    func areaDragSpaceMoveNegativeDirection() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 300, y: 300), bounds: screenBounds)
        drag.updatePointer(CGPoint(x: 200, y: 240))
        #expect(drag.rect == CGRect(x: 200, y: 240, width: 100, height: 60))

        drag.setModifiers(.space)
        drag.updatePointer(CGPoint(x: 250, y: 270))
        #expect(drag.rect == CGRect(x: 250, y: 270, width: 100, height: 60))

        drag.setModifiers([])
        #expect(drag.rect == CGRect(x: 250, y: 270, width: 100, height: 60))
        #expect(drag.anchor == CGPoint(x: 350, y: 330))

        drag.updatePointer(CGPoint(x: 230, y: 270))
        #expect(drag.rect == CGRect(x: 230, y: 270, width: 120, height: 60))
    }

    @Test("Shift locks 1:1 square aspect ratio in all directions and clamps inside bounds")
    func areaDragShiftLocksSquare() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 200, y: 200), bounds: screenBounds, modifiers: .shift)

        drag.updatePointer(CGPoint(x: 320, y: 240))
        #expect(drag.rect == CGRect(x: 200, y: 200, width: 120, height: 120))

        drag.updatePointer(CGPoint(x: 150, y: 110))
        #expect(drag.rect == CGRect(x: 110, y: 110, width: 90, height: 90))

        var edgeDrag = AreaSelectionDragState(start: CGPoint(x: 920, y: 500), bounds: screenBounds, modifiers: .shift)
        edgeDrag.updatePointer(CGPoint(x: 980, y: 700))
        #expect(edgeDrag.rect == CGRect(x: 920, y: 500, width: 80, height: 80))

        drag.setModifiers([])
        #expect(drag.rect == CGRect(x: 150, y: 110, width: 50, height: 90))
    }

    @Test("Option resizes symmetrically from center, both from start and when toggled mid-drag")
    func areaDragOptionResizesFromCenter() {
        var fromStart = AreaSelectionDragState(start: CGPoint(x: 300, y: 300), bounds: screenBounds, modifiers: .option)
        fromStart.updatePointer(CGPoint(x: 350, y: 330))
        #expect(fromStart.rect == CGRect(x: 250, y: 270, width: 100, height: 60))

        var midDrag = AreaSelectionDragState(start: CGPoint(x: 100, y: 100), bounds: screenBounds)
        midDrag.updatePointer(CGPoint(x: 200, y: 160))
        #expect(midDrag.rect == CGRect(x: 100, y: 100, width: 100, height: 60))

        midDrag.setModifiers(.option)
        #expect(midDrag.rect == CGRect(x: 100, y: 100, width: 100, height: 60))
        #expect(midDrag.anchor == CGPoint(x: 150, y: 130))

        midDrag.updatePointer(CGPoint(x: 220, y: 170))
        #expect(midDrag.rect == CGRect(x: 80, y: 90, width: 140, height: 80))

        midDrag.setModifiers([])
        #expect(midDrag.rect == CGRect(x: 80, y: 90, width: 140, height: 80))
        midDrag.updatePointer(CGPoint(x: 240, y: 170))
        #expect(midDrag.rect == CGRect(x: 80, y: 90, width: 160, height: 80))

        var nearEdge = AreaSelectionDragState(start: CGPoint(x: 40, y: 300), bounds: screenBounds, modifiers: .option)
        nearEdge.updatePointer(CGPoint(x: 140, y: 350))
        #expect(nearEdge.rect == CGRect(x: 0, y: 250, width: 80, height: 100))
    }

    @Test("Shift+Option produces a square from center and transitions cleanly mid-drag")
    func areaDragShiftOptionSquareFromCenter() {
        var drag = AreaSelectionDragState(
            start: CGPoint(x: 300, y: 300),
            bounds: screenBounds,
            modifiers: [.shift, .option]
        )
        drag.updatePointer(CGPoint(x: 360, y: 320))
        #expect(drag.rect == CGRect(x: 240, y: 240, width: 120, height: 120))

        drag.setModifiers(.shift)
        #expect(drag.rect == CGRect(x: 240, y: 240, width: 120, height: 120))

        drag.setModifiers([.shift, .option])
        #expect(drag.rect == CGRect(x: 240, y: 240, width: 120, height: 120))

        var nearCorner = AreaSelectionDragState(
            start: CGPoint(x: 50, y: 50),
            bounds: screenBounds,
            modifiers: [.shift, .option]
        )
        nearCorner.updatePointer(CGPoint(x: 200, y: 120))
        #expect(nearCorner.rect == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    @Test("Toggling Option while holding Space re-anchors cleanly on Space release")
    func areaDragSpaceWithOptionTransition() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 100, y: 100), bounds: screenBounds)
        drag.updatePointer(CGPoint(x: 200, y: 160))

        drag.setModifiers(.space)
        drag.updatePointer(CGPoint(x: 250, y: 190))
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))

        drag.setModifiers([.space, .option])
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))

        drag.setModifiers(.option)
        #expect(drag.rect == CGRect(x: 150, y: 130, width: 100, height: 60))
        #expect(drag.anchor == CGPoint(x: 200, y: 160))

        drag.updatePointer(CGPoint(x: 270, y: 200))
        #expect(drag.rect == CGRect(x: 130, y: 120, width: 140, height: 80))
    }
}
#elseif canImport(XCTest)
import XCTest
@testable import Edison

final class CaptureTests: XCTestCase {
    private let screenBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testFilenameTemplateExpandsTokens() {
        var settings = AppSettings.default
        settings.capture.filenameTemplate = "Capture {date} {time}"

        let name = settings.defaultFileName(at: Date(timeIntervalSince1970: 1_700_000_000))

        XCTAssertTrue(name.contains("Capture"))
        XCTAssertTrue(name.contains("2023"))
    }

    @MainActor
    func testScreenshotSessionUndoRedo() {
        let draft = ScreenshotDraft(
            baseImageData: makeTestImageData(),
            fileNameHint: "Test"
        )
        let session = ScreenshotSession(draft: draft)
        var snapshot = session.currentSnapshot
        snapshot.annotations.append(.rectangle(CGRect(x: 10, y: 10, width: 20, height: 12), style: .default))
        session.commit(snapshot: snapshot)

        XCTAssertEqual(session.currentSnapshot.annotations.count, 1)
        XCTAssertTrue(session.canUndo)

        session.undo()
        XCTAssertTrue(session.currentSnapshot.annotations.isEmpty)
        XCTAssertTrue(session.canRedo)

        session.redo()
        XCTAssertEqual(session.currentSnapshot.annotations.count, 1)
    }

    @MainActor
    func testScreenshotSessionCommitState() {
        let draft = ScreenshotDraft(
            baseImageData: makeTestImageData(),
            fileNameHint: "Test"
        )
        let session = ScreenshotSession(draft: draft)

        XCTAssertTrue(session.hasUnsavedChanges)
        session.recordCommit(itemID: UUID())
        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testAreaDragModifiersAndTransitions() {
        var drag = AreaSelectionDragState(start: CGPoint(x: 100, y: 100), bounds: screenBounds)
        drag.updatePointer(CGPoint(x: 200, y: 160))
        XCTAssertEqual(drag.rect, CGRect(x: 100, y: 100, width: 100, height: 60))

        drag.setModifiers(.space)
        drag.updatePointer(CGPoint(x: 250, y: 190))
        XCTAssertEqual(drag.rect, CGRect(x: 150, y: 130, width: 100, height: 60))
        drag.setModifiers([])
        XCTAssertEqual(drag.rect, CGRect(x: 150, y: 130, width: 100, height: 60))

        var squareDrag = AreaSelectionDragState(start: CGPoint(x: 200, y: 200), bounds: screenBounds, modifiers: .shift)
        squareDrag.updatePointer(CGPoint(x: 320, y: 240))
        XCTAssertEqual(squareDrag.rect, CGRect(x: 200, y: 200, width: 120, height: 120))

        var optionDrag = AreaSelectionDragState(start: CGPoint(x: 300, y: 300), bounds: screenBounds, modifiers: [.shift, .option])
        optionDrag.updatePointer(CGPoint(x: 360, y: 320))
        XCTAssertEqual(optionDrag.rect, CGRect(x: 240, y: 240, width: 120, height: 120))
        optionDrag.setModifiers(.shift)
        XCTAssertEqual(optionDrag.rect, CGRect(x: 240, y: 240, width: 120, height: 120))
    }
}
#endif
