import AppKit

// MARK: - WindowRouter
//
// Weak reference rationale (W5.3 audit):
//
// hubWindow and storedEditorWindow are held weakly because AppKit's NSWindowController
// (and the SwiftUI WindowGroup machinery on macOS) owns the canonical strong reference
// to every NSWindow. WindowRouter is a coordinator that tracks which window is the hub
// or editor; it must NOT extend the window's lifetime.
//
// Nil-dereference invariant:
// Every code path that reads hubWindow or storedEditorWindow first re-resolves the
// window via resolveHubWindow() / resolveEditorWindow(), which fall back to a scan of
// NSApp.windows when the stored weak ref has become nil. The one DispatchQueue.main.async
// closure in openHub() re-resolves via resolveHubWindow(preferVisible:) rather than
// capturing hubWindow directly, so there is no window between "hub window assigned" and
// "hub window used" where a stale nil could escape unguarded.
//
// Premature deallocation:
// SwiftUI WindowGroup windows are retained by the NSWindowController for as long as the
// scene is live. A weak reference becomes nil only after the scene is destroyed, at which
// point there is nothing to show anyway — all callers handle nil gracefully via optional
// chaining or the fallback scan.
@MainActor
final class WindowRouter {
    private weak var hubWindow: NSWindow?
    private weak var storedEditorWindow: NSWindow?
    /// The open editor's canvas, and the session it last drew.
    var editorCanvas: () -> (view: NSView?, drawnSessionID: UUID?) = { (EditorCanvas.view, EditorCanvas.drawnSessionID) }
    /// Bumped whenever the editor is opened or revealed, so a close fade that a reopen overtakes does not hide it.
    private var editorFadeGeneration = 0
    private weak var settingsWindow: NSWindow?
    private var settingsCloseObserver: NSObjectProtocol?
    private var openHubAction: (() -> Void)?
    private var openEditorAction: (() -> Void)?
    private var hubRequestedVisible = false

    func toggleHub() {
        if isHubPresented {
            dismissHub()
        } else {
            openHub()
        }
    }

    func registerHubWindow(_ window: NSWindow?) {
        guard let window, window.canBecomeKey else { return }
        HubShelfWindowStyle.apply(to: window)
        hubWindow = window

        guard hubRequestedVisible else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        if !isWindowPresented(window) {
            animateWindowIn(window)
        } else {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    func setOpenHubAction(_ action: @escaping () -> Void) {
        openHubAction = action
    }

    func setOpenEditorAction(_ action: @escaping () -> Void) {
        openEditorAction = action
    }

    func openHub() {
        hubRequestedVisible = true
        // The Hub is a non-activating panel: Edison stays in the background and the app you were in keeps focus.
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        NotificationCenter.default.post(name: .edisonHubWillOpen, object: nil)

        if let targetWindow = resolveHubWindow(preferVisible: false) {
            HubShelfWindowStyle.apply(to: targetWindow)
            if targetWindow.isMiniaturized { targetWindow.deminiaturize(nil) }

            if !targetWindow.isVisible {
                animateWindowIn(targetWindow)
            } else {
                targetWindow.makeKeyAndOrderFront(nil)
                targetWindow.orderFrontRegardless()
            }
            return
        }

        openHubAction?()
        DispatchQueue.main.async {
            guard let hubWindow = self.resolveHubWindow(preferVisible: false) else { return }
            HubShelfWindowStyle.apply(to: hubWindow)
            if hubWindow.isVisible {
                hubWindow.makeKeyAndOrderFront(nil)
                hubWindow.orderFrontRegardless()
            } else {
                self.animateWindowIn(hubWindow)
            }
        }
    }

    func openSettings() {
        // While Settings is open Edison is a regular app, same as the editor; shared with it so
        // closing one doesn't drop the policy out from under the other.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let handled = NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        DispatchQueue.main.async { [weak self] in
            self?.trackSettingsWindowIfNeeded()
        }
        // From a hotkey or a notification (no click) the action can find no target and open nothing (#131). If
        // no Settings window shows up, press the app menu's own Settings… item, which always works.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.trackSettingsWindowIfNeeded()
            if !handled || self.settingsWindow == nil { self.performSettingsMenuItem() }
        }
    }

    private func performSettingsMenuItem() {
        guard let main = NSApp.mainMenu else { return }
        for top in main.items {
            guard let submenu = top.submenu else { continue }
            for (index, item) in submenu.items.enumerated()
            where item.keyEquivalent == "," && item.keyEquivalentModifierMask.contains(.command) && item.isEnabled {
                submenu.performActionForItem(at: index)
                DispatchQueue.main.async { [weak self] in self?.trackSettingsWindowIfNeeded() }
                return
            }
        }
    }

    /// The Settings window is a native SwiftUI `Settings` scene: there's no open/registration
    /// hook for it like the hub and editor get, so it's found by elimination (not hub, not
    /// editor) once `showSettingsWindow:` has had a chance to create it.
    private func trackSettingsWindowIfNeeded() {
        guard settingsWindow == nil else { return }
        let hub = hubWindows()
        guard let window = NSApp.windows.first(where: {
            $0.isVisible && $0.canBecomeKey && !hub.contains($0) && $0 !== resolveEditorWindow()
        }) else { return }

        settingsWindow = window
        settingsCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsWindow = nil
                self?.revertActivationPolicyIfNeitherOpen()
            }
        }
    }

    /// Only drop back to a menu-bar-only app once neither the editor nor Settings is left open —
    /// each opens the other's shared `.regular` policy, so either closing first must leave it alone.
    private func revertActivationPolicyIfNeitherOpen() {
        let editorOpen = resolveEditorWindow()?.isVisible ?? false
        let settingsOpen = settingsWindow?.isVisible ?? false
        guard !editorOpen, !settingsOpen else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    var editorWindow: NSWindow? {
        resolveEditorWindow()
    }

    func registerEditorWindow(_ window: NSWindow?) {
        guard let window else { return }
        window.identifier = NSUserInterfaceItemIdentifier("editor-window")
        storedEditorWindow = window
    }

    /// `startingHidden` keeps the editor transparent until a capture carrier lands on its canvas, or until
    /// `revealEditor` fades it in (CK-247). Clicks still reach the window while it is hidden.
    func openEditor(startingHidden: Bool = false) {
        // While the editor is open Edison is a regular app: Dock icon, ⌘-Tab, and a menu bar with ⌘W and Edit.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.unhide(nil)

        editorFadeGeneration += 1
        EditorWindowHold.holdsHidden = startingHidden
        if let editorWindow = resolveEditorWindow() {
            if editorWindow.isMiniaturized {
                editorWindow.deminiaturize(nil)
            }
            editorWindow.alphaValue = startingHidden ? 0 : 1
            editorWindow.makeKeyAndOrderFront(nil)
            editorWindow.orderFrontRegardless()
            return
        }

        let generation = editorFadeGeneration
        openEditorAction?()
        DispatchQueue.main.async {
            guard let editorWindow = self.resolveEditorWindow() else { return }
            // A reveal in this same turn already set the visibility it wants.
            if generation == self.editorFadeGeneration {
                editorWindow.alphaValue = startingHidden ? 0 : 1
            }
            editorWindow.makeKeyAndOrderFront(nil)
            editorWindow.orderFrontRegardless()
        }
    }

    /// Fades the editor to full opacity: the chrome fade at the end of a carrier travel, or the opacity-only
    /// Reduce Motion fade. A no-op on an editor that is already visible.
    func revealEditor(duration: TimeInterval) {
        guard let editorWindow = resolveEditorWindow() else { return }
        editorFadeGeneration += 1
        EditorWindowHold.holdsHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            editorWindow.animator().alphaValue = 1
        }
    }

    /// Where the editor draws an image of `imageSize` at its default zoom, in global screen space, or nil until
    /// the editor has laid out.
    func editorCanvasScreenRect(imageSize: CGSize) -> CGRect? {
        guard let editorWindow = resolveEditorWindow(),
              let canvas = editorCanvas().view, canvas.window === editorWindow, !canvas.bounds.isEmpty else { return nil }
        let fitted = CaptureCarrierGeometry.editorFittedRect(
            imageSize: imageSize,
            canvasSize: canvas.bounds.size,
            padding: HubTheme.Space.x3
        )
        return editorWindow.convertToScreen(canvas.convert(fitted, to: nil))
    }

    /// Whether the editor is opaque and its canvas has drawn this session.
    func editorShows(sessionID: UUID?) -> Bool {
        guard let sessionID, let editorWindow = resolveEditorWindow() else { return false }
        return editorWindow.alphaValue >= 1 && editorCanvas().drawnSessionID == sessionID
    }

    /// Editor close: a 0.15 s opacity fade, then the window is removed and reset for the next open.
    func dismissEditor() {
        guard let editorWindow = resolveEditorWindow() else {
            revertActivationPolicyIfNeitherOpen()
            yieldFocusIfIdle()
            return
        }
        editorFadeGeneration += 1
        let generation = editorFadeGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = CaptureCarrierPlan.editorCloseFadeDuration
            editorWindow.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                // A reopen during the fade owns the window now: leave its state alone.
                guard generation == self.editorFadeGeneration else { return }
                editorWindow.orderOut(nil)
                editorWindow.alphaValue = 1
                self.revertActivationPolicyIfNeitherOpen()
                self.yieldFocusIfIdle()
            }
        }
    }

    func dismissHub() {
        hubRequestedVisible = false
        let windows = hubWindows()
        guard !windows.isEmpty else {
            hubWindow?.orderOut(nil)
            return
        }

        for window in windows {
            animateWindowOut(window)
        }
    }

    func dismissHubImmediately() {
        hubRequestedVisible = false
        let windows = hubWindows()
        guard !windows.isEmpty else {
            hubWindow?.orderOut(nil)
            return
        }

        for window in windows {
            window.orderOut(nil)
        }
    }

    func dismissHubForPasteBack() {
        dismissHubImmediately()
        // Only when Edison itself was active (the Hub opened over its editor or Settings) does focus need handing back.
        yieldFocusIfIdle()
    }

    /// Hands focus back to the app the user was in once no Edison window is left on screen.
    /// Hiding the app is what makes macOS reactivate the previous app.
    func yieldFocusIfIdle() {
        guard !hubRequestedVisible, NSApp.isActive else { return }
        let hasVisibleWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
        if !hasVisibleWindow {
            NSApp.hide(nil)
        }
    }

    var isHubPresented: Bool {
        if hubWindows().contains(where: isWindowPresented(_:)) {
            return true
        }
        return hubRequestedVisible
    }

    private func hubWindows() -> [NSWindow] {
        var candidates: [NSWindow] = []
        let appWindows = NSApp.windows

        if let hubWindow, appWindows.contains(hubWindow) {
            candidates.append(hubWindow)
        }

        for window in appWindows where matchesHubWindow(window) {
            if candidates.contains(where: { $0 === window }) {
                continue
            }
            candidates.append(window)
        }

        return candidates
    }

    private func resolveHubWindow(preferVisible: Bool = true) -> NSWindow? {
        let candidates = hubWindows()

        if preferVisible,
           let visibleWindow = candidates.first(where: isWindowPresented(_:)) {
            hubWindow = visibleWindow
            return visibleWindow
        }

        if let keyedWindow = candidates.first(where: \.isKeyWindow) {
            hubWindow = keyedWindow
            return keyedWindow
        }

        if let identifiedWindow = candidates.first(where: { $0.identifier?.rawValue == "hub-window" && $0.canBecomeKey }) {
            hubWindow = identifiedWindow
            return identifiedWindow
        }

        if let titledWindow = candidates.first(where: { $0.title == "Edison" && $0.canBecomeKey }) {
            hubWindow = titledWindow
            return titledWindow
        }

        return nil
    }

    private func resolveEditorWindow() -> NSWindow? {
        if let storedEditorWindow, NSApp.windows.contains(storedEditorWindow) {
            return storedEditorWindow
        }

        let fallback = NSApp.windows.first { $0.identifier?.rawValue == "editor-window" }
        if let fallback {
            storedEditorWindow = fallback
        }
        return fallback
    }

    private func animateWindowIn(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let finalFrame = window.frame
        var startFrame = finalFrame
        startFrame.origin.y = screen.visibleFrame.minY - finalFrame.height

        window.setFrame(startFrame, display: false)
        // Key from the first frame, so keys typed while the shelf slides in reach search.
        window.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = HubTheme.Anim.duration(HubTheme.Anim.windowSlideIn)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(finalFrame, display: true)
        }
    }

    private func animateWindowOut(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else {
            window.orderOut(nil)
            return
        }

        let startFrame = window.frame
        var endFrame = startFrame
        endFrame.origin.y = screen.visibleFrame.minY - startFrame.height

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = HubTheme.Anim.duration(HubTheme.Anim.windowSlideOut)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(endFrame, display: true)
        } completionHandler: {
            window.orderOut(nil)
            window.setFrame(startFrame, display: false)
            MainActor.assumeIsolated {
                self.yieldFocusIfIdle()
            }
        }
    }

    private func matchesHubWindow(_ window: NSWindow) -> Bool {
        guard window.canBecomeKey else { return false }
        if window.identifier?.rawValue == "hub-window" {
            return true
        }
        if window === hubWindow {
            return true
        }
        return window.title == "Edison"
    }

    private func isWindowPresented(_ window: NSWindow) -> Bool {
        // Not the occlusion state: the Hub's window exists before it is first opened, and only being on screen counts.
        window.isVisible || window.isKeyWindow
    }
}

extension Notification.Name {
    static let edisonHubWillOpen = Notification.Name("edison.hub.will-open")
}
