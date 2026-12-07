import Foundation
#if canImport(AppKit)
import AppKit
import Carbon.HIToolbox
#endif

#if canImport(Testing)
import Testing
@testable import Edison

struct PlainTextPasteTests {
    @MainActor
    private func makeCoordinator(pasteboard: NSPasteboard) -> ClipboardCoordinator {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EdisonPlainTextTests-\(UUID().uuidString)", isDirectory: true)
        let coordinator = ClipboardCoordinator(
            historyStore: HistoryStore(storageDirectory: root),
            clipboardMonitor: ClipboardMonitor(pasteboard: pasteboard, sourceApplicationProvider: { nil }),
            pasteboard: pasteboard
        )
        coordinator.onPersistRequested = {}
        coordinator.onHistoryChanged = { _ in }
        coordinator.onItemDeleted = { _ in }
        return coordinator
    }

    @MainActor
    @Test("Rewriting the clipboard keeps only the plain string")
    func rewriteKeepsOnlyPlainString() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("<b>Hello</b>", forType: .html)
        item.setString("Hello", forType: .string)
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([item]))

        let coordinator = makeCoordinator(pasteboard: pasteboard)
        #expect(coordinator.rewriteClipboardAsPlainText())

        #expect(pasteboard.string(forType: .string) == "Hello")
        #expect(pasteboard.data(forType: .html) == nil)
        #expect(pasteboard.data(forType: .rtf) == nil)
    }

    @MainActor
    @Test("Rewriting does nothing when the clipboard has no text")
    func rewriteFailsWithoutText() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        let coordinator = makeCoordinator(pasteboard: pasteboard)
        #expect(!coordinator.rewriteClipboardAsPlainText())
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @MainActor
    @Test("Plain-clipboard paste prepares, activates the target, then pastes")
    func pasteFlowRunsInOrder() {
        var events: [String] = []
        let coordinator = PasteBackCoordinator(
            writeItemToClipboard: { _ in true },
            isAccessibilityTrusted: { true },
            activateTargetApp: { _ in events.append("activate") },
            isTargetAppReady: { _ in true },
            scheduleDelay: { _, action in action() },
            dispatchPaste: { _ in events.append("paste") },
            closeHub: { events.append("close") }
        )

        coordinator.run(
            prepareClipboard: { events.append("prepare"); return true },
            targetApp: NSRunningApplication.current,
            completion: { events.append("done") }
        )

        #expect(events == ["prepare", "close", "activate", "paste", "done"])
    }

    @MainActor
    @Test("Plain-clipboard paste stops when there is no text to paste")
    func pasteFlowStopsWhenPrepareFails() {
        var pasted = false
        var completed = false
        let coordinator = PasteBackCoordinator(
            writeItemToClipboard: { _ in true },
            isAccessibilityTrusted: { true },
            scheduleDelay: { _, action in action() },
            dispatchPaste: { _ in pasted = true },
            closeHub: {}
        )

        coordinator.run(
            prepareClipboard: { false },
            targetApp: NSRunningApplication.current,
            completion: { completed = true }
        )

        #expect(!pasted)
        #expect(completed)
    }

    @Test("The shortcut exists, is bound to ⌃⌥⌘P by default and passes validation")
    func shortcutDefault() {
        let expected = Shortcut(
            keyCode: UInt32(kVK_ANSI_P),
            modifiers: UInt32(cmdKey | optionKey | controlKey)
        )
        #expect(ShortcutAction.allCases.contains(.pasteAsPlainText))
        #expect(ShortcutSet.default[.pasteAsPlainText] == expected)
        #expect(ShortcutSet.defaultShortcut(for: .pasteAsPlainText) == expected)
        #expect(ShortcutValidator.validationIssues(for: .default).isEmpty)
        #expect(ShortcutSet.previousDefault[.pasteAsPlainText] == nil)
    }
}
#endif
