#if EDISON_QA_ISOLATION
import AppKit
import Foundation

/// Activated only by the isolated QA launcher. This app has a unique bundle identity and
/// never reads screenshots or taps the live user's input or pasteboard.
@MainActor
enum IsolatedForegroundQA {
    static func run(helperURL: URL) async {
        precondition(IsolatedQA.container != nil)
        let original = NSWorkspace.shared.frontmostApplication
        defer {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                _ = original?.activate()
            }
            NSApp.terminate(nil)
        }
        var allPassed = true
        for (key, characters) in [(UInt16(53), "\u{1B}"), (UInt16(49), " ")] {
            let helper = Process()
            helper.executableURL = helperURL
            do { try helper.run() }
            catch { print("EDI47 foreground BLOCKED: helper could not launch: \(error)"); return }
            defer {
                if helper.isRunning { helper.terminate() }
            }
            for _ in 0..<60 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == helper.processIdentifier { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == helper.processIdentifier else {
                print("EDI47 foreground BLOCKED: disposable helper was not foreground"); return
            }
            print("EDI47 foreground: separate synthetic helper genuinely foreground for key \(key)")
            if await probeIsolatedForegroundCaptureKey(key, characters: characters) {
                print("EDI47 foreground PASS: app activated from helper, overlay became key, first app-local key \(key) worked")
            } else {
                print("EDI47 foreground FAIL: overlay focus or app-local routing failed for key \(key)")
                allPassed = false
            }
        }
        if allPassed { print("EDI47 foreground COMPLETE") }
    }
}
#endif
