import Foundation
#if canImport(AppKit)
import AppKit
#endif

#if canImport(Testing)
import Testing
@testable import Edison

struct CaptureTests {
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
}
#elseif canImport(XCTest)
import XCTest
@testable import Edison

final class CaptureTests: XCTestCase {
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
}
#endif
