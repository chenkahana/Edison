import Foundation
#if canImport(AppKit)
import AppKit
import SwiftUI
#endif

#if canImport(Testing)
import Testing
@testable import Edison

/// The editor window bug: a frame saved by a build before the 920x620 minimum restored as-is
/// (AppKit does not apply `minSize` to autosaved frames), so the window opened at ~668 pt wide,
/// the size label wrapped one character per line, and the toolbar buttons crushed.
///
/// These tests pin the frame clamp and render the real editor at the offending width and at the
/// new floor, so the toolbar layout is reviewed as pixels, not assumed. PNGs go to
/// `$EDISON_UI_ARTIFACTS`, or a temp folder when it is unset; the Editor screenshots workflow uploads them.
@MainActor
struct EditorWindowLayoutTests {
    private static var outputDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("edison-ui-artifacts", isDirectory: true)
    }

    @Test("Restored frames below the minimum grow to it")
    func clampedEditorFrameGrowsToMinimum() {
        let minSize = NSSize(width: 920, height: 620)

        let small = AppDelegate.clampedEditorFrame(NSRect(x: 100, y: 200, width: 668, height: 500), minSize: minSize)
        #expect(small.size == minSize)

        // Height grows upward so the title bar stays where the user left it.
        #expect(small.maxY == 700)
        #expect(small.minX == 100)

        let narrowOnly = AppDelegate.clampedEditorFrame(NSRect(x: 0, y: 0, width: 800, height: 700), minSize: minSize)
        #expect(narrowOnly.width == 920)
        #expect(narrowOnly.height == 700)

        let fine = NSRect(x: 40, y: 50, width: 1000, height: 700)
        #expect(AppDelegate.clampedEditorFrame(fine, minSize: minSize) == fine)
    }

    @Test("Editor renders whole at the pre-fix restored width and at the 920 pt floor")
    func editorRendersAtNarrowAndMinimumWidths() throws {
        let appState = AppState(enableRuntimeServices: false)
        let draft = ScreenshotDraft(
            baseImageData: makeTestImageData(size: NSSize(width: 1400, height: 900)),
            fileNameHint: "Layout test"
        )
        appState.captureCoordinator.activeScreenshotSession = ScreenshotSession(draft: draft)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 668 pt is the frame an old build restored; 920 pt is the new floor.
        let widths: [(name: String, width: CGFloat)] = [("668-restored", 668), ("920-minimum", 920)]
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            for width in widths {
                try render(
                    appState,
                    size: NSSize(width: width.width, height: 620),
                    appearance: appearance,
                    to: directory.appendingPathComponent("editor-\(width.name)-\(name).png")
                )
            }
        }
    }

    private func render(_ appState: AppState, size: NSSize, appearance: NSAppearance.Name, to url: URL) throws {
        // No window on purpose: EditorWindowView sets `window.minSize = 920x620` when it resolves one,
        // which would clamp the 668 pt case, and a hosting view in a window sizes itself to its
        // intrinsic content size (668 came back as 711). Layout offscreen keeps the requested width.
        let host = NSHostingView(rootView: EditorWindowView().environmentObject(appState))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: appearance)
        // Let SwiftUI lay out and the canvas image load before the snapshot.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.layoutSubtreeIfNeeded()
        try #require(host.bounds.size == size, "host resized from \(size) to \(host.bounds.size)")
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
    }
}

extension EditorWindowLayoutTests {
    @Test("Capture native appearance views and verify editor export is theme independent")
    func renderSharedAppearances() throws {
        guard ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"] != nil else { return }
        let appState = AppState(enableRuntimeServices: false)
        let (name, defaults) = makeTestDefaults(label: "AppearanceShots")
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults)
        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        appState.captureCoordinator.setHistoryItems([
            makeTextItem("Launch notes • review copy"), makeTextItem("Edison keeps your recent clipboard items."),
            makeTextItem("https://example.com/release"), makeTextItem("Spacing, contrast, and keyboard focus")
        ])
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/edison-site-screenshot.jpg")
        let session = ScreenshotSession(draft: ScreenshotDraft(
            baseImageData: try Data(contentsOf: fixtureURL), fileNameHint: "Public Edison site fixture"
        ))
        let ink = CodableColor(red: 1, green: 0.58, blue: 0.1)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [
            ScreenshotAnnotation(kind: .rectangle, rect: CGRect(x: 360, y: 300, width: 580, height: 200), color: ink)
        ]))
        appState.captureCoordinator.activeScreenshotSession = session
        let before = try session.renderedPNGData()
        for (id, label) in [("nightshade", "darcula"), ("bright", "bright")] {
            store.preview("preset/\(id)")
            let palette = try #require(store.activePalette)
            try appearanceShot(
                AppearanceRoot(store: store) { HubView().environmentObject(appState) },
                size: NSSize(width: 1100, height: HubTheme.shelfWindowSize.height),
                scheme: palette.scheme, url: directory.appendingPathComponent("theme-\(label)-hub.png")
            )
            try appearanceShot(
                AppearanceRoot(store: store) { EditorWindowView().environmentObject(appState) },
                size: NSSize(width: 1000, height: 680), scheme: palette.scheme,
                url: directory.appendingPathComponent("theme-\(label)-editor.png")
            )
            #expect(session.currentSnapshot.annotations.first?.color == ink)
            #expect(try session.renderedPNGData() == before)
        }
        let darcula = try #require(store.presets.first { $0.id == "nightshade" })
        store.preview("preset/nightshade")
        defaults.set("appearance", forKey: "edison.settings.lastPane")
        try appearanceShot(AppearanceRoot(store: store, isSettings: true) {
            SettingsView().environmentObject(appState).defaultAppStorage(defaults)
        }, size: NSSize(width: 640, height: 480), scheme: .dark,
           url: directory.appendingPathComponent("theme-darcula-settings.png"), attachToWindow: true)
        var invalidSeed = darcula.palette
        invalidSeed.normal["main"] = "#FFFFFF"
        try appearanceShot(AppearanceRoot(store: store) {
            AppearanceThemeEditor(seed: AppearanceEditorSeed(name: "My Amber", palette: invalidSeed), store: store)
        }, size: NSSize(width: 510, height: 640), scheme: .dark,
           url: directory.appendingPathComponent("theme-invalid-custom.png"))
        store.cancel()
        #expect(store.activePalette == nil)
    }

    @Test("Render all six Settings panes in light and dark")
    func renderSettingsPanes() throws {
        guard ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"] != nil else { return }
        _ = NSApplication.shared
        let (name, defaults) = makeTestDefaults(label: "SettingsPaneShots")
        let directory = Self.outputDirectory
        let historyDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: historyDirectory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let appState = AppState(enableRuntimeServices: false, historyStore: HistoryStore(storageDirectory: historyDirectory))
        let store = AppearanceStore(defaults: defaults)
        let settings = appState.settings
        let shortcuts = appState.shortcutStore.current

        // These are native view renders, not an interactive test of the app's Settings scene.
        for pane in SettingsPane.allCases {
            var renders = Set<Data>()
            defaults.set(pane.rawValue, forKey: "edison.settings.lastPane")
            for scheme: AppearanceScheme in [.light, .dark] {
                let url = directory.appendingPathComponent("settings-\(pane.rawValue)-\(scheme.rawValue).png")
                try appearanceShot(AppearanceRoot(store: store, isSettings: true) {
                    SettingsView()
                        .environmentObject(appState)
                        .defaultAppStorage(defaults)
                }, size: NSSize(width: SettingsView.width, height: SettingsView.maximumHeight),
                   scheme: scheme, url: url, attachToWindow: true)
                renders.insert(try Data(contentsOf: url))
            }
            #expect(renders.count == 2, "Light and dark should differ for \(pane.rawValue)")
        }
        for scheme: AppearanceScheme in [.light, .dark] {
            let renders = try SettingsPane.allCases.map { pane in
                let url = directory.appendingPathComponent("settings-\(pane.rawValue)-\(scheme.rawValue).png")
                return try Data(contentsOf: url)
            }
            #expect(Set(renders).count == SettingsPane.allCases.count, "The six \(scheme.rawValue) panes must render distinct images")
        }
        #expect(appState.settings == settings)
        #expect(appState.shortcutStore.current == shortcuts)
    }

    @Test("Render real Hub controls with distinct focus and selection in light and dark")
    func renderHubDesignLanguage() throws {
        guard ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"] != nil else { return }
        _ = NSApplication.shared
        let code = "func checkToken() {\n\tlet token = \"A0O02\"\n}"
        let item = makeTextItem(code)
        #expect(item.contentKind == .code)
        #expect(HubCodePreview.displayText(code).contains("A0O02"))
        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for scheme: AppearanceScheme in [.light, .dark] {
            for focus in [false, true] {
                try appearanceShot(
                    HubDesignLanguageFixture(item: item, isKeyboardFocused: focus)
                        .environment(\.colorScheme, scheme == .dark ? .dark : .light),
                    size: NSSize(width: 540, height: 270), scheme: scheme,
                    url: directory.appendingPathComponent("hub-language-\(scheme.rawValue)-\(focus ? "focused" : "selected").png"),
                    attachToWindow: true
                )
            }
            let before = try Data(contentsOf: directory.appendingPathComponent("hub-language-\(scheme.rawValue)-selected.png"))
            let after = try Data(contentsOf: directory.appendingPathComponent("hub-language-\(scheme.rawValue)-focused.png"))
            #expect(before != after, "Keyboard focus should change the rendered pixels")
        }
    }

    @Test("A preview updates the open Hub and editor, leaves Settings native, and ends when Settings closes")
    func liveAppearanceAcrossExistingWindows() async throws {
        _ = NSApplication.shared
        let (name, defaults) = makeTestDefaults(label: "LiveAppearance")
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults)
        let settings = appearanceFixtureWindow(store, isSettings: true)
        let hub = appearanceFixtureWindow(store)
        let editor = appearanceFixtureWindow(store)
        defer {
            settings.orderOut(nil)
            hub.orderOut(nil)
            editor.orderOut(nil)
        }
        let windows = [hub, editor]
        try await Task.sleep(for: .milliseconds(350))
        // An unthemed native window at launch is inherited, not explicitly pinned.
        for window in windows + [settings] { #expect(window.appearance == nil) }
        store.preview("preset/nightshade")
        try await Task.sleep(for: .milliseconds(350))
        for window in windows {
            #expect(window.appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        }
        #expect(settings.appearance == nil)
        store.apply()
        store.preview("preset/bright")
        try await Task.sleep(for: .milliseconds(350))
        for window in windows {
            #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        }
        settings.close()
        try await Task.sleep(for: .milliseconds(350))
        #expect(store.selection == "preset/nightshade")
        #expect(store.previewSelection == nil)
        #expect(hub.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        #expect(editor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        store.restoreSystem()
        try await Task.sleep(for: .milliseconds(350))
        #expect(hub.appearance == nil)
        #expect(editor.appearance == nil)
    }

    private func appearanceFixtureWindow(_ store: AppearanceStore, isSettings: Bool = false) -> NSWindow {
        let host = NSHostingView(rootView: AppearanceRoot(store: store, isSettings: isSettings) {
            Text("Theme fixture").frame(width: 160, height: 100)
        })
        let frame = NSRect(x: -10_000, y: -10_000, width: 160, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return window
    }

    private func appearanceShot<Content: View>(_ content: Content, size: NSSize,
                                               scheme: AppearanceScheme, url: URL,
                                               attachToWindow: Bool = false) throws {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        host.appearance = appearance
        let window: NSWindow? = attachToWindow
            ? NSWindow(contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            : nil
        if let window {
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            window.orderFrontRegardless()
        }
        defer { window?.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }
}

/// Mounts a real shelf card on real Hub glass with both visual states, independent of
/// whether the offscreen runner allows the window to become key. This is a rendering test;
/// the normal Shelf/Grid callers still derive this state from SwiftUI keyboard focus.
private struct HubDesignLanguageFixture: View {
    let item: ClipboardItem
    let isKeyboardFocused: Bool
    @FocusState private var focusedField: HubFocusTarget?

    var body: some View {
        ZStack(alignment: .topLeading) {
            HubGlassBackground()
            HubShelfCardView(
                item: item, focusedField: $focusedField, sideLength: 188,
                collections: [], isSelected: true, isKeyboardFocused: isKeyboardFocused, quickPasteNumber: 1,
                isInCollection: { _ in false }, onSelect: {}, onActivate: {},
                onPasteAsPlainText: {}, onCopy: {}, onToggleFavorite: {},
                onToggleCollectionMembership: { _ in }, onExport: {}, onShare: {}, onDelete: {},
                makeDragItemProvider: { NSItemProvider() }
            )
            .padding(28)
        }
    }
}

#endif
