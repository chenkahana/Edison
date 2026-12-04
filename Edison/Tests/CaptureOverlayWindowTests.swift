import AppKit
import XCTest
@testable import Edison

final class CaptureOverlayWindowTests: XCTestCase {
    func testOverlayWindowCanBecomeKeySoTheFirstKeyPressReachesIt() {
        let window = CaptureOverlayWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertTrue(window.canBecomeMain)
    }

    func testPlainBorderlessWindowCannotBecomeKey() {
        // Why the subclass exists.
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        XCTAssertFalse(window.canBecomeKey)
    }
}
