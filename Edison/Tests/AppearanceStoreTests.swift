import CryptoKit
import Foundation
import Testing
@testable import Edison

@MainActor
struct AppearanceStoreTests {
    @Test func pinnedCatalogPassesContrast() throws {
        let catalog = try #require(AppearanceCatalog.bundled)
        #expect(catalog.schemaVersion == 1)
        #expect(catalog.catalogVersion == "0.1.0-proposal.3")
        #expect(catalog.sourceSHA256 == "6fffe97e399545cf2707ad8a0c068619effb830cea0c4d8f15ade093100da620")
        #expect(catalog.presets.map(\.id) == ["noir", "bright", "nightshade", "neon", "linen", "tide"])
        for preset in catalog.presets {
            #expect(preset.palette.problems(increasedContrast: false).isEmpty)
            #expect(preset.palette.problems(increasedContrast: true).isEmpty)
        }
    }

    @Test func stockResourceBytesMatchGeneratedDesignPin() throws {
        let resource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/catalog.generated.json")
        let bytes = try Data(contentsOf: resource)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "a0c29f0d180b745860131c9525739399e7f51ea4e640e755f516cf70630d8e63",
                "Stock values are owned by design. Regenerate this exact artifact from the reviewed design revision; do not edit it here.")
    }

    @Test func previewEveryPresetAndPersistOnlyOnApply() throws {
        let (name, defaults) = makeTestDefaults(label: "Appearance")
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults)
        #expect(store.selection == "system")
        #expect(store.activePalette == nil)
        for preset in store.presets {
            store.preview("preset/\(preset.id)")
            #expect(store.activePalette == preset.palette)
            #expect(AppearanceStore(defaults: defaults).activePalette == nil)
        }
        store.cancel()
        #expect(store.activePalette == nil)
        store.preview("preset/nightshade")
        store.apply()
        let relaunch = AppearanceStore(defaults: defaults)
        #expect(relaunch.selection == "preset/nightshade")
        #expect(relaunch.activePalette?.scheme == .dark)
        relaunch.preview("system")
        #expect(relaunch.activePalette == nil)
        relaunch.cancel()
        #expect(relaunch.activePalette?.scheme == .dark)
        relaunch.preview("system")
        relaunch.apply()
        #expect(AppearanceStore(defaults: defaults).selection == "system")
    }

    @Test func customCreateEditCancelDeleteAndReload() throws {
        let (name, defaults) = makeTestDefaults(label: "Custom")
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults)
        let seed = try #require(store.presets.first { $0.id == "nightshade" })
        var colors = seed.palette.normal
        colors["main"] = "#242120"
        let created = try #require(AppearancePalette.custom(scheme: seed.palette.scheme, colors: colors).palette)
        let id = UUID()
        store.previewDraft(created)
        #expect(store.activePalette == created)
        #expect(defaults.data(forKey: AppearanceStore.key) == nil)
        store.cancel()
        #expect(store.activePalette == nil)
        #expect(!store.save(LocalAppearanceTheme(id: id, name: " \n", palette: created)))
        #expect(store.save(LocalAppearanceTheme(id: id, name: " My Amber ", palette: created)))
        let relaunched = AppearanceStore(defaults: defaults)
        #expect(relaunched.customThemes.first?.name == "My Amber")
        #expect(relaunched.activePalette?.normal["main"] == "#242120")
        #expect(relaunched.save(LocalAppearanceTheme(id: id, name: "Amber Edit", palette: created)))
        #expect(relaunched.customThemes.map(\.name) == ["Amber Edit"])
        let duplicate = UUID()
        #expect(relaunched.save(LocalAppearanceTheme(id: duplicate, name: "Amber Copy", palette: created)))
        relaunched.delete(duplicate)
        #expect(relaunched.selection == "system")
        #expect(relaunched.customThemes.map(\.id) == [id])
    }

    @Test func invalidColorsAndUnreadableSavedSelectionsDoNotReplaceSystem() throws {
        let (name, defaults) = makeTestDefaults(label: "Corrupt")
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults)
        let seed = try #require(store.presets.first { $0.id == "bright" })
        var colors = seed.palette.normal
        colors["main"] = "#010101"
        let invalid = AppearancePalette.custom(scheme: .light, colors: colors)
        #expect(invalid.palette == nil)
        #expect(invalid.problems.contains { $0.contains("Main must be lighter") })
        #expect(AppearanceRGB(hex: "#12345678") == nil)
        #expect(AppearanceRGB(hex: "#gg0000") == nil)
        let raw = Data(#"{"version":1,"selection":"preset/future","customThemes":[]}"#.utf8)
        defaults.set(raw, forKey: AppearanceStore.key)
        #expect(AppearanceStore(defaults: defaults).selection == "system")
        #expect(defaults.data(forKey: AppearanceStore.key) == raw)
        defaults.set(Data([8, 9]), forKey: AppearanceStore.key)
        #expect(AppearanceStore(defaults: defaults).activePalette == nil)
        #expect(defaults.data(forKey: AppearanceStore.key) == Data([8, 9]))
    }
}
