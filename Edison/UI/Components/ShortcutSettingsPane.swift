import SwiftUI

struct ShortcutSettingsPane: View {
    @EnvironmentObject private var appState: AppState
    /// Holds a conflicting set until it is resolved; only a valid set is saved.
    @State private var draft: ShortcutSet?

    static let groups: [(title: String, actions: [ShortcutAction])] = [
        ("Clipboard", [.openHub, .pasteAsPlainText, .toggleHistoryPause]),
        ("Screenshots", [.captureScreenshot, .captureWindow, .captureFullScreen, .capturePreviousArea, .editLastScreenshot]),
        ("Edison", [.openSettings])
    ]

    var body: some View {
        let shortcuts = draft ?? appState.shortcutStore.current
        let issues = ShortcutValidator.validationIssues(for: shortcuts)
        Form {
            ForEach(Self.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.actions) { action in
                        ShortcutEditorRow(
                            action: action,
                            shortcut: Binding(
                                get: { shortcuts[action] },
                                set: { update(action, to: $0) }
                            ),
                            validationIssues: issues[action] ?? [],
                            failedRegistration: appState.failedShortcutActions.contains(action)
                        )
                    }
                }
            }
            Section {
                HStack {
                    Text(issues.isEmpty ? "Click a shortcut, then type a new one." : "Changes are saved once the conflicts are fixed.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore Default Shortcuts") { save(.default) }
                        .disabled(shortcuts == .default)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func update(_ action: ShortcutAction, to shortcut: Shortcut?) {
        var updated = draft ?? appState.shortcutStore.current
        updated[action] = shortcut
        save(updated)
    }

    private func save(_ shortcuts: ShortcutSet) {
        if ShortcutValidator.validationIssues(for: shortcuts).isEmpty {
            draft = nil
            appState.save(shortcuts: shortcuts)
        } else {
            draft = shortcuts
        }
    }
}
