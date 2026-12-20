import Foundation
#if canImport(AppKit)
import AppKit
import SwiftUI
#endif

#if canImport(Testing)
import Testing
@testable import Edison

/// Seeds a real screenshot of the Edison site as a screenshot item, reads its text with the app's own Vision
/// analyzer, runs the app's real search for "meet Edison", and renders the real Hub at three beats (empty search,
/// query typed, matching result) to PNGs. Nothing here is a mockup: the pixels come from `HubView` itself.
///
/// PNGs go to `$EDISON_UI_ARTIFACTS`, or a temp folder when it is unset. The Search screenshots workflow uploads them.
@MainActor
@Suite(.serialized)
struct SiteScreenshotSearchTests {
    private static let query = "meet Edison"

    private static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // Edison
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("Fixtures/edison-site-screenshot.jpg")
    }

    private static var outputDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("edison-ui-artifacts", isDirectory: true)
    }

    private func pngData(from imageURL: URL, maxPixelSize: Int? = nil) throws -> Data {
        let image: CGImage
        if let maxPixelSize {
            image = try #require(OnDeviceImageAnalyzer.downscaledImage(at: imageURL, maximumPixelSize: maxPixelSize))
        } else {
            let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
            image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    private func seededScreenshotItem() throws -> ClipboardItem {
        let id = UUID()
        let full = try pngData(from: Self.fixtureURL)
        let thumb = try pngData(from: Self.fixtureURL, maxPixelSize: 480)
        let item = ClipboardItem(
            id: id,
            createdAt: .now,
            payload: .image(ClipboardImageData(
                imagePath: try ImageStore.save(imageData: full, id: id),
                thumbnailPath: try ImageStore.saveThumbnail(data: thumb, id: id)
            ))
        )
        return item
    }

    private func render(_ appState: AppState, appearance: NSAppearance.Name, to url: URL) throws {
        let size = HubTheme.shelfWindowSize
        let host = NSHostingView(rootView: HubView().environmentObject(appState))
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        // Let SwiftUI lay out and the card thumbnails load before the snapshot.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
        window.orderOut(nil)
    }

    @Test("Searching \"meet Edison\" finds the seeded site screenshot, and the real Hub renders each step")
    func searchFindsTheSeededScreenshot() throws {
        let item = try seededScreenshotItem()
        defer {
            if case let .image(data) = item.payload {
                for path in [data.imagePath, data.thumbnailPath] {
                    try? FileManager.default.removeItem(at: ImageStore.imagesDirectoryURL.appendingPathComponent(path))
                }
            }
        }

        // The app's own on-device pass reads the text in the image.
        let analysis = try #require(OnDeviceImageAnalyzer.analyze(
            imageURL: ImageStore.imagesDirectoryURL.appendingPathComponent({
                guard case let .image(data) = item.payload else { return "" }
                return data.imagePath
            }())
        ))
        let recognized = try #require(analysis.recognizedText)
        #expect(recognized.localizedCaseInsensitiveContains("meet edison"), "Vision read: \(recognized.prefix(300))")

        var seeded = item
        seeded.intelligence = ClipboardIntelligence(
            recognizedText: analysis.recognizedText,
            imageLabels: analysis.labels,
            barcodePayload: analysis.barcodePayload
        )
        let others = [
            makeTextItem("Ship Edison 2.1 on Friday: editor tools, typed cards, pause history."),
            makeTextItem("hello@example.com"),
            makeTextItem("func paste(_ item: ClipboardItem) { guard item.isReady else { return } }")
        ]
        let history = [seeded] + others

        // Real search engine, as the Hub uses it.
        let hits = HistorySearchEngine().filter(query: Self.query, in: history)
        #expect(hits.map(\.id) == [seeded.id])

        // Real app state and Hub UI, rendered at three beats in both appearances.
        let appState = AppState(enableRuntimeServices: false)
        appState.captureCoordinator.setHistoryItems(history)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            appState.activeQuery = ""
            try render(appState, appearance: appearance, to: directory.appendingPathComponent("01-empty-search-\(name).png"))
            appState.activeQuery = Self.query
            #expect(appState.filteredItems.first?.id == seeded.id)
            try render(appState, appearance: appearance, to: directory.appendingPathComponent("02-query-typed-\(name).png"))
            #expect(appState.filteredItems.first?.id == seeded.id)
            try render(appState, appearance: appearance, to: directory.appendingPathComponent("03-result-\(name).png"))
        }
    }

    @Test("Shelf cards fit below a wrapped Hub header, leaving both focus edges inside the rail")
    func shelfCardsFitShortRail() {
        let available: CGFloat = 142
        let side = HubTheme.shelfCardSide(for: available)
        #expect(side == 130)
        #expect(side + HubTheme.Space.x1 + HubTheme.Space.x2 == available)
        #expect(HubTheme.shelfCardSide(for: 210) == HubTheme.cardSide(for: 210))
        #expect(HubTheme.shelfCardSide(for: 400) == HubTheme.maximumCardSide)
        #expect(HubTheme.shelfCardSide(for: 0) == 0)
    }

    @Test("Actual Edison Hub accepts search, Tab and reverse Tab in a real non-activating panel")
    func hubKeyboardRoundTrip() throws {
        guard ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"] != nil else { return }
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        defer { _ = app.setActivationPolicy(previousPolicy) }
        try #require(app.setActivationPolicy(.regular), "Test process could not become an AppKit app")
        app.activate(ignoringOtherApps: true)

        let appState = AppState(enableRuntimeServices: false)
        let (name, defaults) = makeTestDefaults(label: "HubKeyboardRoundTrip")
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "hub.accessibilityBannerDismissed")
        appState.captureCoordinator.setHistoryItems([makeTextItem("alpha clipboard fixture"), makeTextItem("beta clipboard fixture")])
        let root = HubView().environmentObject(appState).defaultAppStorage(defaults)
        let window = HubPanel(
            contentRect: NSRect(origin: .zero, size: HubTheme.shelfWindowSize),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.contentViewController = NSHostingController(rootView: root)
        let host = try #require(window.contentView)
        let router = WindowRouter()
        appState.windowRouter = router
        router.registerHubWindow(window)
        defer { window.orderOut(nil) }
        router.openHub()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        try #require(window.isKeyWindow, "Hosted CI did not grant the actual Hub panel keyboard focus")

        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func capture(_ name: String) throws {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("hub-keyboard-\(name).png"), options: .atomic)
        }
        func press(_ keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ))
            // Dispatch through NSApplication, not directly to the field, so the real Hub
            // local event monitor and normal AppKit responder chain both see the key.
            app.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }

        try capture("01-open")
        try press(3, characters: "f", modifiers: .command)
        try #require(HubKeyInterception.isTextInputResponder(window.firstResponder), "Command-F did not focus Hub Search")
        try press(0, characters: "a")
        #expect(appState.activeQuery == "a")
        try capture("02-search-focus")
        try press(48, characters: "\t")
        try capture("03-tab-forward")
        try #require(!HubKeyInterception.isTextInputResponder(window.firstResponder), "Tab did not leave Hub Search")
        try press(48, characters: "\u{19}", modifiers: .shift)
        try capture("04-shift-tab-back")
        #expect(HubKeyInterception.isTextInputResponder(window.firstResponder), "Shift-Tab did not return to Hub Search")
    }

}
#endif
