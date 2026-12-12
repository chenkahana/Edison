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
    enum Phase: Equatable {
        case idle
        case lifting
        case traveling
        case landed
    }

    /// Spec timings, in seconds.
    static let liftDuration: CFTimeInterval = 0.12
    static let travelDuration: CFTimeInterval = 0.28
    /// HubTheme.Anim.spring: response 0.32, damping fraction 0.82, mass 1.
    static let springResponse: Double = 0.32
    static let springDampingFraction: Double = 0.82

    private(set) var phase: Phase = .idle
    private(set) var displayFrame: CGRect = .zero

    private var panel: NSPanel?
    private var imageLayer: CALayer?
    /// Incremented whenever the current motion is replaced or stopped, so stale completions do nothing.
    private var generation = 0
    /// Ran once when the current motion ends or is jumped to its end.
    private var pendingCompletion: (() -> Void)?

    var isActive: Bool { panel != nil }

    /// Spring constants that match `springResponse` / `springDampingFraction` for mass 1.
    static var springStiffness: CGFloat {
        CGFloat(pow(2 * Double.pi / springResponse, 2))
    }

    static var springDamping: CGFloat {
        CGFloat(2 * springDampingFraction * sqrt(Double(springStiffness)))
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
        CATransaction.setAnimationDuration(Self.liftDuration)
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

    /// Travel to `targetGlobal` with the spring from `HubTheme.Anim.spring`. Only position and bounds are
    /// animated; the shadow and lift scale go back to rest in the same transaction. `completion` runs when
    /// the carrier lands. Calling this again retargets from wherever the carrier is now.
    func travel(toGlobal targetGlobal: CGRect, completion: @escaping () -> Void) {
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
        layer.removeAllAnimations()

        let position = springAnimation(keyPath: "position", from: NSValue(point: fromPosition), to: NSValue(point: endCenter))
        let bounds = springAnimation(keyPath: "bounds", from: NSValue(rect: fromBounds), to: NSValue(rect: endBounds))
        let fromTransform = layer.presentation()?.transform ?? layer.transform
        let transform = basicAnimation(
            keyPath: "transform",
            from: NSValue(caTransform3D: fromTransform),
            to: NSValue(caTransform3D: CATransform3DIdentity)
        )
        let shadow = basicAnimation(keyPath: "shadowOpacity", from: layer.presentation()?.shadowOpacity ?? layer.shadowOpacity, to: 0)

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

    /// Fallback when the destination never appears: fade the panel out, then remove it.
    func fadeOutAndCancel(duration: TimeInterval) {
        guard let panel else { return }
        generation += 1
        pendingCompletion = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    // MARK: Private

    private func finishMotion() {
        let completion = pendingCompletion
        pendingCompletion = nil
        phase = .landed
        completion?()
    }

    private func springAnimation(keyPath: String, from: Any, to: Any) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = 1
        animation.stiffness = Self.springStiffness
        animation.damping = Self.springDamping
        animation.duration = Self.travelDuration
        return animation
    }

    private func basicAnimation(keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = Self.travelDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return animation
    }
}

// MARK: - Editor canvas target
//
// The editor canvas reports its frame (SwiftUI global space, relative to its hosting view) so the carrier
// can travel to the fitted image rectangle. `WindowRouter` converts it to screen space.

@MainActor
enum EditorCanvasFrame {
    /// The most recent canvas frame, in the editor's hosting-view space. Nil until the editor has laid out.
    static var current: CGRect?
}
