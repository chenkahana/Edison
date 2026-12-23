import AppKit
import Foundation
import QuartzCore

#if canImport(Testing)
import Testing
@testable import Edison

// CK-247 motion proof. Test-scoped, not release behaviour: nothing here is shipped, and the app never selects a
// spring curve (`CaptureCarrier.TravelCurve.comparison*` exist only for this file).
//
// Comparison method. The carrier's real image layer is paused (speed 0) and driven to exact media times, so
// every sample is the layer's presentation value at a known time. The numbers depend only on the curves, the
// planted rects and the sample grid, not on wall-clock timing. This is diagnostic evidence from the render
// tree, not compositor footage: it cannot show what the screen looked like.
//
// Output. Each run prints one line starting with `CARRIER_MOTION_JSON` to the test log. When
// `$EDISON_UI_ARTIFACTS` is set, the same JSON is written to `carrier-motion.json` there.

struct CarrierMotionComparisonTests {
    // Planted inputs, in global AppKit points on a synthetic 1440x900 display.
    static let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    static let selection = CGRect(x: 100, y: 100, width: 300, height: 200)
    static let thumbnail = CGRect(x: 1220, y: 20, width: 200, height: 400.0 / 3.0)
    static let canvas = CGRect(x: 300, y: 200, width: 600, height: 400)
    static let frameRate = 60.0
    static let sampleWindow = 1.5
    /// Frame-aligned retarget time: 8 frames at 60 Hz.
    static let retargetTime = 8.0 / 60.0

    struct Measurement {
        let curve: String
        let presentationAvailable: Bool
        let firstFrameCenterErrorPx: Double
        let firstFrameBoundsNonEmpty: Bool
        let maxOvershootPx: Double
        let reversals: Int
        let residualAtDurationPx: Double
        let landingStepPx: Double
        let settleTime: Double?
        let retargetGapPx: Double?
        /// Distance between the new position animation's fromValue and the presented position at retarget. Deterministic.
        let retargetFromPx: Double?
        let retargetVelocityBefore: CGPoint?
        let retargetVelocityAfter: CGPoint?
        let retargetVelocityJumpPxPerS: Double?
        let samples: [(t: Double, x: Double, y: Double, w: Double, h: Double)]

        var json: [String: Any] {
            var dict: [String: Any] = [
                "curve": curve,
                "presentationAvailable": presentationAvailable,
                "firstFrameCenterErrorPx": round3(firstFrameCenterErrorPx),
                "firstFrameBoundsNonEmpty": firstFrameBoundsNonEmpty,
                "maxOvershootPx": round3(maxOvershootPx),
                "monotoneReversals": reversals,
                "residualAtDurationPx": round3(residualAtDurationPx),
                "landingStepPx": round3(landingStepPx),
                "settleTimeS": settleTime.map(round3) ?? NSNull(),
                "retargetGapPx": retargetGapPx.map(round3) ?? NSNull(),
                "retargetFromPx": retargetFromPx.map(round3) ?? NSNull(),
                "retargetVelocityJumpPxPerS": retargetVelocityJumpPxPerS.map(round3) ?? NSNull(),
            ]
            if let before = retargetVelocityBefore {
                dict["retargetVelocityBeforePxPerS"] = [round3(before.x), round3(before.y)]
            }
            if let after = retargetVelocityAfter {
                dict["retargetVelocityAfterPxPerS"] = [round3(after.x), round3(after.y)]
            }
            dict["samples"] = samples.map { [round3($0.t), round3($0.x), round3($0.y), round3($0.w), round3($0.h)] }
            return dict
        }
    }

    // MARK: Normal landing and mid-flight retarget

    @Test("Normal landing: shipped spring, settle spring and monotone curve from the same planted rects")
    @MainActor
    func normalLanding() {
        let shipped = Self.measure(curve: .comparisonSpringShipped, retargetTo: nil)
        let settle = Self.measure(curve: .comparisonSpringSettle, retargetTo: nil)
        let monotone = Self.measure(curve: .monotoneBezier, retargetTo: nil)
        Self.emit(scenario: "normalLanding", measurements: [shipped, settle, monotone])

        // Instrument checks: the sampling must see real presentation values and the start geometry.
        for measurement in [shipped, settle, monotone] {
            #expect(measurement.presentationAvailable, "presentation layer unavailable for \(measurement.curve)")
            #expect(measurement.firstFrameCenterErrorPx < 0.5, "first frame is not at the selection for \(measurement.curve)")
            #expect(measurement.firstFrameBoundsNonEmpty)
        }
        // The spring must overshoot in this instrument; if it does not, the measurement is not sensitive.
        #expect(settle.maxOvershootPx > 0, "settle spring should overshoot; instrument sensitivity check")
        // The chosen curve has no overshoot and no reversal.
        #expect(monotone.maxOvershootPx < 0.01)
        #expect(monotone.reversals == 0)
        #expect(monotone.residualAtDurationPx < 0.5)
    }

    @Test("Mid-flight retarget at 8 frames: the same comparison, with velocity and gap at the retarget")
    @MainActor
    func midFlightRetarget() {
        let shipped = Self.measure(curve: .comparisonSpringShipped, retargetTo: Self.canvas)
        let settle = Self.measure(curve: .comparisonSpringSettle, retargetTo: Self.canvas)
        let monotone = Self.measure(curve: .monotoneBezier, retargetTo: Self.canvas)
        Self.emit(scenario: "midFlightRetarget", measurements: [shipped, settle, monotone])

        for measurement in [shipped, settle, monotone] {
            #expect(measurement.presentationAvailable, "presentation layer unavailable for \(measurement.curve)")
            // Deterministic: the new position animation starts from the presented position. The frozen-clock gap
            // (retargetGapPx) is diagnostic only, sampled from the render tree rather than live timing.
            #expect((measurement.retargetFromPx ?? .infinity) < 0.5, "retarget animation does not start from presentation for \(measurement.curve)")
        }
        #expect(monotone.maxOvershootPx < 0.01)
        #expect(monotone.reversals == 0)
    }

    // MARK: Measurement

    @MainActor
    static func measure(curve: CaptureCarrier.TravelCurve, retargetTo canvas: CGRect?) -> Measurement {
        _ = NSApplication.shared
        let carrier = CaptureCarrier()
        let image = syntheticImage(width: 300, height: 200)!
        carrier.begin(image: image, startGlobal: selection, displayFrame: display, contentsScale: 2)
        let layer = carrier.imageLayer!
        let duration = CaptureCarrierPlan.travelDuration
        let start = center(of: selection)
        let thumbnailCenter = center(of: thumbnail)

        // First leg: from the selection toward the thumbnail, sampled on the 60 Hz grid plus the exact duration.
        pause(layer, at: 0)
        carrier.travel(toGlobal: thumbnail, curve: curve) {}
        var grid = (0...Int(sampleWindow * frameRate)).map { Double($0) / frameRate }
        grid.append(duration)
        let firstTimes = Array(Set(grid)).sorted().filter { canvas == nil || $0 <= retargetTime + 1e-9 }
        var first: [(t: Double, c: CGPoint, bounds: CGSize, ok: Bool)] = []
        for time in firstTimes {
            let read = sample(layer, at: time, display: display)
            first.append((time, read.c, read.bounds, read.ok))
        }
        let presentationOK = first.allSatisfy { $0.ok }

        var second: [(t: Double, c: CGPoint, bounds: CGSize, ok: Bool)] = []
        var retargetGap: Double?
        var retargetFromPx: Double?
        var velocityBefore: CGPoint?
        var velocityAfter: CGPoint?
        var jump: Double?
        var retargetStart = CGPoint.zero
        if let canvas {
            // Retarget at the same frame for every curve. The new travel starts from the presented position.
            // Sample one frame earlier first: sampling moves the paused clock, so `before` must be the last read.
            let beforeFrame = sample(layer, at: retargetTime - 1 / frameRate, display: display)
            let before = sample(layer, at: retargetTime, display: display)
            retargetStart = before.c
            carrier.travel(toGlobal: canvas, curve: curve) {}
            let afterStart = sample(layer, at: retargetTime, display: display)
            retargetGap = distance(before.c, afterStart.c)
            if let from = (layer.animation(forKey: "carrier.position") as? CABasicAnimation)?.fromValue as? NSValue {
                let p = from.pointValue
                retargetFromPx = distance(CGPoint(x: p.x + display.minX, y: p.y + display.minY), before.c)
            }
            let next = sample(layer, at: retargetTime + 1 / frameRate, display: display)
            velocityBefore = CGPoint(x: (before.c.x - beforeFrame.c.x) * frameRate, y: (before.c.y - beforeFrame.c.y) * frameRate)
            velocityAfter = CGPoint(x: (next.c.x - afterStart.c.x) * frameRate, y: (next.c.y - afterStart.c.y) * frameRate)
            jump = distance(velocityBefore!, velocityAfter!)
            var offsets = (1...Int(sampleWindow * frameRate)).map { Double($0) / frameRate }
            offsets.append(duration)
            for offset in Array(Set(offsets)).sorted() {
                let read = sample(layer, at: retargetTime + offset, display: display)
                second.append((retargetTime + offset, read.c, read.bounds, read.ok))
            }
        }
        carrier.cancel()

        // Metrics for the leg that lands: the first leg, or the retarget leg toward the canvas.
        let landingStart = canvas == nil ? start : retargetStart
        let landingEnd = canvas == nil ? thumbnailCenter : center(of: canvas!)
        let landingSeries = canvas == nil ? first : second
        let origin = canvas == nil ? 0.0 : retargetTime
        let legMetrics = metrics(
            of: landingSeries.map { ($0.t, $0.c) },
            start: landingStart,
            end: landingEnd,
            origin: origin,
            duration: duration
        )
        let atDuration = landingSeries.first(where: { abs($0.t - origin - duration) < 1e-9 })
        let afterDuration = landingSeries.first(where: { $0.t > origin + duration + 1e-9 })
        let residual = atDuration.map { distance($0.c, landingEnd) } ?? .infinity
        let landingStep = (atDuration != nil && afterDuration != nil) ? distance(afterDuration!.c, atDuration!.c) : 0

        let firstSample = first[0]
        let allSamples = first + second
        return Measurement(
            curve: name(of: curve),
            presentationAvailable: presentationOK && (canvas == nil || second.allSatisfy { $0.ok }),
            firstFrameCenterErrorPx: distance(firstSample.c, start),
            firstFrameBoundsNonEmpty: firstSample.bounds.width > 0 && firstSample.bounds.height > 0,
            maxOvershootPx: legMetrics.overshoot,
            reversals: legMetrics.reversals,
            residualAtDurationPx: residual,
            landingStepPx: landingStep,
            settleTime: legMetrics.settle,
            retargetGapPx: retargetGap,
            retargetFromPx: retargetFromPx,
            retargetVelocityBefore: velocityBefore,
            retargetVelocityAfter: velocityAfter,
            retargetVelocityJumpPxPerS: jump,
            samples: allSamples.map { (t: $0.t, x: $0.c.x, y: $0.c.y, w: $0.bounds.width, h: $0.bounds.height) }
        )
    }

    /// Overshoot and reversals of progress along the leg, and settle time (seconds from `origin`) once the
    /// carrier stays within 0.5 px of its landing point.
    private static func metrics(
        of samples: [(t: Double, c: CGPoint)],
        start: CGPoint,
        end: CGPoint,
        origin: Double,
        duration: Double
    ) -> (overshoot: Double, reversals: Int, settle: Double?) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0, !samples.isEmpty else { return (0, 0, nil) }
        let unit = CGPoint(x: dx / length, y: dy / length)
        var overshoot = 0.0
        var reversals = 0
        var previous: Double?
        for sample in samples {
            let along = (sample.c.x - start.x) * unit.x + (sample.c.y - start.y) * unit.y
            overshoot = max(overshoot, along - length)
            let progress = along / length
            if let previous, progress < previous - 1e-6 { reversals += 1 }
            previous = progress
        }
        var settle: Double?
        for sample in samples.reversed() {
            if distance(sample.c, end) < 0.5 {
                settle = sample.t - origin
            } else {
                break
            }
        }
        return (overshoot, reversals, settle)
    }

    // MARK: Layer driving

    @MainActor
    private static func pause(_ layer: CALayer, at time: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.speed = 0
        layer.timeOffset = time
        CATransaction.commit()
        CATransaction.flush()
    }

    @MainActor
    private static func sample(_ layer: CALayer, at time: Double, display: CGRect) -> (c: CGPoint, bounds: CGSize, ok: Bool, time: Double) {
        pause(layer, at: time)
        guard let presented = layer.presentation() else {
            return (.zero, .zero, false, time)
        }
        // Layer position is display-local; convert to global so every rect here shares one space.
        let c = CGPoint(x: presented.position.x + display.minX, y: presented.position.y + display.minY)
        return (c, presented.bounds.size, true, time)
    }

    // MARK: Helpers

    private static func center(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    @MainActor
    private static func name(of curve: CaptureCarrier.TravelCurve) -> String {
        switch curve {
        case .monotoneBezier: "monotoneBezier0.28s"
        case .comparisonSpringShipped: "springShipped0.28s"
        case .comparisonSpringSettle: "springSettle"
        }
    }

    private static func round3(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }

    @MainActor
    private static func syntheticImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for row in 0..<height {
            context.setFillColor(CGColor(red: CGFloat(row) / CGFloat(height), green: 0.4, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: width, height: 1))
        }
        return context.makeImage()
    }

    private static func emit(scenario: String, measurements: [Measurement]) {
        let payload: [String: Any] = [
            "scenario": scenario,
            "method": "frozen layer time, presentation sampling at 60 Hz; diagnostic, not compositor footage",
            "measurements": measurements.map { $0.json },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        print("CARRIER_MOTION_JSON \(text)")
        if let folder = ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"], !folder.isEmpty {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("carrier-motion-\(scenario).json")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }
}

// MARK: - Real-flow smoke (real time, real coordinator)

@MainActor
struct CarrierFlowSmokeTests {
    final class Recorder {
        var holds = 0
        var reveals: [CGRect?] = []
        var fades: [Bool] = []
    }

    private func makeCoordinator(recorder: Recorder, reduceMotion: Bool, router: WindowRouter? = nil) -> CaptureCoordinator {
        let coordinator = CaptureCoordinator(captureEngine: CaptureEngine(), windowRouter: router)
        coordinator.currentSettings = {
            var settings = AppSettings.default
            settings.capture.openEditorAfterCapture = false
            // The default also copies, which would replace the clipboard of whoever runs the tests.
            settings.capture.defaultResult = .openEditorOnly
            return settings
        }
        coordinator.thumbnailHold = { _, _, _ in recorder.holds += 1 }
        coordinator.thumbnailReveal = { recorder.reveals.append($0) }
        coordinator.showThumbnail = { _, _, _, fade in recorder.fades.append(fade) }
        coordinator.reduceMotion = { reduceMotion }
        return coordinator
    }

    private func pngData() -> Data {
        let image = NSImage(size: NSSize(width: 300, height: 200))
        image.lockFocus()
        NSColor(calibratedRed: 0.2, green: 0.5, blue: 0.8, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 300, height: 200).fill()
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    private func waitUntil(_ condition: () -> Bool, timeoutSeconds: Double) async {
        // Counts turns on the main actor, not wall time: other suites can hold the main thread for seconds, and
        // the motion under test can't advance then either.
        for _ in 0..<Int(timeoutSeconds * 100) where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test("Real coordinator, normal landing: the thumbnail is held, then revealed once at its frame")
    func landingSmoke() async {
        _ = NSApplication.shared
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            Issue.record("no main screen in this host; smoke not run")
            return
        }
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder: recorder, reduceMotion: false)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        await coordinator.handleCaptureResult(.success(data: pngData(), displayID: number.uint32Value, rect: rect))
        #expect(recorder.holds == 1)
        #expect(recorder.reveals.isEmpty, "thumbnail revealed before the carrier landed")
        await waitUntil({ !recorder.reveals.isEmpty }, timeoutSeconds: 3)
        #expect(recorder.reveals.count == 1)
        #expect(recorder.reveals.first == .some(nil), "landing reveal should use the held frame")
        #expect(recorder.fades.isEmpty)
    }

    @Test("Real coordinator, click during landing: the thumbnail is not revealed after the retarget")
    func retargetSmoke() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            Issue.record("no main screen in this host; smoke not run")
            return
        }
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder: recorder, reduceMotion: false)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        let data = pngData()
        await coordinator.handleCaptureResult(.success(data: data, displayID: number.uint32Value, rect: rect))
        let session = try #require(coordinator.activeScreenshotSession).duplicateForEditing()
        // Click while the carrier is still in flight.
        coordinator.openEditor(for: session, from: .thumbnail)
        // Let the retarget run its full canvas wait (about 0.5 s) and any stray landing.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(recorder.reveals.isEmpty, "a thumbnail was revealed after the click retargeted the carrier")
        #expect(recorder.fades.isEmpty)
    }

    @Test("A click on another capture's thumbnail does not take over this carrier")
    func otherThumbnailDoesNotRetarget() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let displayID = try #require(Self.displayID(of: screen))
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder: recorder, reduceMotion: false)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        await coordinator.handleCaptureResult(.success(data: pngData(), displayID: displayID, rect: rect))
        coordinator.openEditor(for: session(on: displayID, rect: rect), from: .thumbnail)
        #expect(recorder.reveals.count == 1, "the first carrier should end at its thumbnail, not travel on with the wrong pixels")
        coordinator.editorWillClose()
    }

    @Test("A capture that lands on a thumbnail first shows an editor still waiting for its carrier")
    func newCaptureRevealsWaitingEditor() async throws {
        let screen = try #require(NSScreen.main)
        let displayID = try #require(Self.displayID(of: screen))
        let (router, window) = makeEditorRouter()
        defer { window.close() }
        let coordinator = makeCoordinator(recorder: Recorder(), reduceMotion: false, router: router)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        coordinator.openEditor(for: session(on: displayID, rect: rect), from: .selection)
        #expect(window.alphaValue == 0)
        await coordinator.handleCaptureResult(.success(data: pngData(), displayID: displayID, rect: rect))
        await waitUntil({ window.alphaValue == 1 }, timeoutSeconds: 5)
        #expect(window.alphaValue == 1)
        withExtendedLifetime(router) {}
    }

    @Test("The editor fades in before the landing, and the screenshot stays until the editor has drawn it")
    func editorOverlapsCarrier() async throws {
        let screen = try #require(NSScreen.main)
        let displayID = try #require(Self.displayID(of: screen))
        let (router, window) = makeEditorRouter()
        // Its own canvas: editors that other suites open replace the shared one.
        var drawnSessionID: UUID?
        router.editorCanvas = { (window.contentView, drawnSessionID) }
        defer { window.close() }
        let coordinator = makeCoordinator(recorder: Recorder(), reduceMotion: false, router: router)
        // Only drawing may end the wait here: a busy runner can use up the real limit before this test looks.
        coordinator.editorDrawTurns = .max
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        let session = session(on: displayID, rect: rect)
        coordinator.openEditor(for: session, from: .selection)
        await waitUntil({ window.alphaValue == 1 }, timeoutSeconds: 3)
        #expect(window.alphaValue == 1)
        // The editor's Dock icon can resize the Dock, which posts this with every display unchanged.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Past the landing.
        await waitUntil({ !coordinator.carrier.isActive }, timeoutSeconds: 0.3)
        #expect(coordinator.carrier.isActive, """
        the screenshot left before the editor drew it; editor \(window.frame), display \(screen.frame), \
        displays now \(NSScreen.screens.map(\.frame))
        """)

        drawnSessionID = session.id
        await waitUntil({ !coordinator.carrier.isActive }, timeoutSeconds: 3)
        #expect(!coordinator.carrier.isActive)
        #expect(CaptureCarrierPlan.editorRevealDelay < CaptureCarrierPlan.travelDuration)
        withExtendedLifetime(router) {} // the coordinator holds it weakly
    }

    @Test("A carrier on its way to an editor that closes never reveals it")
    func closeDropsEditorCarrier() async throws {
        let screen = try #require(NSScreen.main)
        let displayID = try #require(Self.displayID(of: screen))
        let (router, window) = makeEditorRouter()
        defer { window.close() }
        let coordinator = makeCoordinator(recorder: Recorder(), reduceMotion: false, router: router)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        coordinator.openEditor(for: session(on: displayID, rect: rect), from: .selection)
        coordinator.editorWillClose()
        // A new capture reveals whatever is still waiting on a carrier, so nothing may be waiting now.
        await coordinator.handleCaptureResult(.success(data: pngData(), displayID: displayID, rect: rect))
        await waitUntil({ window.alphaValue > 0 }, timeoutSeconds: 0.5)
        #expect(window.alphaValue == 0)
        withExtendedLifetime(router) {} // the coordinator holds it weakly
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func session(on displayID: CGDirectDisplayID, rect: CGRect) -> ScreenshotSession {
        ScreenshotSession(draft: ScreenshotDraft(
            baseImageData: pngData(), fileNameHint: "smoke", captureDisplayID: displayID, captureRect: rect
        ))
    }

    private func makeEditorRouter() -> (router: WindowRouter, window: NSWindow) {
        _ = NSApplication.shared
        let origin = NSScreen.main?.frame.origin ?? .zero
        let window = NSWindow(contentRect: NSRect(x: origin.x + 50, y: origin.y + 50, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let router = WindowRouter()
        router.registerEditorWindow(window)
        // Other suites' routers look windows up by this identifier; this one is already registered.
        window.identifier = nil
        return (router, window)
    }

    @Test("Real coordinator, Reduce Motion: no hold and no carrier, opacity-only fade")
    func reduceMotionSmoke() async {
        _ = NSApplication.shared
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            Issue.record("no main screen in this host; smoke not run")
            return
        }
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder: recorder, reduceMotion: true)
        let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 300, height: 200)
        await coordinator.handleCaptureResult(.success(data: pngData(), displayID: number.uint32Value, rect: rect))
        #expect(recorder.holds == 0)
        #expect(recorder.fades == [true])
    }

    @Test("An interrupted fade cannot cancel the next carrier; the current fade still cleans up")
    func staleFadeCannotCancelReplacement() throws {
        _ = NSApplication.shared
        let carrier = CaptureCarrier()
        defer { carrier.cancel() }
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let original = CGRect(x: 10, y: 10, width: 50, height: 50)
        let replacement = CGRect(x: 100, y: 100, width: 80, height: 60)
        #expect(carrier.prepareFadeCompletion() == nil)
        carrier.begin(image: image, startGlobal: original, displayFrame: screen, contentsScale: 1)
        let stale = try #require(carrier.prepareFadeCompletion())
        carrier.begin(image: image, startGlobal: replacement, displayFrame: screen, contentsScale: 1)
        stale()
        #expect(carrier.isActive)
        #expect(carrier.currentGlobalRect == replacement)
        let current = try #require(carrier.prepareFadeCompletion())
        current()
        #expect(!carrier.isActive)
        current()
        #expect(!carrier.isActive)
    }

    @Test("Carrier panel declares non-sharing and click-through")
    func overlaySharingTypeIsNone() {
        _ = NSApplication.shared
        let carrier = CaptureCarrier()
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cgImage = context.makeImage() else {
            Issue.record("could not build a test image")
            return
        }
        carrier.begin(
            image: cgImage,
            startGlobal: CGRect(x: 10, y: 10, width: 50, height: 50),
            displayFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
            contentsScale: 1
        )
        // API-level exclusion from window capture and click-through. Not a proof of what a recapture contains.
        #expect(carrier.panelSharingType == NSWindow.SharingType.none)
        #expect(carrier.panelIgnoresMouseEvents == true)
        carrier.cancel()
        #expect(!carrier.isActive)
    }
}
#endif
