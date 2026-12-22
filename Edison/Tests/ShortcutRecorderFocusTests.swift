#if canImport(AppKit) && canImport(Testing)
import AppKit
import Testing
@testable import Edison

@MainActor
struct ShortcutRecorderFocusTests {
    private func makeRecorderWindow() -> (NSWindow, KeyRecorderField) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 240, height: 60)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let recorder = KeyRecorderField(frame: frame)
        window.contentView?.addSubview(recorder)
        return (window, recorder)
    }

    @Test func initialOrRestoredFocusDoesNotStartRecordingOpenHub() {
        let (window, recorder) = makeRecorderWindow()
        defer { window.close() }

        window.initialFirstResponder = recorder
        _ = window.makeFirstResponder(window.initialFirstResponder)
        #expect(!recorder.isRecording)

        // Also cover a direct responder callback: its eligibility getter alone is not the guard. With Full
        // Keyboard Access on, it may take focus, but focus alone must never record.
        _ = recorder.becomeFirstResponder()
        #expect(!recorder.isRecording)
    }

    @Test func spaceStartsRecordingFromTheKeyboard() throws {
        let (window, recorder) = makeRecorderWindow()
        defer { window.close() }
        let space = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        recorder.keyDown(with: space)
        #expect(recorder.isRecording)
    }

    @Test("Tab leaves the recorder; other keys are recorded", arguments: [
        (48, [], false), (48, .shift, false), (48, .control, true), (13, [.command, .option], true)
    ] as [(UInt16, NSEvent.ModifierFlags, Bool)])
    func tabIsNotAShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRecorded: Bool) throws {
        let (window, recorder) = makeRecorderWindow()
        defer { window.close() }
        #expect(recorder.accessibilityPerformPress())
        #expect(recorder.accessibilityValue() as? String == "Type a shortcut")
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode
        ))
        let passedOn = recorder.record(event) != nil
        #expect(passedOn == !isRecorded)
        #expect((recorder.displayShortcut != nil) == isRecorded)
        #expect(!recorder.isRecording)
    }

    @Test func pressingViaAccessibilityStartsRecordingAndLosingFocusStopsIt() {
        let (window, recorder) = makeRecorderWindow()
        defer { window.close() }

        #expect(recorder.accessibilityPerformPress())
        #expect(window.firstResponder === recorder)
        #expect(recorder.isRecording)

        _ = window.makeFirstResponder(nil)
        #expect(!recorder.isRecording)
        _ = window.makeFirstResponder(recorder)
        #expect(!recorder.isRecording)
    }

    @Test func aClickStartsRecording() throws {
        let (window, recorder) = makeRecorderWindow()
        defer {
            _ = window.makeFirstResponder(nil)
            window.close()
        }
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))

        recorder.mouseDown(with: click)
        #expect(window.firstResponder === recorder)
        #expect(recorder.isRecording)
    }
}

#endif
