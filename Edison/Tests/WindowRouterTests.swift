import Foundation
#if canImport(AppKit)
import AppKit
import SwiftUI
#endif

#if canImport(Testing)
import Testing
@testable import Edison

// MARK: - WindowRouterTests
//
// Tests cover the four lifecycle invariants identified in the W5.3 audit:
//  1. toggleHub opens hub when no window is registered
//  2. toggleHub closes hub when hub window is already visible
//  3. dismissHub clears hubRequestedVisible (isHubPresented -> false)
//  4. openEditor / closeEditor (dismissEditor) lifecycle preserves state invariants
//
// WindowRouter is @MainActor and interacts with NSApp.windows; tests run on the
// main actor and use a real WindowRouter with stubbed openHub/openEditor actions
// to avoid actually creating NSWindows.

struct WindowRouterTests {

    // MARK: - Helpers

    /// Returns a WindowRouter with no-op open actions so toggleHub/openHub/openEditor
    /// do not attempt to open a real SwiftUI scene.
    ///
    /// Also ensures NSApplication.shared is initialized, which is required because
    /// WindowRouter reads NSApp.windows and NSApp is an IUO that is nil in SPM test
    /// bundles until the shared application is first accessed.
    @MainActor
    private func makeRouter() -> WindowRouter {
        _ = NSApplication.shared   // ensure NSApp != nil before accessing NSApp.windows
        let router = WindowRouter()
        router.setOpenHubAction { /* no-op: no SwiftUI scene in tests */ }
        router.setOpenEditorAction { /* no-op */ }
        return router
    }

    // MARK: - Test 1: toggleHub opens hub when no window exists

    /// When no hub window is registered and hubRequestedVisible is false,
    /// toggleHub should set hubRequestedVisible (isHubPresented == true).
    @MainActor
    @Test("toggleHub sets hubRequestedVisible when hub is not presented")
    func toggleHubOpensHubWhenNotPresented() {
        let router = makeRouter()

        // Precondition: hub not presented.
        #expect(!router.isHubPresented,
                "isHubPresented must start false with no registered window")

        router.toggleHub()

        // toggleHub -> openHub -> hubRequestedVisible = true.
        // Even though no real NSWindow was created (open action is a no-op),
        // the requested-visible flag must be set so that when the window does
        // arrive via registerHubWindow it is shown automatically.
        #expect(router.isHubPresented,
                "isHubPresented must be true after toggleHub on a closed hub")
    }

    @MainActor
    @Test("A Hub window made before it is first opened doesn't count as open")
    func preparedHubWindowIsNotPresented() {
        let router = makeRouter()
        let window = HubPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        router.registerHubWindow(window)
        #expect(!window.isVisible)
        #expect(!router.isHubPresented)
    }

    @MainActor
    @Test("The Hub's window starts with the keyboard on its key handler, not on search")
    func hubWindowStartsOnKeyHandler() {
        let window = HubPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HubWindowAccessor(
            focusedField: nil, onResolveWindow: { _ in }, onMoveCommand: { _ in }, onConfirmSelection: {},
            onConfirmPlainTextSelection: {}, onDismiss: {}, onCancel: {}, onFocusSearch: {}, onTypeSearch: { _ in },
            onBeginSearchComposition: {}, onDeleteSearchCharacter: {}, onDeleteItem: {}, onQuickLook: {},
            onQuickPaste: { _ in }, onToggleCollectionAtIndex: { _ in }, onCycleCollection: { _ in }, onNewCollection: {},
            onEditItem: {}, onOpenItem: {}, onUndo: {}, onCommandHeldChanged: { _ in }
        ))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.initialFirstResponder is HubWindowAccessor.HubWindowReaderView)
    }

    @Test("The Hub is only built early while nobody is using the Mac")
    func hubIsPreparedWhenIdle() {
        #expect(HubPreparation.wait(sinceLoad: 2, sinceInput: 60, isInUse: false) == 28)
        #expect(HubPreparation.wait(sinceLoad: 60, sinceInput: 4, isInUse: false) == 6)
        #expect(HubPreparation.wait(sinceLoad: 60, sinceInput: 9.9, isInUse: false) == 1)
        #expect(HubPreparation.wait(sinceLoad: 60, sinceInput: 60, isInUse: true) == 10)
        #expect(HubPreparation.wait(sinceLoad: 60, sinceInput: 60, isInUse: false) == nil)
    }

    // MARK: - Test 2: toggleHub closes hub when window exists

    /// When hubRequestedVisible is true (hub was opened), a second toggleHub
    /// should call dismissHub, setting hubRequestedVisible back to false.
    @MainActor
    @Test("toggleHub dismisses hub when hub is already presented")
    func toggleHubDismissesHubWhenAlreadyPresented() {
        let router = makeRouter()

        // Open the hub first.
        router.toggleHub()
        #expect(router.isHubPresented,
                "isHubPresented must be true after first toggleHub")

        // Toggle again — should dismiss.
        router.toggleHub()

        #expect(!router.isHubPresented,
                "isHubPresented must be false after second toggleHub (dismiss)")
    }

    // MARK: - Test 3: dismissHub clears internal state

    /// dismissHub must set hubRequestedVisible to false and leave isHubPresented false
    /// regardless of whether a real NSWindow was involved.
    @MainActor
    @Test("dismissHub clears hubRequestedVisible flag")
    func dismissHubClearsInternalState() {
        let router = makeRouter()

        // Drive hubRequestedVisible to true.
        router.openHub()
        #expect(router.isHubPresented,
                "isHubPresented must be true after openHub")

        router.dismissHub()

        #expect(!router.isHubPresented,
                "isHubPresented must be false after dismissHub")
    }

    // MARK: - Test 4: openEditor / dismissEditor lifecycle preserves invariants

    /// After openEditor the router has attempted to open the editor window.
    /// After dismissEditor (with no real window) the router falls back gracefully
    /// (resolveEditorWindow returns nil, orderOut is a no-op). Neither call should crash.
    /// The hub state must be unaffected by editor open/close.
    @MainActor
    @Test("openEditor and dismissEditor do not affect hub state")
    func openEditorAndDismissEditorPreservesHubState() {
        let router = makeRouter()

        // Open hub first to give hub a non-trivial state.
        router.openHub()
        #expect(router.isHubPresented, "hub must be presented before editor test")

        // Open editor (no-op action, no real window created).
        router.openEditor()

        // Hub state must be unchanged.
        #expect(router.isHubPresented,
                "opening the editor must not affect hub presented state")

        // Dismiss editor — resolveEditorWindow returns nil (no window registered),
        // so orderOut is never called. Must not crash.
        router.dismissEditor()

        // Hub state still unchanged.
        #expect(router.isHubPresented,
                "dismissing the editor must not affect hub presented state")

        // Now dismiss hub to verify full round-trip.
        router.dismissHub()
        #expect(!router.isHubPresented,
                "hub must be dismissed after explicit dismissHub call")
    }

    @MainActor
    @Test("Revealing a newly created editor in the same turn leaves it visible")
    func revealSurvivesEditorCreation() async throws {
        let router = makeRouter()
        let window = makeEditorWindow()
        defer { window.close() }
        router.setOpenEditorAction {
            router.registerEditorWindow(window)
            window.identifier = nil // keep other suites' routers from finding it
        }

        router.openEditor(startingHidden: true)
        router.revealEditor(duration: 0)
        // The queued part of openEditor runs before this does.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        for _ in 0..<500 where window.alphaValue != 1 { try await Task.sleep(for: .milliseconds(10)) }

        #expect(window.alphaValue == 1)
    }

    @MainActor
    @Test("The carrier target is the image the real editor draws, not the viewport and not off by the title bar")
    func canvasTargetIsFittedImage() throws {
        let router = makeRouter()
        let appState = AppState(enableRuntimeServices: false)
        let session = ScreenshotSession(draft: ScreenshotDraft(
            baseImageData: makeTestImageData(size: NSSize(width: 600, height: 400)), fileNameHint: "target"
        ))
        appState.captureCoordinator.activeScreenshotSession = session
        let controller = NSHostingController(rootView: EditorWindowView().environmentObject(appState))
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1000, height: 680))
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        defer { window.close() }
        router.registerEditorWindow(window)
        window.identifier = nil
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        let target = try #require(router.editorCanvasScreenRect(imageSize: session.canvasSize))
        #expect(abs(target.width / target.height - 1.5) < 0.01)

        // Find the test image (solid blue) in the rendered editor; its rows and columns must match the target.
        let content = try #require(window.contentView)
        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        let scale = CGFloat(rep.pixelsHigh) / content.bounds.height
        let local = content.convert(window.convertFromScreen(target), from: nil)
        func isImage(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return false }
            return c.blueComponent > 0.8 && c.redComponent < 0.4
        }
        let top = content.isFlipped ? local.minY : content.bounds.height - local.maxY
        #expect(isImage(local.midX, top + 4) && !isImage(local.midX, top - 4))
        #expect(isImage(local.midX, top + local.height - 4) && !isImage(local.midX, top + local.height + 4))
        #expect(isImage(local.minX + 4, top + local.height / 2) && !isImage(local.minX - 4, top + local.height / 2))
    }

    @MainActor
    private func makeEditorWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}

#endif
