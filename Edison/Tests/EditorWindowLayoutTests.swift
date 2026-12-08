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
        let host = NSHostingView(rootView: EditorWindowView().environmentObject(appState))
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: appearance)
        // Borderless: a titled window enforces a minimum width, which would silently widen the
        // 668 pt case (as it did to 711 pt) and fake the proof.
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        // Let SwiftUI lay out and the canvas image load before the snapshot.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        host.layoutSubtreeIfNeeded()
        try #require(host.bounds.size == size, "host resized from \(size) to \(host.bounds.size)")
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}
#endif
