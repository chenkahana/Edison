import Combine
import Foundation

struct LocalAppearanceTheme: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var palette: AppearancePalette

    static func cleanName(_ name: String) -> String? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 40,
              cleaned.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return cleaned
    }
}

@MainActor
final class AppearanceStore: ObservableObject {
    private struct Preferences: Codable {
        let version: Int
        var selection: String
        var customThemes: [LocalAppearanceTheme]

        static let empty = Preferences(version: 1, selection: "system", customThemes: [])
    }

    static let key = "edison.appearance.v1"
    static let system = "system"
    private let defaults: UserDefaults
    private let catalog: AppearanceCatalog?
    @Published private var preferences: Preferences
    @Published private(set) var previewSelection: String?
    @Published private(set) var draftPreview: AppearancePalette?

    init(defaults: UserDefaults = .standard, catalog: AppearanceCatalog? = AppearanceCatalog.bundled) {
        self.defaults = defaults
        self.catalog = catalog
        if let data = defaults.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Preferences.self, from: data), stored.version == 1 {
            preferences = stored
        } else {
            preferences = .empty
        }
    }

    var presets: [AppearancePreset] { catalog?.presets ?? [] }
    var customThemes: [LocalAppearanceTheme] {
        preferences.customThemes.filter { Self.valid($0.palette) && LocalAppearanceTheme.cleanName($0.name) != nil }
    }
    var selection: String { palette(for: preferences.selection) == nil ? Self.system : preferences.selection }
    var activePalette: AppearancePalette? {
        draftPreview ?? palette(for: previewSelection ?? selection)
    }

    func palette(for choice: String) -> AppearancePalette? {
        if choice.hasPrefix("preset/") {
            return presets.first(where: { "preset/\($0.id)" == choice })?.palette
        }
        if choice.hasPrefix("custom/") {
            return customThemes.first(where: { "custom/\($0.id.uuidString)" == choice })?.palette
        }
        return nil
    }

    func preview(_ choice: String) {
        draftPreview = nil
        guard choice == Self.system || palette(for: choice) != nil else { return }
        previewSelection = choice == selection ? nil : choice
    }

    func previewDraft(_ palette: AppearancePalette?) {
        draftPreview = palette.flatMap { Self.valid($0) ? $0 : nil }
    }

    func cancel() {
        previewSelection = nil
        draftPreview = nil
    }

    func apply() {
        guard let previewSelection else { return }
        var copy = preferences
        copy.selection = previewSelection
        if commit(copy) { cancel() }
    }

    func restoreSystem() {
        var copy = preferences
        copy.selection = Self.system
        if commit(copy) { cancel() }
    }

    @discardableResult
    func save(_ theme: LocalAppearanceTheme) -> Bool {
        guard let name = LocalAppearanceTheme.cleanName(theme.name), Self.valid(theme.palette) else { return false }
        var copy = preferences
        var updated = theme
        updated.name = name
        if let index = copy.customThemes.firstIndex(where: { $0.id == theme.id }) {
            copy.customThemes[index] = updated
        } else {
            copy.customThemes.append(updated)
        }
        copy.selection = "custom/\(theme.id.uuidString)"
        guard commit(copy) else { return false }
        cancel()
        return true
    }

    func delete(_ id: UUID) {
        var copy = preferences
        let choice = "custom/\(id.uuidString)"
        copy.customThemes.removeAll { $0.id == id }
        if copy.selection == choice { copy.selection = Self.system }
        guard commit(copy) else { return }
        if previewSelection == choice { cancel() }
    }

    private func commit(_ updated: Preferences) -> Bool {
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(data, forKey: Self.key)
        preferences = updated
        return true
    }

    private static func valid(_ palette: AppearancePalette) -> Bool {
        palette.problems(increasedContrast: false).isEmpty && palette.problems(increasedContrast: true).isEmpty
    }
}
