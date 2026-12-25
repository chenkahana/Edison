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

    @Test("Magnifier pixel crop scales cleanly across 1x and 2x Retina displays")
    func magnifierPixelCropAt1xAnd2x() {
        let displaySize = CGSize(width: 1440, height: 900)
        let cursor = CGPoint(x: 100, y: 200)

        let sample1x = CaptureMagnifierMath.sample(
            cursorLocalPoint: cursor,
            displaySize: displaySize,
            imageSize: CGSize(width: 1440, height: 900)
        )
        #expect(sample1x?.pixelCropRect == CGRect(x: 92, y: 692, width: 16, height: 16))
        #expect(sample1x?.destinationRect == CGRect(origin: .zero, size: CaptureMagnifierMath.canvasSize))

        let sample2x = CaptureMagnifierMath.sample(
            cursorLocalPoint: cursor,
            displaySize: displaySize,
            imageSize: CGSize(width: 2880, height: 1800)
        )
        #expect(sample2x?.pixelCropRect == CGRect(x: 184, y: 1384, width: 32, height: 32))
        #expect(sample2x?.destinationRect == CGRect(origin: .zero, size: CaptureMagnifierMath.canvasSize))
    }

    @Test("Magnifier pixel crop clamps cleanly at screen edges while keeping cursor centered")
    func magnifierPixelCropClampsAtEdges() {
        let displaySize = CGSize(width: 1440, height: 900)
        let imageSize = CGSize(width: 2880, height: 1800)

        let topLeft = CaptureMagnifierMath.sample(
            cursorLocalPoint: CGPoint(x: 0, y: 900),
            displaySize: displaySize,
            imageSize: imageSize
        )
        #expect(topLeft?.pixelCropRect == CGRect(x: 0, y: 0, width: 16, height: 16))
        #expect(topLeft?.destinationRect == CGRect(x: 64, y: 0, width: 64, height: 64))

        let bottomRight = CaptureMagnifierMath.sample(
            cursorLocalPoint: CGPoint(x: 1440, y: 0),
            displaySize: displaySize,
            imageSize: imageSize
        )
        #expect(bottomRight?.pixelCropRect == CGRect(x: 2864, y: 1784, width: 16, height: 16))
        #expect(bottomRight?.destinationRect == CGRect(x: 0, y: 64, width: 64, height: 64))

        let outOfBounds = CaptureMagnifierMath.sample(
            cursorLocalPoint: CGPoint(x: -50, y: 1200),
            displaySize: displaySize,
            imageSize: imageSize
        )
        #expect(outOfBounds?.pixelCropRect == CGRect(x: 0, y: 0, width: 16, height: 16))
    }

    @Test("Magnifier loupe frame flips and clamps inside single and secondary display bounds")
    func magnifierLoupeFrameFlipsAndClamps() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let insetBounds = display.insetBy(dx: CaptureMagnifierMath.edgeInset, dy: CaptureMagnifierMath.edgeInset)

        let centerFrame = CaptureMagnifierMath.loupeFrame(for: CGPoint(x: 720, y: 450), in: display)
        #expect(centerFrame.minX == 720 + CaptureMagnifierMath.cursorOffset)
        #expect(centerFrame.maxY == 450 - CaptureMagnifierMath.cursorOffset)
        #expect(insetBounds.contains(centerFrame))

        let rightEdgeFrame = CaptureMagnifierMath.loupeFrame(for: CGPoint(x: 1430, y: 450), in: display)
        #expect(rightEdgeFrame.maxX < 1430)
        #expect(insetBounds.contains(rightEdgeFrame))

        let bottomEdgeFrame = CaptureMagnifierMath.loupeFrame(for: CGPoint(x: 720, y: 30), in: display)
        #expect(bottomEdgeFrame.minY > 30)
        #expect(insetBounds.contains(bottomEdgeFrame))

        let bottomRightFrame = CaptureMagnifierMath.loupeFrame(for: CGPoint(x: 1435, y: 10), in: display)
        #expect(bottomRightFrame.maxX < 1435)
        #expect(bottomRightFrame.minY > 10)
        #expect(insetBounds.contains(bottomRightFrame))

        let secondaryDisplay = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let secondaryInset = secondaryDisplay.insetBy(dx: CaptureMagnifierMath.edgeInset, dy: CaptureMagnifierMath.edgeInset)
        let secondaryCorner = CaptureMagnifierMath.loupeFrame(for: CGPoint(x: 3355, y: 5), in: secondaryDisplay)
        #expect(secondaryInset.contains(secondaryCorner))
    }

    @Test("Magnifier visibility respects settings toggle, capture mode, and active display")
    func magnifierVisibilityToggle() {
        #expect(CaptureMagnifierMath.shouldShow(showMagnifierAndDimensions: true, mode: .area, isPointerInDisplay: true))
        #expect(!CaptureMagnifierMath.shouldShow(showMagnifierAndDimensions: false, mode: .area, isPointerInDisplay: true))
        #expect(!CaptureMagnifierMath.shouldShow(showMagnifierAndDimensions: true, mode: .window, isPointerInDisplay: true))
        #expect(!CaptureMagnifierMath.shouldShow(showMagnifierAndDimensions: true, mode: .area, isPointerInDisplay: false))
    }

    @Test("Magnifier readout formats coordinates while hovering and dimensions while dragging")
    func magnifierReadoutFormatting() {
        let displaySize = CGSize(width: 1440, height: 900)
        #expect(CaptureMagnifierMath.readoutText(cursorLocalPoint: CGPoint(x: 120, y: 700), displaySize: displaySize, selectionSize: nil) == "120, 200")
        #expect(CaptureMagnifierMath.readoutText(cursorLocalPoint: CGPoint(x: 120, y: 700), displaySize: displaySize, selectionSize: CGSize(width: 320, height: 180)) == "320 × 180")
    }

    @MainActor
    @Test("Magnifier view crops from frozen CGImage and updates readout")
    func magnifierViewUpdatesFromFrozenImage() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let cgImage = try #require(context.makeImage())

        let sample = try #require(CaptureMagnifierMath.sample(
            cursorLocalPoint: CGPoint(x: 50, y: 50),
            displaySize: CGSize(width: 100, height: 100),
            imageSize: CGSize(width: 200, height: 200),
            canvasBounds: CaptureMagnifierView.canvasRect
        ))
        let cropped = try #require(cgImage.cropping(to: sample.pixelCropRect))
        let view = CaptureMagnifierView(frame: CGRect(origin: .zero, size: CaptureMagnifierMath.loupeSize))
        view.update(croppedImage: cropped, destinationRect: sample.destinationRect, readoutText: "50, 50", pixelScale: 2)

        #expect(view.croppedImage?.width == 32)
        #expect(view.croppedImage?.height == 32)
        #expect(view.readoutText == "50, 50")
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

    @Test("Screen Recording's top-left frames convert to AppKit's, on displays above, below and beside the main one")
    func flippedFrames() {
        func flipped(_ rect: CGRect) -> CGRect { CaptureGeometry.flipped(rect, primaryDisplayHeight: 900) }
        #expect(flipped(CGRect(x: 0, y: 0, width: 1440, height: 900)) == CGRect(x: 0, y: 0, width: 1440, height: 900))
        // A window just under the menu bar is near the top, which AppKit counts from the bottom.
        #expect(flipped(CGRect(x: 10, y: 30, width: 200, height: 100)) == CGRect(x: 10, y: 770, width: 200, height: 100))
        #expect(flipped(CGRect(x: 0, y: -1080, width: 1920, height: 1080)) == CGRect(x: 0, y: 900, width: 1920, height: 1080))
        #expect(flipped(CGRect(x: -1920, y: 900, width: 1920, height: 1080)) == CGRect(x: -1920, y: -1080, width: 1920, height: 1080))
        let rect = CGRect(x: 5, y: 6, width: 7, height: 8)
        #expect(flipped(flipped(rect)) == rect)
    }

    @Test("Previous Area follows its display when it moves, and keeps only the part that still fits")
    func previousAreaFollowsDisplay() {
        let area = CGRect(x: 100, y: 50, width: 300, height: 200)
        func rect(in frame: CGRect) -> CGRect? { CaptureGeometry.globalRect(ofArea: area, inDisplayFrame: frame) }
        #expect(rect(in: CGRect(x: 0, y: 0, width: 1440, height: 900)) == area)
        #expect(rect(in: CGRect(x: -1920, y: 200, width: 1920, height: 1080))
            == CGRect(x: -1820, y: 250, width: 300, height: 200))
        #expect(rect(in: CGRect(x: 0, y: 0, width: 200, height: 900)) == CGRect(x: 100, y: 50, width: 100, height: 200))
        #expect(rect(in: CGRect(x: 0, y: 0, width: 80, height: 900)) == nil)
    }

    @Test("Area crops scale to the frozen frame's pixels, on Retina and on displays left of the main one")
    func areaCropPixelRect() {
        let retina = CGRect(x: 1920, y: 180, width: 1440, height: 900)
        let area = CGRect(x: 1920 + 740, y: 180 + 470, width: 320, height: 185)
        #expect(CaptureGeometry.pixelRect(of: area, inDisplayFrame: retina, imageWidth: 2880)
            == CGRect(x: 1480, y: 490, width: 640, height: 370))

        let leftOfMain = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let leftArea = CGRect(x: -1920 + 980, y: 290, width: 440, height: 230)
        #expect(CaptureGeometry.pixelRect(of: leftArea, inDisplayFrame: leftOfMain, imageWidth: 1920)
            == CGRect(x: 980, y: 560, width: 440, height: 230))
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

    func testAreaCropPixelRect() {
        let retina = CGRect(x: 1920, y: 180, width: 1440, height: 900)
        let area = CGRect(x: 1920 + 740, y: 180 + 470, width: 320, height: 185)
        XCTAssertEqual(
            CaptureGeometry.pixelRect(of: area, inDisplayFrame: retina, imageWidth: 2880),
            CGRect(x: 1480, y: 490, width: 640, height: 370)
        )
    }
}
#endif
