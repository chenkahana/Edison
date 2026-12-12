import AppKit
import CoreGraphics
import Foundation

#if canImport(Testing)
import ScreenCaptureKit
import Testing
@testable import Edison

/// Preflight only, synthetic content only. It records whether this runner can see a synthetic on-screen
/// overlay through ScreenCaptureKit. It asserts nothing: a refusal, a timeout or a missing overlay is the
/// recorded outcome, not a pass or a fail. It never requests Screen Recording access (no prompt).
struct CapturePreflightTests {
    @Test("Preflight: whether a synthetic overlay is visible to on-screen capture is recorded")
    @MainActor
    func capturePreflight() async {
        _ = NSApplication.shared
        let access = CGPreflightScreenCaptureAccess()
        let screens = NSScreen.screens.count
        let mainPresent = NSScreen.main != nil
        let displayFrame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)

        let carrier = CaptureCarrier()
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else {
            print("CAPTURE_PREFLIGHT access=\(access) screens=\(screens) mainScreen=\(mainPresent) outcome=no test image")
            return
        }
        carrier.begin(
            image: image,
            startGlobal: CGRect(x: displayFrame.minX + 100, y: displayFrame.minY + 100, width: 120, height: 80),
            displayFrame: displayFrame,
            contentsScale: 1
        )
        let number = carrier.panelWindowNumber

        let outcome: String = await withTaskGroup(of: String.self) { group in
            group.addTask {
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    let listed = number.map { n in content.windows.contains { Int($0.windowID) == n } } ?? false
                    return "ok displays=\(content.displays.count) windows=\(content.windows.count) overlayListed=\(listed)"
                } catch {
                    return "error \(error)"
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                return "timeout after 10s"
            }
            let first = await group.next() ?? "no result"
            group.cancelAll()
            return first
        }
        carrier.cancel()
        print("CAPTURE_PREFLIGHT access=\(access) screens=\(screens) mainScreen=\(mainPresent) overlayWindow=\(number.map(String.init) ?? "none") outcome=\(outcome)")
    }
}
#endif
