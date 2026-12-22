#if canImport(Testing)
import Testing
@testable import Edison

@MainActor
struct SettingsPaneTests {
    @Test("A pane saved by an older version opens where its controls went")
    func savedPanes() {
        let expected: [String: SettingsPane] = [
            "general": .general, "appearance": .appearance, "shortcuts": .shortcuts, "intelligence": .intelligence,
            "capture": .screenshots, "editor": .screenshots, "privacy": .clipboard, "permissions": .general,
            "somethingElse": .general
        ]
        for (saved, pane) in expected { #expect(SettingsPane(saved: saved) == pane, "\(saved)") }
        for pane in SettingsPane.allCases { #expect(SettingsPane(saved: pane.rawValue) == pane) }
    }

    @Test("Every shortcut action has exactly one row")
    func shortcutRows() {
        let rows = ShortcutSettingsPane.groups.flatMap(\.actions)
        #expect(rows.count == ShortcutAction.allCases.count)
        #expect(Set(rows) == Set(ShortcutAction.allCases))
    }

    @Test("A saved limit that isn't a standard choice still shows in its menu")
    func retentionOptions() {
        #expect(RetentionSection.options([100, 250], including: 175) == [100, 175, 250])
        #expect(RetentionSection.options([100, 250], including: 250) == [100, 250])
        #expect(RetentionSection.options([7, 30], including: nil) == [7, 30])
    }
}
#endif
