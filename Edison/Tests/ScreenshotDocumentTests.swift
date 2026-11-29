import AppKit
import Foundation
import CoreGraphics

#if canImport(Testing)
import Testing
@testable import Edison

/// Editor model logic: tool keys, size presets, annotation geometry and hit-testing, shift constraints,
/// and the session's undo/redo history. Nothing here renders pixels.
@MainActor
struct ScreenshotDocumentTests {
    private let style = AnnotationStyleSettings.default

    private func session() -> ScreenshotSession {
        ScreenshotSession(draft: ScreenshotDraft(baseImageData: Data(), fileNameHint: "test"))
    }

    private func box(_ x: Double = 0, _ y: Double = 0, _ size: Double = 100) -> ScreenshotAnnotation {
        .rectangle(CGRect(x: x, y: y, width: size, height: size), style: style)
    }

    private func snapshot(_ annotations: ScreenshotAnnotation...) -> ScreenshotDocumentSnapshot {
        ScreenshotDocumentSnapshot(cropRect: nil, annotations: annotations)
    }

    // MARK: Tools and presets

    @Test("Every tool has its own shortcut key, and each key finds its tool")
    func toolShortcuts() {
        let keys = ScreenshotTool.allCases.map(\.shortcutKey)
        #expect(Set(keys).count == keys.count)
        for tool in ScreenshotTool.allCases {
            #expect(ScreenshotTool.forShortcutKey(tool.shortcutKey) == tool)
        }
        #expect(ScreenshotTool.forShortcutKey("z") == nil)
    }

    @Test("Size presets pick the nearest width and step within bounds")
    func presets() {
        #expect(AnnotationSizePreset.nearest(toLineWidth: 7) == .medium)
        #expect(AnnotationSizePreset.nearest(toLineWidth: 0) == .small)
        #expect(AnnotationSizePreset.nearest(toLineWidth: 100) == .extraLarge)
        #expect(AnnotationSizePreset.medium.stepped(by: 1) == .large)
        #expect(AnnotationSizePreset.extraLarge.stepped(by: 1) == .extraLarge)
        #expect(AnnotationSizePreset.small.stepped(by: -1) == .small)
        #expect(AnnotationSizePreset.small.stepped(by: 10) == .extraLarge)
    }

    // MARK: Geometry

    @Test("A rectangle drawn backwards is stored with positive size")
    func standardizedRect() {
        let annotation = ScreenshotAnnotation.rectangle(CGRect(x: 100, y: 100, width: -100, height: -100), style: style)
        #expect(annotation.rect == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    @Test("Segment annotations store their span and pad their bounds")
    func segmentBounds() {
        let arrow = ScreenshotAnnotation.arrow(start: CGPoint(x: 100, y: 50), end: CGPoint(x: 0, y: 0), style: style)
        #expect(arrow.rect == CGRect(x: 0, y: 0, width: 100, height: 50))
        #expect(arrow.bounds == CGRect(x: -12, y: -12, width: 124, height: 74))
        #expect(arrow.handles().map(\.handle) == [.arrowStart, .arrowEnd])
    }

    @Test("Freehand marks enclose their points; an empty one is zero")
    func freehandRect() {
        let pen = ScreenshotAnnotation.freehand(.pen, points: [CGPoint(x: 5, y: 10), CGPoint(x: 25, y: 4), CGPoint(x: 15, y: 30)], style: style)
        #expect(pen.rect == CGRect(x: 5, y: 4, width: 20, height: 26))
        #expect(CGRect(enclosing: []) == .zero)
        #expect(pen.handles().isEmpty)
    }

    @Test("A step counter is centred on the click and never smaller than 26 points")
    func counterGeometry() {
        let counter = ScreenshotAnnotation.counter(3, center: CGPoint(x: 100, y: 100), style: style)
        #expect(counter.number == 3)
        #expect(abs(counter.rect.midX - 100) < 0.001)
        #expect(abs(counter.rect.midY - 100) < 0.001)
        #expect(ScreenshotAnnotation.counterDiameter(fontSize: 10) == 26)
        #expect(abs(ScreenshotAnnotation.counterDiameter(fontSize: 100) - 115) < 0.001)
    }

    @Test("Rectangle hit-testing allows a 10 point tolerance")
    func rectangleHits() {
        let annotation = box()
        #expect(annotation.contains(CGPoint(x: 50, y: 50)))
        #expect(annotation.contains(CGPoint(x: 105, y: 50)))
        #expect(!annotation.contains(CGPoint(x: 115, y: 50)))
    }

    @Test("Ellipse hit-testing follows the curve, not the bounding box")
    func ellipseHits() {
        let ellipse = ScreenshotAnnotation.ellipse(CGRect(x: 0, y: 0, width: 100, height: 100), style: style)
        #expect(ellipse.contains(CGPoint(x: 50, y: 50)))
        #expect(ellipse.contains(CGPoint(x: 50, y: 105)))
        #expect(!ellipse.contains(CGPoint(x: 0, y: 0)))
    }

    @Test("Line hit-testing measures distance to the segment")
    func lineHits() {
        let line = ScreenshotAnnotation.line(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0), style: style)
        #expect(line.contains(CGPoint(x: 50, y: 9)))
        #expect(!line.contains(CGPoint(x: 50, y: 11)))
        #expect(line.contains(CGPoint(x: -5, y: 0)))
        #expect(!line.contains(CGPoint(x: -20, y: 0)))
    }

    @Test("Moving shifts the rect, segment ends and freehand points together")
    func moving() {
        let delta = CGSize(width: 10, height: -5)
        #expect(box().moved(by: delta).rect == CGRect(x: 10, y: -5, width: 100, height: 100))

        let arrow = ScreenshotAnnotation.arrow(start: .zero, end: CGPoint(x: 20, y: 20), style: style).moved(by: delta)
        #expect(arrow.startPoint == CGPoint(x: 10, y: -5))
        #expect(arrow.endPoint == CGPoint(x: 30, y: 15))

        let pen = ScreenshotAnnotation.freehand(.pen, points: [.zero, CGPoint(x: 4, y: 4)], style: style).moved(by: delta)
        #expect(pen.points == [CGPoint(x: 10, y: -5), CGPoint(x: 14, y: -1)])
        #expect(pen.id == pen.moved(by: .zero).id)
    }

    @Test("Resizing by a corner moves that corner and keeps the opposite one fixed")
    func resizing() {
        let grown = box().resized(handle: .bottomTrailing, to: CGPoint(x: 150, y: -20))
        #expect(grown.rect == CGRect(x: 0, y: -20, width: 150, height: 120))

        let shrunk = box().resized(handle: .topTrailing, to: CGPoint(x: 5, y: 5))
        #expect(shrunk.rect == CGRect(x: 0, y: 0, width: 20, height: 20))
    }

    @Test("Resizing a segment moves one end and refreshes its rect")
    func resizingSegment() {
        let arrow = ScreenshotAnnotation.arrow(start: .zero, end: CGPoint(x: 50, y: 50), style: style)
        let resized = arrow.resized(handle: .arrowEnd, to: CGPoint(x: 10, y: 10))
        #expect(resized.startPoint == .zero)
        #expect(resized.endPoint == CGPoint(x: 10, y: 10))
        #expect(resized.rect == CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    // MARK: Constraints

    @Test("Shift snaps a segment to the nearest 45 degrees and keeps its length")
    func snapping() {
        let flat = AnnotationConstraint.snappedSegmentEnd(start: .zero, end: CGPoint(x: 100, y: 10))
        #expect(abs(flat.y) < 0.001)
        #expect(abs(flat.x - hypot(100, 10)) < 0.001)

        let diagonal = AnnotationConstraint.snappedSegmentEnd(start: .zero, end: CGPoint(x: 10, y: 9))
        #expect(abs(diagonal.x - diagonal.y) < 0.001)
        #expect(abs(hypot(diagonal.x, diagonal.y) - hypot(10, 9)) < 0.001)

        #expect(AnnotationConstraint.snappedSegmentEnd(start: .zero, end: .zero) == .zero)
    }

    @Test("Shift makes a drag square, anchored at the start in any direction")
    func squares() {
        #expect(AnnotationConstraint.squareRect(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 60, y: 30))
                == CGRect(x: 10, y: 10, width: 50, height: 50))
        #expect(AnnotationConstraint.squareRect(start: CGPoint(x: 10, y: 10), end: CGPoint(x: -40, y: 5))
                == CGRect(x: -40, y: -40, width: 50, height: 50))
    }

    // MARK: Session history

    @Test("A new session has nothing to undo and counts as unsaved until committed")
    func freshSession() {
        let session = session()
        #expect(!session.canUndo)
        #expect(!session.canRedo)
        #expect(session.currentSnapshot == .empty)
        #expect(session.hasUnsavedChanges)

        session.recordCommit(itemID: UUID())
        #expect(!session.hasUnsavedChanges)
        session.commit(snapshot: snapshot(box()))
        #expect(session.hasUnsavedChanges)
        session.undo()
        #expect(!session.hasUnsavedChanges)
    }

    @Test("Undo and redo walk the history; a new commit drops the redo branch")
    func undoRedo() {
        let session = session()
        session.commit(snapshot: snapshot(box(0)))
        session.commit(snapshot: snapshot(box(0), box(200)))
        #expect(session.currentSnapshot.annotations.count == 2)

        session.undo()
        #expect(session.currentSnapshot.annotations.count == 1)
        #expect(session.canRedo)
        session.redo()
        #expect(session.currentSnapshot.annotations.count == 2)

        session.undo()
        session.commit(snapshot: snapshot(box(500)))
        #expect(!session.canRedo)
        #expect(session.history.count == 3)
    }

    @Test("History is capped at 100 snapshots, keeping the newest")
    func historyCap() {
        let session = session()
        for index in 0..<105 {
            session.commit(snapshot: snapshot(box(Double(index))))
        }
        #expect(session.history.count == 100)
        #expect(session.historyIndex == 99)
        #expect(session.currentSnapshot.annotations.first?.rect.minX == 104)
    }

    @Test("Undo clears a selection that no longer exists")
    func selectionClearedByUndo() {
        let session = session()
        let mark = box()
        session.commit(snapshot: snapshot(mark))
        session.selectedAnnotationID = mark.id
        session.undo()
        #expect(session.selectedAnnotationID == nil)
    }

    @Test("Deleting the selection is one undoable step")
    func deleteSelection() {
        let session = session()
        let mark = box()
        session.commit(snapshot: snapshot(mark))
        session.selectedAnnotationID = mark.id
        session.deleteSelectedAnnotation()
        #expect(session.currentSnapshot.annotations.isEmpty)
        #expect(session.selectedAnnotationID == nil)
        session.undo()
        #expect(session.currentSnapshot.annotations.count == 1)

        let before = session.history.count
        session.deleteSelectedAnnotation()
        #expect(session.history.count == before)
    }

    @Test("The step counter continues after the highest number")
    func counterNumbering() {
        let session = session()
        #expect(session.nextCounterNumber == 1)
        session.commit(snapshot: snapshot(
            .counter(1, center: .zero, style: style),
            .counter(3, center: CGPoint(x: 50, y: 50), style: style),
            box()
        ))
        #expect(session.nextCounterNumber == 4)
    }

    @Test("Updating the selection commits an edit; with none selected it does nothing")
    func updateSelection() {
        let session = session()
        let mark = box()
        session.commit(snapshot: snapshot(mark))
        let before = session.history.count

        session.updateSelectedAnnotation { $0.lineWidth = 16 }
        #expect(session.history.count == before)

        session.selectedAnnotationID = mark.id
        session.updateSelectedAnnotation { $0.lineWidth = 16 }
        #expect(session.history.count == before + 1)
        #expect(session.currentSnapshot.annotations.first?.lineWidth == 16)
    }

    @Test("Repeated nudges of one mark are one undo step; any other edit starts a new one")
    func nudgeCoalescing() {
        let session = session()
        let mark = box()
        session.commit(snapshot: snapshot(mark))
        session.selectedAnnotationID = mark.id

        session.nudgeSelectedAnnotation(by: CGSize(width: 1, height: 0))
        session.nudgeSelectedAnnotation(by: CGSize(width: 1, height: 0))
        #expect(session.history.count == 3)
        #expect(session.currentSnapshot.annotations.first?.rect.minX == 2)
        session.undo()
        #expect(session.currentSnapshot.annotations.first?.rect.minX == 0)
        session.redo()

        session.updateSelectedAnnotation { $0.lineWidth = 10 }
        session.nudgeSelectedAnnotation(by: CGSize(width: 1, height: 0))
        #expect(session.history.count == 5)
    }

    @Test("Duplicating for editing copies the current state with a fresh history")
    func duplicate() {
        let session = session()
        session.commit(snapshot: snapshot(box()))
        session.recordCommit(itemID: UUID())

        let copy = session.duplicateForEditing()
        #expect(copy.currentSnapshot == session.currentSnapshot)
        #expect(copy.history.count == 1)
        #expect(!copy.canUndo)
        #expect(copy.committedItemID == session.committedItemID)
        #expect(!copy.hasUnsavedChanges)
    }

    @Test("The visible rect is the whole canvas until a crop is committed")
    func visibleRect() {
        let session = session()
        let crop = CGRect(x: 10, y: 10, width: 50, height: 50)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: crop, annotations: []))
        #expect(session.visibleImageRect == crop)
        session.undo()
        #expect(session.visibleImageRect == .zero)
    }

    // MARK: Zoom and viewport mapping

    @Test("Zoom stepping walks discrete steps and clamps at bounds")
    func zoomSteppingAndClamping() {
        #expect(EditorZoom.clamped(0.01) == EditorZoom.minZoom)
        #expect(EditorZoom.clamped(25.0) == EditorZoom.maxZoom)
        #expect(EditorZoom.clamped(.nan) == EditorZoom.defaultZoom)
        #expect(EditorZoom.clamped(.infinity) == EditorZoom.defaultZoom)

        #expect(EditorZoom.steppedIn(from: 1.0) == 1.25)
        #expect(EditorZoom.steppedIn(from: 1.37) == 1.5)
        #expect(EditorZoom.steppedIn(from: EditorZoom.maxZoom) == EditorZoom.maxZoom)
        #expect(!EditorZoom.canZoomIn(EditorZoom.maxZoom))

        #expect(EditorZoom.steppedOut(from: 1.0) == 0.75)
        #expect(EditorZoom.steppedOut(from: 1.37) == 1.25)
        #expect(EditorZoom.steppedOut(from: EditorZoom.minZoom) == EditorZoom.minZoom)
        #expect(!EditorZoom.canZoomOut(EditorZoom.minZoom))

        #expect(EditorZoom.formattedPercentage(0.5) == "50%")
        #expect(EditorZoom.formattedPercentage(1.0) == "100%")
        #expect(EditorZoom.formattedPercentage(4.0) == "400%")
        #expect(EditorZoom.isDefault(1.0))
        #expect(!EditorZoom.isDefault(1.25))
    }

    @Test("Pinch magnification multiplies base zoom and clamps safely")
    func pinchZoomClamping() {
        #expect(abs(EditorZoom.pinch(baseZoom: 1.0, magnification: 2.0) - 2.0) < 0.0001)
        #expect(abs(EditorZoom.pinch(baseZoom: 2.0, magnification: 0.25) - 0.5) < 0.0001)
        #expect(EditorZoom.pinch(baseZoom: 4.0, magnification: 5.0) == EditorZoom.maxZoom)
        #expect(EditorZoom.pinch(baseZoom: 0.5, magnification: 0.1) == EditorZoom.minZoom)
        #expect(EditorZoom.pinch(baseZoom: 1.5, magnification: 0) == 1.5)
        #expect(EditorZoom.pinch(baseZoom: 1.5, magnification: -2) == 1.5)
        #expect(EditorZoom.pinch(baseZoom: 1.5, magnification: .nan) == 1.5)
    }

    @Test("Zoom keyboard shortcuts decode Cmd+, Cmd=, Cmd-, Cmd0 and numpad variants")
    func zoomKeyboardCommands() {
        #expect(EditorZoom.command(forKeyCode: 24, characters: "=", modifiers: [.command]) == .zoomIn)
        #expect(EditorZoom.command(forKeyCode: 24, characters: "+", modifiers: [.command, .shift]) == .zoomIn)
        #expect(EditorZoom.command(forKeyCode: 24, characters: "=", modifiers: [.command, .shift]) == .zoomIn)
        #expect(EditorZoom.command(forKeyCode: 69, characters: "+", modifiers: [.command, .numericPad]) == .zoomIn)
        #expect(EditorZoom.command(forKeyCode: 27, characters: "-", modifiers: [.command]) == .zoomOut)
        #expect(EditorZoom.command(forKeyCode: 78, characters: "-", modifiers: [.command, .numericPad]) == .zoomOut)
        #expect(EditorZoom.command(forKeyCode: 29, characters: "0", modifiers: [.command]) == .reset)
        #expect(EditorZoom.command(forKeyCode: 82, characters: "0", modifiers: [.command, .numericPad]) == .reset)
        #expect(EditorZoom.command(forKeyCode: 24, characters: "=", modifiers: []) == nil)
        #expect(EditorZoom.command(forKeyCode: 24, characters: "=", modifiers: [.command, .option]) == nil)
    }

    @Test("Viewport and canvas coordinates round-trip across 50%, 100%, 200%, and 400% zoom with offsets")
    func bidirectionalCoordinateMapping() {
        let viewport = CGSize(width: 800, height: 600)
        let croppedImage = CGRect(x: 120, y: 80, width: 800, height: 400)
        let scrollOffset = CGPoint(x: 175, y: 95)
        let samplePoints = [
            CGPoint(x: 120, y: 80),
            CGPoint(x: 920, y: 480),
            CGPoint(x: 520, y: 280),
            CGPoint(x: 245.5, y: 392.25)
        ]

        for zoom in [CGFloat(0.5), 1.0, 2.0, 4.0] {
            let transform = EditorViewportTransform(
                viewportSize: viewport,
                visibleImageRect: croppedImage,
                zoom: zoom,
                padding: 12
            )

            #expect(transform.isScrollable == (zoom > 1.0))

            for point in samplePoints {
                let display = transform.toDisplayPoint(point)
                let backFromContent = transform.toImagePoint(display)
                #expect(abs(backFromContent.x - point.x) < 0.0001)
                #expect(abs(backFromContent.y - point.y) < 0.0001)

                let viewportPoint = transform.toViewportPoint(fromImage: point, scrollOffset: scrollOffset)
                let backFromViewport = transform.toImagePoint(fromViewport: viewportPoint, scrollOffset: scrollOffset)
                #expect(abs(backFromViewport.x - point.x) < 0.0001)
                #expect(abs(backFromViewport.y - point.y) < 0.0001)
            }

            let rect = CGRect(x: 200, y: 150, width: 160, height: 90)
            let frame = transform.frameFor(imageRect: rect)
            #expect(abs(frame.width - rect.width * transform.displayScale) < 0.0001)
            #expect(abs(frame.height - rect.height * transform.displayScale) < 0.0001)
        }

        let zoomed = EditorViewportTransform(viewportSize: viewport, visibleImageRect: croppedImage, zoom: 2.0, padding: 12)
        let clampedTopLeft = zoomed.toImagePoint(CGPoint(x: -500, y: -500), clamped: true)
        #expect(abs(clampedTopLeft.x - croppedImage.minX) < 0.0001)
        #expect(abs(clampedTopLeft.y - croppedImage.maxY) < 0.0001)
    }

    @Test("Hit-testing scales tolerance inversely with zoom and selects the nearest handle")
    func zoomAwareHitTesting() {
        let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
        let rectAnnotation = box(100, 100, 100)

        let zoomedIn = EditorViewportTransform(viewportSize: CGSize(width: 800, height: 600), visibleImageRect: visible, zoom: 4.0)
        #expect(abs(zoomedIn.hitTolerance(screenPoints: 10) - 2.5) < 0.0001)
        #expect(zoomedIn.hitHandle(at: CGPoint(x: 102, y: 200), in: rectAnnotation)?.handle == .topLeading)
        #expect(zoomedIn.hitHandle(at: CGPoint(x: 106, y: 200), in: rectAnnotation) == nil)
        #expect(zoomedIn.hitAnnotation(at: CGPoint(x: 201.5, y: 150), in: [rectAnnotation])?.id == rectAnnotation.id)
        #expect(zoomedIn.hitAnnotation(at: CGPoint(x: 205, y: 150), in: [rectAnnotation]) == nil)

        let zoomedOut = EditorViewportTransform(viewportSize: CGSize(width: 800, height: 600), visibleImageRect: visible, zoom: 0.5)
        #expect(abs(zoomedOut.hitTolerance(screenPoints: 10) - 20) < 0.0001)
        #expect(zoomedOut.hitHandle(at: CGPoint(x: 115, y: 200), in: rectAnnotation)?.handle == .topLeading)
        #expect(zoomedOut.hitAnnotation(at: CGPoint(x: 212, y: 150), in: [rectAnnotation])?.id == rectAnnotation.id)
    }

    @Test("Crop rect clamping keeps constrained and freeform crops inside visible bounds at any zoom")
    func cropRectClampingAtNon100Zoom() {
        let visible = CGRect(x: 50, y: 40, width: 300, height: 200)
        let transform = EditorViewportTransform(
            viewportSize: CGSize(width: 600, height: 400),
            visibleImageRect: visible,
            zoom: 3.0,
            padding: 12
        )

        let startContent = transform.toDisplayPoint(CGPoint(x: 280, y: 180))
        let beyondRightEdge = CGPoint(x: transform.displayRect.maxX + 200, y: transform.displayRect.minY - 100)
        let startImage = transform.toImagePoint(startContent)
        let endImage = transform.toImagePoint(beyondRightEdge)

        let freeform = transform.clampedCropRect(from: startImage, to: endImage, constrained: false)
        #expect(visible.contains(freeform))
        #expect(abs(freeform.minX - 280) < 0.0001)
        #expect(abs(freeform.maxX - visible.maxX) < 0.0001)
        #expect(abs(freeform.maxY - visible.maxY) < 0.0001)

        let square = transform.clampedCropRect(from: CGPoint(x: 280, y: 200), to: CGPoint(x: 340, y: 100), constrained: true)
        #expect(visible.contains(square))
        #expect(abs(square.maxX - visible.maxX) < 0.0001)
    }
}
#endif
