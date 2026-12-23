import AppKit
import QuartzCore

// MARK: - CaptureCarrier
//
// The capture carrier (CK-247, motion slice E1): one captured image that travels from the selection to
// the floating thumbnail, or from the thumbnail to the editor canvas. It lives in a transparent,
// click-through panel covering the capture's display, so no existing control is blocked while it moves.
// `sharingType = .none` keeps it out of the next capture.
//
// Only `position` and `bounds` animate, on the render server. The window frame never animates, and the
// editor is never laid out during the motion. Geometry comes from `CaptureCarrierGeometry`; whether a
// carrier runs at all is decided by `CaptureCarrierPlan` before the coordinator calls in here.
//
// Owned by `CaptureCoordinator`. Nothing else starts, moves or removes it.

@MainActor
final class CaptureCarrier {
    /// The travel curve. Production always uses `.monotoneBezier`. The two spring cases exist only so the
    /// motion comparison can measure the spring this carrier shipped with (commit 88db894) against the
    /// monotone curve, on the same layer, rects and retarget time. Nothing in the app selects them.
    enum TravelCurve: Equatable {
        case monotoneBezier
        /// Spring (response 0.32, damping fraction 0.82) with the 0.28 s duration the carrier shipped with.
        case comparisonSpringShipped
        /// The same spring run to its own settling duration.
        case comparisonSpringSettle
    }

    enum Phase: Equatable {
        case idle
        case lifting
        case traveling
        case landed
    }

    private(set) var phase: Phase = .idle
    private(set) var displayFrame: CGRect = .zero

    private var panel: NSPanel?
    /// Readable by the motion comparison (`CarrierMotionComparisonTests`); only the carrier mutates it.
    private(set) var imageLayer: CALayer?
    /// Incremented whenever the current motion is replaced or stopped, so stale completions do nothing.
    private var generation = 0
    /// Ran once when the current motion ends or is jumped to its end.
    private var pendingCompletion: (() -> Void)?

    var isActive: Bool { panel != nil }
    /// Read by tests: the overlay's capture exclusion and click-through settings.
    var panelSharingType: NSWindow.SharingType? { panel?.sharingType }
    var panelIgnoresMouseEvents: Bool? { panel?.ignoresMouseEvents }
    /// Read by the capture preflight: the overlay's window number, to look for it in ScreenCaptureKit's window list.
    var panelWindowNumber: Int? { panel?.windowNumber }
    var panelIsVisible: Bool? { panel?.isVisible }

    /// The carrier's rect right now, in global AppKit space: the presentation value while it moves. A swipe
    /// that starts mid-travel slides the thumbnail out from here.
    var currentGlobalRect: CGRect? {
        guard let layer = imageLayer else { return nil }
        let presented = layer.presentation() ?? layer
        let local = CGRect(
            x: presented.position.x - presented.bounds.width / 2,
            y: presented.position.y - presented.bounds.height / 2,
            width: presented.bounds.width,
            height: presented.bounds.height
        )
        return local.offsetBy(dx: displayFrame.minX, dy: displayFrame.minY)
    }

    // MARK: Start

    /// Puts the image on its display at `startGlobal` (global AppKit rect), before any motion.
    func begin(image: CGImage, startGlobal: CGRect, displayFrame: CGRect, contentsScale: CGFloat) {
        cancel()
        self.displayFrame = displayFrame

        let panel = NSPanel(
            contentRect: displayFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none // no system fade when it is removed
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let root = NSView(frame: NSRect(origin: .zero, size: displayFrame.size))
        root.wantsLayer = true

        let layer = CALayer()
        layer.contents = image
        layer.contentsScale = contentsScale
        layer.contentsGravity = .resize
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: -4)

        let local = CaptureCarrierGeometry.overlayLocalRect(startGlobal, displayFrame: displayFrame)
        layer.bounds = CGRect(origin: .zero, size: local.size)
        layer.position = CGPoint(x: local.midX, y: local.midY)
        root.layer?.addSublayer(layer)

        panel.contentView = root
        panel.setFrame(displayFrame, display: false)
        panel.orderFrontRegardless()

        self.panel = panel
        self.imageLayer = layer
        phase = .idle
    }

    // MARK: Motion

    /// Lift: shadow 0 -> 12 pt radius and scale 1.02 over 0.12 s. `completion` runs when the lift ends.
    func lift(completion: @escaping () -> Void) {
        guard let layer = imageLayer else { return }
        generation += 1
        let token = generation
        phase = .lifting
        pendingCompletion = nil

        CATransaction.begin()
        CATransaction.setAnimationDuration(CaptureCarrierPlan.liftDuration)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, self.phase == .lifting else { return }
                completion()
            }
        }
        layer.transform = CATransform3DMakeScale(1.02, 1.02, 1)
        layer.shadowRadius = 12
        layer.shadowOpacity = 0.35
        CATransaction.commit()
    }

    /// Travel to `targetGlobal` on the bounded curve (`CarrierTiming`). Only position and bounds are
    /// animated; the shadow and lift scale go back to rest in the same transaction. `completion` runs when
    /// the carrier lands. Calling this again retargets from wherever the carrier is now.
    func travel(toGlobal targetGlobal: CGRect, curve: TravelCurve = .monotoneBezier, completion: @escaping () -> Void) {
        guard let layer = imageLayer else { return }
        generation += 1
        let token = generation
        phase = .traveling
        pendingCompletion = completion

        let end = CaptureCarrierGeometry.overlayLocalRect(targetGlobal, displayFrame: displayFrame)
        let endCenter = CGPoint(x: end.midX, y: end.midY)
        let endBounds = CGRect(origin: .zero, size: end.size)

        let fromPosition = layer.presentation()?.position ?? layer.position
        let fromBounds = layer.presentation()?.bounds ?? layer.bounds
        // Read transform and shadow before removing animations, so a retarget starts from what is on screen.
        let fromTransform = layer.presentation()?.transform ?? layer.transform
        let fromShadow = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.removeAllAnimations()

        let position = travelAnimation(keyPath: "position", from: NSValue(point: fromPosition), to: NSValue(point: endCenter), curve: curve)
        let bounds = travelAnimation(keyPath: "bounds", from: NSValue(rect: fromBounds), to: NSValue(rect: endBounds), curve: curve)
        let transform = travelAnimation(
            keyPath: "transform",
            from: NSValue(caTransform3D: fromTransform),
            to: NSValue(caTransform3D: CATransform3DIdentity),
            curve: curve
        )
        let shadow = travelAnimation(keyPath: "shadowOpacity", from: fromShadow, to: 0, curve: curve)

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, self.phase == .traveling else { return }
                self.finishMotion()
            }
        }
        CATransaction.setDisableActions(true)
        layer.position = endCenter
        layer.bounds = endBounds
        layer.transform = CATransform3DIdentity
        layer.shadowOpacity = 0
        layer.add(position, forKey: "carrier.position")
        layer.add(bounds, forKey: "carrier.bounds")
        layer.add(transform, forKey: "carrier.transform")
        layer.add(shadow, forKey: "carrier.shadow")
        CATransaction.commit()
    }

    /// Removes the carrier at once. Any pending completion is dropped, not run: an interrupted caller
    /// reveals the end state itself (see `CaptureCoordinator.interruptCarrier`).
    func cancel() {
        generation += 1
        pendingCompletion = nil
        panel?.orderOut(nil)
        panel = nil
        imageLayer = nil
        phase = .idle
    }

    /// Fallback when the destination never appears: fade this panel out, then remove it if still current.
    func fadeOutAndCancel(duration: TimeInterval) {
        guard let panel, let complete = prepareFadeCompletion() else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { complete() }
        }
    }

    /// Capture the generation at fade start, so an old AppKit callback cannot cancel a new panel.
    /// The callback is separable from the animation clock for deterministic interruption tests.
    func prepareFadeCompletion() -> (@MainActor @Sendable () -> Void)? {
        guard panel != nil else { return nil }
        generation += 1
        let token = generation
        pendingCompletion = nil
        return { [weak self] in
            guard let self, self.generation == token else { return }
            self.cancel()
        }
    }

    // MARK: Private

    private func finishMotion() {
        let completion = pendingCompletion
        pendingCompletion = nil
        phase = .landed
        completion?()
    }

    /// One curve for every travel property: the bounded `CarrierTiming` curve over the approved 0.28 s.
    /// Monotone with no overshoot. It replaces the spring so the no-overshoot requirement holds (see
    /// `CarrierTiming`).
    private func travelAnimation(keyPath: String, from: Any, to: Any, curve: TravelCurve) -> CABasicAnimation {
        switch curve {
        case .monotoneBezier:
            // The bounded `CarrierTiming` curve over the approved 0.28 s: monotone, no overshoot.
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = CaptureCarrierPlan.travelDuration
            animation.timingFunction = CAMediaTimingFunction(
                controlPoints: Float(CarrierTiming.travelX1),
                Float(CarrierTiming.travelY1),
                Float(CarrierTiming.travelX2),
                Float(CarrierTiming.travelY2)
            )
            return animation
        case .comparisonSpringShipped, .comparisonSpringSettle:
            let spring = CASpringAnimation(keyPath: keyPath)
            spring.fromValue = from
            spring.toValue = to
            spring.mass = 1
            spring.stiffness = CGFloat(CarrierTiming.springStiffness)
            spring.damping = CGFloat(CarrierTiming.springDamping)
            spring.duration = curve == .comparisonSpringShipped ? CaptureCarrierPlan.travelDuration : spring.settlingDuration
            return spring
        }
    }
}

// MARK: - Editor canvas target

/// The editor's canvas, so the carrier can travel to the image it draws. An AppKit view and not a SwiftUI
/// frame: SwiftUI's global space counts the title bar here, which landed the carrier that much too low.
@MainActor
enum EditorCanvas {
    static weak var view: NSView?
    /// The session whose image the canvas last drew.
    static var drawnSessionID: UUID?
}
