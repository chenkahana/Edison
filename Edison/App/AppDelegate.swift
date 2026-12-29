import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let windowRouter = WindowRouter()
    lazy var appState = AppState()
    let appearanceStore = AppearanceStore()
    private var statusController: StatusBarController?
    // The Hub and editor are AppKit-owned so they can always be opened; SwiftUI only creates
    // scene windows when it chooses to, which left the app with no window to show.
    private var hubWindow: NSWindow?
    private var editorWindow: NSWindow?
    private var firstRunWindow: NSWindow?
    private let firstRunDoneKey = "edison.firstRun.done"
    #if SPARKLE
    private let updater = Updater()
    #endif

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if !DEBUG
        SingleInstance.ensure()
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        TemporaryFiles.purgeAll()
        appState.windowRouter = windowRouter
        windowRouter.setOpenHubAction { [weak self] in self?.makeHubWindow() }
        windowRouter.setOpenEditorAction { [weak self] in self?.makeEditorWindow() }
        appState.onHistoryLoaded = { [weak self] in self?.prepareHubWhenIdle() }
        showFirstRunIfNeeded()
        statusController = StatusBarController(
            actions: .init(
                openHub: {
                    // Same path as the shortcut: toggles, and remembers the app to paste back into.
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.openHub.rawValue
                    )
                },
                captureScreenshot: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.captureScreenshot.rawValue
                    )
                },
                captureWindow: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.captureWindow.rawValue
                    )
                },
                captureFullScreen: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.captureFullScreen.rawValue
                    )
                },
                capturePreviousArea: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.capturePreviousArea.rawValue
                    )
                },
                canCapturePreviousArea: { [weak self] in
                    self?.appState.canCapturePreviousArea ?? false
                },
                editLastScreenshot: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.editLastScreenshot.rawValue
                    )
                },
                canEditLastScreenshot: { [weak self] in
                    self?.appState.lastScreenshotSession != nil
                },
                toggleHistoryPause: {
                    NotificationCenter.default.post(
                        name: .edisonShortcutActionRequested,
                        object: ShortcutAction.toggleHistoryPause.rawValue
                    )
                },
                openSettings: { [weak self] in
                    self?.windowRouter.openSettings()
                },
                quit: {
                    NSApp.terminate(nil)
                },
                shortcuts: { [weak self] in
                    self?.appState.shortcutStore.current ?? .default
                },
                checkForUpdates: checkForUpdatesAction
            )
        )
    }

    private var checkForUpdatesAction: (() -> Void)? {
        #if SPARKLE
        return { [weak self] in self?.updater.checkForUpdates() }
        #else
        return nil
        #endif
    }

    /// Building the Hub blocks the main thread for up to a second. It happens while nobody is using the Mac, so neither the
    /// first opening nor a capture waits for it. The window stays off screen. Opening the Hub first builds it as before.
    private func prepareHubWhenIdle(loadedAt: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard hubWindow == nil else { return }
        let wait = HubPreparation.wait(
            sinceLoad: ProcessInfo.processInfo.systemUptime - loadedAt,
            sinceInput: HubPreparation.secondsSinceInput,
            isInUse: NSApp.keyWindow != nil
        )
        guard let wait else { return makeHubWindow() }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.prepareHubWhenIdle(loadedAt: loadedAt) }
    }

    private func makeHubWindow() {
        guard hubWindow == nil else { return }
        // A non-activating panel takes keys without activating Edison, so the app you were in stays
        // active: its selection stays lit and paste-back needs no re-activation.
        let window = HubPanel(
            contentRect: NSRect(origin: .zero, size: HubTheme.shelfWindowSize),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = makeHostingController(rootView: AppearanceRoot(store: appearanceStore) { HubView() })
        window.setContentSize(HubTheme.shelfWindowSize)
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.title = "Edison"
        HubShelfWindowStyle.apply(to: window)
        hubWindow = window
    }

    private func makeEditorWindow() {
        guard editorWindow == nil else { return }
        let window = makeWindow(
            rootView: AppearanceRoot(store: appearanceStore) { EditorWindowView() },
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            size: NSSize(width: 1120, height: 760)
        )
        window.title = "Screenshot Editor"
        window.identifier = NSUserInterfaceItemIdentifier("editor-window")
        window.minSize = NSSize(width: 920, height: 620)
        window.center()
        window.setFrameAutosaveName("EdisonScreenshotEditor")
        // AppKit restores the autosaved frame without applying minSize, so a frame saved by a build
        // before the 920x620 minimum existed comes back too small and the toolbar crushes.
        window.setFrame(Self.clampedEditorFrame(window.frame, minSize: window.minSize), display: false)
        editorWindow = window
    }

    /// Grows a restored editor frame up to the window minimum. Height grows upward so the title bar
    /// stays where the user left it.
    static func clampedEditorFrame(_ frame: NSRect, minSize: NSSize) -> NSRect {
        guard frame.width < minSize.width || frame.height < minSize.height else { return frame }
        let size = NSSize(width: max(frame.width, minSize.width), height: max(frame.height, minSize.height))
        return NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// New installs get one welcome window. Anyone with history already knows Edison, so they never see it.
    private func showFirstRunIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: firstRunDoneKey) else { return }
        let historyFile = HistoryStore.storageDirectory.appendingPathComponent("history.json")
        guard !FileManager.default.fileExists(atPath: historyFile.path) else {
            defaults.set(true, forKey: firstRunDoneKey)
            return
        }

        let window = makeWindow(
            rootView: FirstRunView { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(true, forKey: self.firstRunDoneKey)
                self.firstRunWindow?.close()
                self.firstRunWindow = nil
            },
            // No close button: Done is the one way out, so finishing is never mistaken for skipping.
            styleMask: [.titled],
            size: NSSize(width: 460, height: 400)
        )
        window.title = "Welcome to Edison"
        sizeToFitContent(window)
        window.center()
        firstRunWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func sizeToFitContent(_ window: NSWindow) {
        if let size = window.contentViewController?.view.fittingSize, size.height > 0 {
            window.setContentSize(size)
        }
    }

    private func makeHostingController<Content: View>(rootView: Content) -> NSViewController {
        let controller = NSHostingController(rootView: rootView.environmentObject(appState))
        controller.sizingOptions = []
        return controller
    }

    private func makeWindow<Content: View>(rootView: Content, styleMask: NSWindow.StyleMask, size: NSSize) -> NSWindow {
        let window = NSWindow(contentViewController: makeHostingController(rootView: rootView))
        window.styleMask = styleMask
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        return window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // History saves are coalesced for a moment; don't lose the last change on quit.
        appState.flushHistory()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return false }
        windowRouter.openHub()
        return true
    }
}

/// When to build the Hub's window before it is first opened.
enum HubPreparation {
    static let secondsAfterLoad: TimeInterval = 30
    static let secondsWithoutInput: TimeInterval = 10

    /// Seconds since the last key, click, scroll or pointer move in any app.
    static var secondsSinceInput: TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// How long to wait before looking again, or nil to build it now. `isInUse` is whether an Edison window has the keyboard.
    static func wait(sinceLoad: TimeInterval, sinceInput: TimeInterval, isInUse: Bool) -> TimeInterval? {
        let wait = max(secondsAfterLoad - sinceLoad, secondsWithoutInput - sinceInput)
        if wait > 0 { return max(wait, 1) }
        return isInUse ? secondsWithoutInput : nil
    }
}

/// The Hub's window. A non-activating panel still becomes key so search and the arrow keys work.
final class HubPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
