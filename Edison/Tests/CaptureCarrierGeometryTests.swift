import CoreGraphics

#if canImport(Testing)
import Testing
@testable import Edison

/// Deterministic geometry for the capture carrier (CK-247, E1): selection -> thumbnail -> editor.
///
/// Every expected value is worked out by hand from the rules in `CaptureCarrierGeometry`, not copied from
/// the output. Displays are described in global AppKit space (bottom-left origin, points):
/// - primary Retina: frame 0,0 1440x900, image 2880 px wide (2x), visible frame excludes a 25 pt menu bar
/// - secondary 1x display left of and above the primary: frame -1920,180 1920x1080, image 1920 px wide
/// - notched display: frame 0,0 1512x982, visible frame 0,0 1512x944 (38 pt menu bar and notch band)
struct CaptureCarrierGeometryTests {
    private let primaryFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let primaryVisible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let secondaryFrame = CGRect(x: -1920, y: 180, width: 1920, height: 1080)
    private let secondaryVisible = CGRect(x: -1920, y: 180, width: 1920, height: 1055)

    /// Rects in these tests differ only by float rounding, so compare within a tolerance.
    private func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.001) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    // MARK: Thumbnail

    @Test("Thumbnail keeps the 200 pt width and the image aspect ratio")
    func thumbnailKeepsAspect() {
        // 1600x900 -> height 200 * 900 / 1600 = 112.5
        let size = CaptureCarrierGeometry.thumbnailSize(imageSize: CGSize(width: 1600, height: 900))
        #expect(size == CGSize(width: 200, height: 112.5))
    }

    @Test("Thumbnail height is capped at 1.5 times its width for tall captures")
    func thumbnailHeightIsCapped() {
        // 800x2000 -> 500 uncapped, capped at 300
        let size = CaptureCarrierGeometry.thumbnailSize(imageSize: CGSize(width: 800, height: 2000))
        #expect(size == CGSize(width: 200, height: 300))
    }

    @Test("An image with no area has no thumbnail")
    func emptyImageHasNoThumbnail() {
        #expect(CaptureCarrierGeometry.thumbnailSize(imageSize: .zero) == nil)
        #expect(CaptureCarrierGeometry.thumbnailFrame(visibleFrame: primaryVisible, imageSize: CGSize(width: 0, height: 900)) == nil)
    }

    @Test("Thumbnail sits bottom-right of the primary visible frame, 20 pt inset")
    func thumbnailOnPrimaryDisplay() {
        // x = 1440 - 200 - 20 = 1220, y = 0 + 20 = 20
        let frame = CaptureCarrierGeometry.thumbnailFrame(visibleFrame: primaryVisible, imageSize: CGSize(width: 1600, height: 900))
        #expect(frame.map { near($0, CGRect(x: 1220, y: 20, width: 200, height: 112.5)) } == true)
    }

    @Test("Thumbnail on a secondary display at negative coordinates lands on that display, not the primary")
    func thumbnailOnSecondaryDisplay() {
        // maxX = -1920 + 1920 = 0, so x = 0 - 200 - 20 = -220; y = 180 + 20 = 200
        let frame = CaptureCarrierGeometry.thumbnailFrame(visibleFrame: secondaryVisible, imageSize: CGSize(width: 1600, height: 900))
        #expect(frame.map { near($0, CGRect(x: -220, y: 200, width: 200, height: 112.5)) } == true)
    }

    @Test("Thumbnail stays inside the visible frame on a notched display (menu bar and notch excluded)")
    func thumbnailStaysInVisibleFrame() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let frame = CaptureCarrierGeometry.thumbnailFrame(visibleFrame: visible, imageSize: CGSize(width: 600, height: 400))
        #expect(frame != nil)
        #expect(frame.map { visible.contains($0) } == true)
        // Height 200 * 400 / 600 = 133.33...
        #expect(frame.map { abs($0.height - 400.0 / 3.0) < 0.001 } == true)
    }

    // MARK: Carrier start

    @Test("A selection of at least 40 pt on its short side starts exactly at the selection")
    func largeSelectionStartsAtSelection() {
        let selection = CGRect(x: 100, y: 100, width: 300, height: 200)
        #expect(near(CaptureCarrierGeometry.startFrame(selection: selection), selection))
    }

    @Test("A selection dragged right-to-left or top-to-bottom is standardised before use")
    func flippedSelectionIsStandardised() {
        let flipped = CGRect(x: 400, y: 300, width: -300, height: -200)
        #expect(near(CaptureCarrierGeometry.startFrame(selection: flipped), CGRect(x: 100, y: 100, width: 300, height: 200)))
    }

    @Test("A small square selection starts at thumbnail size, centred on the selection")
    func smallSquareScalesToThumbnail() {
        // 10x20 -> thumbnail size 200 x min(400, 300) = 200 x 300; centre (505, 510) -> origin (405, 360)
        let frame = CaptureCarrierGeometry.startFrame(selection: CGRect(x: 500, y: 500, width: 10, height: 20))
        #expect(near(frame, CGRect(x: 405, y: 360, width: 200, height: 300)))
    }

    @Test("A tiny selection at the origin starts at thumbnail size and may extend below zero")
    func tinySelectionAtOrigin() {
        // 4x4 -> thumbnail 200x200; centre (2, 2) -> origin (-98, -98)
        let frame = CaptureCarrierGeometry.startFrame(selection: CGRect(x: 0, y: 0, width: 4, height: 4))
        #expect(near(frame, CGRect(x: -98, y: -98, width: 200, height: 200)))
    }

    @Test("A thin strip keeps its own size: the carrier never shrinks a selection")
    func thinStripIsNotShrunk() {
        let strip = CGRect(x: 100, y: 100, width: 300, height: 20)
        #expect(near(CaptureCarrierGeometry.startFrame(selection: strip), strip))
    }

    @Test("A selection in the menu-bar band starts where it is, unclipped")
    func menuBarBandSelectionIsNotClipped() {
        let band = CGRect(x: 0, y: 875, width: 400, height: 25)
        #expect(near(CaptureCarrierGeometry.startFrame(selection: band), band))
    }

    @Test("Full-screen capture starts at full screen, on the primary and on a secondary display")
    func fullScreenStartsAtFullScreen() {
        #expect(near(CaptureCarrierGeometry.startFrame(selection: primaryFrame), primaryFrame))
        #expect(near(CaptureCarrierGeometry.startFrame(selection: secondaryFrame), secondaryFrame))
    }

    // MARK: Display-local and pixel conversion

    @Test("Global selection becomes overlay-local on a display at negative coordinates")
    func overlayLocalOnSecondaryDisplay() {
        // (-1820 + 1920, 300 - 180) = (100, 120); size unchanged
        let local = CaptureCarrierGeometry.overlayLocalRect(
            CGRect(x: -1820, y: 300, width: 400, height: 200),
            displayFrame: secondaryFrame
        )
        #expect(near(local, CGRect(x: 100, y: 120, width: 400, height: 200)))
    }

    @Test("Retina crop: selection maps to 2x pixels and the carrier's contents scale is 2")
    func retinaCropAndScale() {
        let selection = CGRect(x: 100, y: 100, width: 300, height: 200)
        // x = 100*2 = 200; y = (900 - 300)*2 = 1200; 600x400 px
        let crop = CaptureGeometry.pixelRect(of: selection, inDisplayFrame: primaryFrame, imageWidth: 2880)
        #expect(near(crop, CGRect(x: 200, y: 1200, width: 600, height: 400)))
        #expect(CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: Int(crop.width), selectionPointWidth: 300) == 2.0)
    }

    @Test("Secondary 1x display: contents scale is 1 and the pixel crop matches the local rect")
    func secondaryDisplayScaleMatchesLocalRect() {
        let selection = CGRect(x: -1820, y: 300, width: 400, height: 200)
        // x = -1820 + 1920 = 100; y = (1260 - 500) = 760; 400x200 px
        let crop = CaptureGeometry.pixelRect(of: selection, inDisplayFrame: secondaryFrame, imageWidth: 1920)
        #expect(near(crop, CGRect(x: 100, y: 760, width: 400, height: 200)))
        #expect(CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: Int(crop.width), selectionPointWidth: 400) == 1.0)

        // The overlay-local rect (bottom-left) and the pixel crop (top-down) describe the same place:
        // top-down y = displayHeight - (localMinY + height) = 1080 - (120 + 200) = 760.
        let local = CaptureCarrierGeometry.overlayLocalRect(selection, displayFrame: secondaryFrame)
        #expect(crop.minY == secondaryFrame.height - (local.minY + local.height))
    }

    @Test("Zero-width crop falls back to scale 1 rather than dividing by zero")
    func zeroCropFallsBack() {
        #expect(CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: 0, selectionPointWidth: 300) == 1)
        #expect(CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: 600, selectionPointWidth: 0) == 1)
    }

    // MARK: Editor fitted rect

    @Test("Editor fit: 800x600 in a 900x700 canvas with 12 pt padding")
    func editorFitsWithPadding() {
        // usable 876x676; fit = min(876/800, 676/600) = 1.095; scaled 876x657
        // displayRect x = (900 - 876)/2 = 12; y = (700 - 657)/2 = 21.5
        let rect = CaptureCarrierGeometry.editorFittedRect(
            imageSize: CGSize(width: 800, height: 600),
            canvasSize: CGSize(width: 900, height: 700),
            padding: 12
        )
        #expect(near(rect, CGRect(x: 12, y: 21.5, width: 876, height: 657)))
    }

    @Test("Editor fit caps the baseline scale at 2x so small captures are not soft")
    func editorFitCapsAtTwo() {
        // fit = min(876/100, 676/100, 2) = 2; scaled 200x200; x = 350, y = 250
        let rect = CaptureCarrierGeometry.editorFittedRect(
            imageSize: CGSize(width: 100, height: 100),
            canvasSize: CGSize(width: 900, height: 700),
            padding: 12
        )
        #expect(near(rect, CGRect(x: 350, y: 250, width: 200, height: 200)))
    }

    @Test("Editor fit at zoom 2 multiplies the fit scale, centred in the scrollable content")
    func editorFitAtZoomTwo() {
        // fit 1.095 * 2 = 2.19; scaled 1752x1314; content 1776x1338; origin (12, 12)
        let rect = CaptureCarrierGeometry.editorFittedRect(
            imageSize: CGSize(width: 800, height: 600),
            canvasSize: CGSize(width: 900, height: 700),
            zoom: 2,
            padding: 12
        )
        #expect(near(rect, CGRect(x: 12, y: 12, width: 1752, height: 1314)))
    }

    @Test("A target that straddles two displays, or sits on the other one, fades instead of travelling")
    func straddlingTargetFades() {
        let left = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        #expect(CaptureCarrierPlan.canTravel(to: CGRect(x: 400, y: 200, width: 900, height: 600), on: left))
        #expect(!CaptureCarrierPlan.canTravel(to: CGRect(x: 1500, y: 200, width: 900, height: 600), on: left))
        #expect(!CaptureCarrierPlan.canTravel(to: CGRect(x: 2000, y: 200, width: 900, height: 600), on: left))
    }

    @Test("Canvas-to-window offset places the fitted rect in window space")
    func canvasRectToWindow() {
        let canvasRect = CGRect(x: 12, y: 58, width: 876, height: 584)
        let windowed = CaptureCarrierGeometry.windowRect(canvasRect, canvasOriginInWindow: CGPoint(x: 20, y: 40))
        #expect(near(windowed, CGRect(x: 32, y: 98, width: 876, height: 584)))
    }

    // MARK: End to end: selection -> thumbnail -> editor

    @Test("Retina selection carries one consistent frame from selection to thumbnail to editor")
    func selectionThumbnailEditorChain() {
        let selection = CGRect(x: 100, y: 100, width: 300, height: 200)
        let crop = CaptureGeometry.pixelRect(of: selection, inDisplayFrame: primaryFrame, imageWidth: 2880)
        let imageSize = crop.size // the cropped image in pixels, as the editor and thumbnail receive it

        // 1. Start: the carrier starts at the selection, and its local rect matches the top-down pixel crop.
        let start = CaptureCarrierGeometry.startFrame(selection: selection)
        #expect(near(start, selection))
        let local = CaptureCarrierGeometry.overlayLocalRect(start, displayFrame: primaryFrame)
        #expect(local.minX * 2 == crop.minX)
        #expect(crop.minY == primaryFrame.height * 2 - (local.minY + local.height) * 2)

        // 2. Thumbnail: 600x400 -> 200 x 133.33 at (1220, 20) on the primary visible frame.
        let thumbnail = CaptureCarrierGeometry.thumbnailFrame(visibleFrame: primaryVisible, imageSize: imageSize)
        #expect(thumbnail.map { near($0, CGRect(x: 1220, y: 20, width: 200, height: 400.0 / 3.0)) } == true)

        // 3. Editor: fit 600x400 into 900x700 with 12 pt padding, scale 1.46 -> 876x584, origin (12, 58).
        let fitted = CaptureCarrierGeometry.editorFittedRect(imageSize: imageSize, canvasSize: CGSize(width: 900, height: 700), padding: 12)
        #expect(near(fitted, CGRect(x: 12, y: 58, width: 876, height: 584)))
        // The fitted rect keeps the image's aspect ratio: 876 / 584 = 1.5 = 600 / 400.
        #expect(abs(fitted.width / fitted.height - imageSize.width / imageSize.height) < 0.001)
    }
}

struct CaptureCarrierPlanTests {
    @Test("Reduce Motion never starts a carrier, even when everything else is available")
    func reduceMotionIsFadeOnly() {
        #expect(CaptureCarrierPlan.route(reduceMotion: true, startAvailable: true, targetOnSameDisplay: true) == .fadeOnly)
    }

    @Test("A missing start rect falls back to fade")
    func missingStartIsFadeOnly() {
        #expect(CaptureCarrierPlan.route(reduceMotion: false, startAvailable: false, targetOnSameDisplay: true) == .fadeOnly)
    }

    @Test("A target on another display skips the carrier and fades instead")
    func crossDisplayTargetIsFadeOnly() {
        #expect(CaptureCarrierPlan.route(reduceMotion: false, startAvailable: true, targetOnSameDisplay: false) == .fadeOnly)
    }

    @Test("Normal motion with a start and a same-display target runs the carrier")
    func normalMotionRunsCarrier() {
        #expect(CaptureCarrierPlan.route(reduceMotion: false, startAvailable: true, targetOnSameDisplay: true) == .carrier)
    }

    @Test("Spec durations: fallback fade 0.2 s, chrome 0.12 s, HUD 0.15 s, editor close 0.15 s")
    func durations() {
        #expect(CaptureCarrierPlan.fadeInDuration == 0.2)
        #expect(CaptureCarrierPlan.chromeFadeDuration == 0.12)
        #expect(CaptureCarrierPlan.messageHUDFadeDuration == 0.15)
        #expect(CaptureCarrierPlan.editorCloseFadeDuration == 0.15)
    }
}
struct CarrierTimingTests {
    @Test("Travel curve starts at 0, ends at 1, and is monotone with no overshoot")
    func travelCurveIsBoundedAndMonotone() {
        #expect(abs(CarrierTiming.travelProgress(at: 0)) < 1e-9)
        #expect(abs(CarrierTiming.travelProgress(at: 1) - 1) < 1e-9)
        var previous = -1.0
        for step in 0...400 {
            let value = CarrierTiming.travelProgress(at: Double(step) / 400)
            #expect(value <= 1 + 1e-9)
            #expect(value >= previous - 1e-9)
            previous = value
        }
    }

    @Test("Travel curve eases out: most of the distance is covered in the first half of the duration")
    func travelCurveEasesOut() {
        #expect(CarrierTiming.travelProgress(at: 0.5) > 0.8)
    }

    @Test("Approved durations: lift 0.12 s, travel 0.28 s")
    func approvedDurations() {
        #expect(CaptureCarrierPlan.liftDuration == 0.12)
        #expect(CaptureCarrierPlan.travelDuration == 0.28)
    }

    @Test("The rejected spring (damping 0.82) overshoots about 1.1%; critical damping does not")
    func springTradeoffNumbers() {
        // exp(-pi * 0.82 / sqrt(1 - 0.82^2)) = exp(-4.5) ~ 0.0111
        let overshoot = CarrierTiming.springOvershootFraction(dampingFraction: 0.82)
        #expect(overshoot > 0.010 && overshoot < 0.012)
        #expect(CarrierTiming.springOvershootFraction(dampingFraction: 1.0) == 0)
    }
}

#endif
