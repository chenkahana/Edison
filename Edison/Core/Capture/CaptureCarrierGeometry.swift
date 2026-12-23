import CoreGraphics
import Foundation

// MARK: - CaptureCarrierGeometry
//
// Coordinate math for the capture carrier (CK-247, motion slice E1): one captured image travels
// selection -> floating thumbnail -> editor canvas. This file is pure geometry with no AppKit or
// SwiftUI calls, so every rule the carrier relies on is pinned by deterministic tests
// (`CaptureCarrierGeometryTests`).
//
// Spaces used below:
// - Global AppKit: bottom-left origin, points, all displays. Selections and thumbnail frames use it.
// - Display-local, bottom-left: the overlay window covers one display's frame, so a global rect becomes
//   `rect - displayFrame.origin` in the overlay's own layer. Captured image pixels are top-down; that
//   flip stays in `CaptureGeometry.pixelRect`.
// - Canvas: the editor canvas's own space (top-left origin, points), as used by
//   `EditorViewportTransform`.
//
// Ownership: `CaptureCoordinator` owns capture state; `CaptureThumbnail` owns the thumbnail panel and
// reads its size and margin from here. The carrier overlay, when it lands, is owned by the coordinator
// and only asks this file for frames.

enum CaptureCarrierGeometry {
    /// Thumbnail width, margin from the visible frame, and the tallest the thumbnail may get, as a
    /// multiple of its width. `CaptureThumbnail` uses these values, so the carrier lands on the frame
    /// the thumbnail really shows.
    static let thumbnailWidth: CGFloat = 200
    static let thumbnailMargin: CGFloat = 20
    static let thumbnailMaxHeightRatio: CGFloat = 1.5

    /// A selection whose shorter side is under this starts at thumbnail size instead of its own size.
    static let minimumStartSide: CGFloat = 40

    // MARK: Thumbnail

    /// Size of the floating thumbnail for an image of `imageSize`, or nil when the image has no area.
    static func thumbnailSize(imageSize: CGSize) -> CGSize? {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let height = min(
            thumbnailWidth * imageSize.height / imageSize.width,
            thumbnailWidth * thumbnailMaxHeightRatio
        )
        return CGSize(width: thumbnailWidth, height: height)
    }

    /// The thumbnail's frame in global AppKit space: bottom-right of the display's visible frame
    /// (clear of the menu bar, Dock and notch area), inset by `thumbnailMargin`.
    static func thumbnailFrame(visibleFrame: CGRect, imageSize: CGSize) -> CGRect? {
        guard let size = thumbnailSize(imageSize: imageSize) else { return nil }
        return CGRect(
            x: visibleFrame.maxX - size.width - thumbnailMargin,
            y: visibleFrame.minY + thumbnailMargin,
            width: size.width,
            height: size.height
        )
    }

    // MARK: Carrier start

    /// Where the carrier starts, in global AppKit space. Normally the selection itself, so the first
    /// frame shows the same pixels under it. When the shorter side is under `minimumStartSide`, the
    /// carrier starts at thumbnail size, centred on the selection. It never shrinks a selection, so a
    /// long thin strip keeps its own size.
    static func startFrame(selection: CGRect) -> CGRect {
        let rect = selection.standardized
        guard min(rect.width, rect.height) < minimumStartSide,
              rect.width > 0, rect.height > 0,
              let thumbnail = thumbnailSize(imageSize: rect.size) else {
            return rect
        }
        let size = CGSize(width: max(rect.width, thumbnail.width), height: max(rect.height, thumbnail.height))
        return CGRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    // MARK: Display-local conversion

    /// `rect` (global AppKit) expressed in the overlay layer of the display at `displayFrame`:
    /// origin at the display's bottom-left, so the overlay's own coordinates are `rect - origin`.
    static func overlayLocalRect(_ rect: CGRect, displayFrame: CGRect) -> CGRect {
        rect.standardized.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY)
    }

    /// Scale of the carrier's layer contents: cropped pixels per point of the selection. A Retina
    /// display gives 2.0 and a 1x display 1.0; the carrier draws the same pixels at the same size.
    static func carrierContentsScale(cropPixelWidth: Int, selectionPointWidth: CGFloat) -> CGFloat {
        guard cropPixelWidth > 0, selectionPointWidth > 0 else { return 1 }
        return CGFloat(cropPixelWidth) / selectionPointWidth
    }

    // MARK: Editor

    /// The editor canvas's fitted image rectangle in canvas space at zoom `zoom`, with `padding` on each
    /// side, as the editor draws it at zero scroll offset. Uses `EditorViewportTransform`, the transform
    /// the editor draws with, so the carrier and the canvas can't disagree.
    static func editorFittedRect(
        imageSize: CGSize,
        canvasSize: CGSize,
        zoom: CGFloat = EditorZoom.defaultZoom,
        padding: CGFloat
    ) -> CGRect {
        let transform = EditorViewportTransform(
            viewportSize: canvasSize,
            visibleImageRect: CGRect(origin: .zero, size: imageSize),
            zoom: zoom,
            padding: padding
        )
        return transform.displayRect
    }

    /// Moves a canvas-space rect into window space, given the canvas's origin inside the window.
    static func windowRect(_ canvasRect: CGRect, canvasOriginInWindow: CGPoint) -> CGRect {
        canvasRect.offsetBy(dx: canvasOriginInWindow.x, dy: canvasOriginInWindow.y)
    }
}

// MARK: - CaptureCarrierPlan
//
// Decisions the coordinator makes before any motion starts. Kept pure so the Reduce Motion fallback and
// the cross-display skip are pinned by deterministic tests (`CaptureCarrierGeometryTests`).

enum CaptureCarrierPlan {
    enum Route: Equatable {
        /// The carrier lifts and travels on its display.
        case carrier
        /// Nothing travels: the thumbnail or editor fades in, opacity only.
        case fadeOnly
    }

    /// Reduce Motion: nothing travels. A missing start rect or a target on another display (a screen or
    /// display change) also falls back to the fade, so the carrier never draws off its own display.
    static func route(reduceMotion: Bool, startAvailable: Bool, targetOnSameDisplay: Bool) -> Route {
        guard !reduceMotion, startAvailable, targetOnSameDisplay else { return .fadeOnly }
        return .carrier
    }

    /// The carrier draws on one display. A target that straddles two, or sits on another, gets a fade.
    static func canTravel(to target: CGRect, on displayFrame: CGRect) -> Bool {
        displayFrame.contains(target)
    }

    /// Carrier lift and travel durations (spec: lift 0.12 s, emphasis travel 0.28 s).
    static let liftDuration: TimeInterval = 0.12
    static let travelDuration: TimeInterval = 0.28

    /// Opacity-only fade for the Reduce Motion flow and for fallbacks.
    static let fadeInDuration: TimeInterval = 0.2
    /// The editor fades in over the last part of the travel, so it is there when the carrier lands.
    static let chromeFadeDuration: TimeInterval = 0.12
    static let editorRevealDelay: TimeInterval = travelDuration - chromeFadeDuration
    /// Permission and failure HUD fade in and out, instead of cutting.
    static let messageHUDFadeDuration: TimeInterval = 0.15
    /// Editor close.
    static let editorCloseFadeDuration: TimeInterval = 0.15
}

// MARK: - CarrierTiming
//
// The carrier's travel curve, evaluated in pure code so its no-overshoot property is tested, not assumed.
//
// Tradeoff (documented, not silently chosen): the approved token is HubTheme.Anim.spring (response 0.32,
// damping fraction 0.82), and the approved motion must not overshoot. An underdamped spring at 0.82
// overshoots by `springOvershootFraction(0.82)`, about 1.1% of the travel. Removing that overshoot needs
// either a critically damped spring (damping fraction 1.0, a change to the approved token) or a bounded
// curve that is not a spring. The carrier takes the second option: a monotone cubic bezier over the
// approved 0.28 s. It keeps the approved duration and has no overshoot, but it has no spring velocity, so a
// retarget mid-travel starts from the current position with a fresh curve.

enum CarrierTiming {
    /// cubic-bezier(0.33, 1, 0.68, 1) over `CaptureCarrierPlan.travelDuration`. Both y control points lie in
    /// 0...1 and the endpoints are (0,0) and (1,1), so progress is monotone and never exceeds 1.
    static let travelX1 = 0.33
    static let travelY1 = 1.0
    static let travelX2 = 0.68
    static let travelY2 = 1.0

    /// Eased progress in 0...1 for elapsed `time` in 0...1 of the duration.
    static func progress(at time: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let t = min(max(time, 0), 1)
        func coordinate(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - s
            return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s
        }
        // x(s) is monotone for control x values in 0...1, so bisection finds the parameter for `t`.
        var low = 0.0
        var high = 1.0
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if coordinate(middle, x1, x2) < t { low = middle } else { high = middle }
        }
        return coordinate((low + high) / 2, y1, y2)
    }

    static func travelProgress(at time: Double) -> Double {
        progress(at: time, x1: travelX1, y1: travelY1, x2: travelX2, y2: travelY2)
    }

    /// The approved spring token for the comparison only: response 0.32 s, damping fraction 0.82, mass 1.
    static let springResponse: Double = 0.32
    static let springDampingFraction: Double = 0.82
    static var springStiffness: Double { pow(2 * Double.pi / springResponse, 2) }
    static var springDamping: Double { 2 * springDampingFraction * springStiffness.squareRoot() }

    /// Fraction of the travel that an underdamped spring overshoots by: exp(-pi * z / sqrt(1 - z^2)).
    /// Zero at or above critical damping (z >= 1).
    static func springOvershootFraction(dampingFraction z: Double) -> Double {
        guard z < 1 else { return 0 }
        return exp(-Double.pi * z / (1 - z * z).squareRoot())
    }
}
