#if canImport(AppKit) && canImport(Testing)
import AppKit
import SwiftUI
import Testing
@testable import Edison

/// Increase Contrast as Edison draws it. The Mac's setting is never touched: these tests answer
/// `NSWorkspace.accessibilityDisplayShouldIncreaseContrast` themselves, inside the test process.
/// Naming a high-contrast NSAppearance is not enough; macOS resolves it to plain Aqua while the setting is off.
/// They measure drawn pixels, since a strong color can still reach the screen diluted.
@MainActor
@Suite(.serialized)
struct HubIncreaseContrastTests {
    private static let presets = ["system", "noir", "bright", "nightshade", "neon", "linen", "tide"]

    @Test("Unselected card and row outlines reach 3:1 against their own fill", arguments: presets)
    func outlinesReachThreeToOne(preset: String) throws {
        for look in try looks(preset) {
            for layout in ["card", "row"] {
                let rep = try render(ItemFixture(isRow: layout == "row"), look, name: "\(preset)-\(layout)")
                // The right edge, below the tinted card header and clear of the text.
                let stroke = try color(rep, x: 219.5, y: 100)
                let fill = try color(rep, x: 214, y: 100)
                let ratio = stroke.contrast(with: fill)
                #expect(ratio >= 3, "\(preset) \(look.scheme) \(layout): \(stroke.hex) on \(fill.hex)")
            }
        }
    }

    @Test("The opaque Hub shell has an outline of at least 3:1", arguments: presets)
    func shellOutlineReachesThreeToOne(preset: String) throws {
        for look in try looks(preset) {
            // Increase Contrast turns Reduce Transparency on, so this is the shell it draws.
            let rep = try render(HubGlassBackground(outlinesOpaqueShell: true).environment(\._accessibilityReduceTransparency, true),
                                 look, name: "\(preset)-shell")
            let stroke = try color(rep, x: 239.5, y: 100)
            let fill = try color(rep, x: 230, y: 100)
            let ratio = stroke.contrast(with: fill)
            #expect(ratio >= 3, "\(preset) \(look.scheme) shell: \(stroke.hex) on \(fill.hex)")
        }
    }

    private struct Look {
        let scheme: ColorScheme
        let presetID: String?
    }

    private func looks(_ preset: String) throws -> [Look] {
        if preset == "system" { return [Look(scheme: .light, presetID: nil), Look(scheme: .dark, presetID: nil)] }
        let palette = try #require(AppearanceCatalog.bundled?.presets.first { $0.id == preset }?.palette)
        return [Look(scheme: palette.scheme == .dark ? .dark : .light, presetID: preset)]
    }

    private func render(_ content: some View, _ look: Look, name: String) throws -> NSBitmapImageRep {
        let (suite, defaults) = makeTestDefaults(label: "Contrast")
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppearanceStore(defaults: defaults)
        if let id = look.presetID { store.preview("preset/\(id)") }
        let base = store.activePalette?.rgb(.background)?.color ?? HubTheme.opaqueFallback

        let restore = try answerIncreaseContrast(true)
        defer { restore() }
        let host = NSHostingView(rootView: AppearanceRoot(store: store) {
            content.frame(width: 240, height: 240).background(base)
        }.environment(\.colorScheme, look.scheme))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 240, height: 240)
        host.appearance = NSAppearance(named: look.scheme == .dark ? .darkAqua : .aqua)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let path = ProcessInfo.processInfo.environment["EDISON_UI_ARTIFACTS"], !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("contrast-\(name)-\(look.scheme).png"))
        }
        return rep
    }

    /// Replaces the getter in this process only; the returned closure puts the original back.
    private func answerIncreaseContrast(_ value: Bool) throws -> () -> Void {
        let selector = #selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast)
        let method = try #require(class_getInstanceMethod(NSWorkspace.self, selector))
        let answer: @convention(block) (NSWorkspace) -> Bool = { _ in value }
        let original = method_setImplementation(method, imp_implementationWithBlock(answer))
        return { _ = method_setImplementation(method, original) }
    }

    /// The pixel at a point, from the top left.
    private func color(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> AppearanceRGB {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        let pixel = try #require(rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
        return AppearanceRGB(red: pixel.redComponent, green: pixel.greenComponent, blue: pixel.blueComponent)
    }
}

/// One real unselected item, 200 pt wide with 20 pt around it.
private struct ItemFixture: View {
    let isRow: Bool
    @FocusState private var focusedField: HubFocusTarget?

    var body: some View {
        Group {
            if isRow { row } else { card }
        }
        .padding(20)
    }

    private var row: some View {
        HubListRowView(
            item: makeTextItem("Hi"), focusedField: $focusedField, collections: [], isSelected: false,
            isInCollection: { _ in false }, onSelect: {}, onActivate: {},
            onPasteAsPlainText: {}, onCopy: {}, onToggleFavorite: {},
            onToggleCollectionMembership: { _ in }, onExport: {}, onShare: {}, onDelete: {},
            makeDragItemProvider: { NSItemProvider() }
        )
    }

    private var card: some View {
        HubShelfCardView(
            item: makeTextItem("Hi"), focusedField: $focusedField, sideLength: 200,
            collections: [], isSelected: false, isKeyboardFocused: false,
            isInCollection: { _ in false }, onSelect: {}, onActivate: {},
            onPasteAsPlainText: {}, onCopy: {}, onToggleFavorite: {},
            onToggleCollectionMembership: { _ in }, onExport: {}, onShare: {}, onDelete: {},
            makeDragItemProvider: { NSItemProvider() }
        )
    }
}
#endif
