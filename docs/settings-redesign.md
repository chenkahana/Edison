# Edison Settings redesign

## Goal

Make common tasks easy to find in a compact, familiar macOS Settings window. A user should be able to change history retention, choose what happens after a screenshot, or fix a shortcut conflict directly from the relevant pane.

This proposal is based on [SettingsView at d11c362](../Edison/UI/Components/SettingsView.swift) and [Apple’s guidance for Settings](https://developer.apple.com/design/human-interface-guidelines/settings). The source shows a fixed 960 × 720 window, eight sidebar categories, category-level search and a persistent global reset button. General has only one preference, while Capture presents two controls that appear to govern the same outcome. Validate the layout in a running build before implementation.

## Window and navigation

Keep the native Settings scene. Replace the sidebar and search field with six labeled toolbar items using SF Symbols. Start around 640 × 480 points, adjust height to content and allow scrolling for long panes. Keep all six labels visible at the default size. Use native grouped forms, system typography, accent colors and materials. Keep Edison themes inside the preview and the product surfaces they customize.

Open from the menu bar or ⌘, when Edison is active. Bring an existing window forward, close with ⌘W and remember the last pane. Map old Editor selections to Screenshots, Storage & Privacy to Clipboard and Permissions & Support to General. Fall back to General for unknown selections.

Apply ordinary preferences immediately. Keep explicit confirmation for destructive changes and Apply/Cancel for theme previews. Use brief help text only when it explains a consequence or recovery action.

## Pane contents

| Pane | Controls and behavior |
| --- | --- |
| General | Launch at login. Show a recovery action if startup fails. Show Screen Recording and Accessibility status with a path to System Settings when needed. Group diagnostics export and Restore All Defaults under Support. Put technical details behind a disclosure. |
| Clipboard | Show maximum items and retention duration together. Explain how favorites are protected and that history and screenshots stay on this Mac. Show storage usage and Show in Finder. Separate Clear History from routine preferences. |
| Screenshots | Group post-capture behavior, last selection and magnifier controls first. Follow with save folder, filename template and a live filename example. Include editor close behavior, window size and a disclosure for annotation defaults. |
| Shortcuts | Group every current action by task. Align recorders in one column, identify unassigned actions and show conflicts beside affected rows. Keep shortcut reset local to this pane. |
| Appearance | Show supported appearance choices and compact theme previews with an explicit selection indicator. Preserve custom theme creation, editing, duplication, deletion and preview cancellation. |
| Intelligence | Lead with the processing switch. Explain what continues without Apple Intelligence and what happens to existing labels when disabled. Show availability, existing-history processing and progress. State that processing stays on this Mac. |

## Decisions to verify before changing controls

- Trace the current “Go Straight to the Editor” and “After Capture” options. Record the actual thumbnail, editor, clipboard and history results for each supported combination. Combine controls only if every behavior remains expressible. Otherwise label each independent choice by its effect.
- Inventory all settings, shortcut actions and reset scopes. Map each to its destination. Confirm that opening Settings with existing user data leaves values untouched.
- For retention changes that remove items, show the affected count before committing. Cancel must preserve both the previous preference and the history. Keep Clear History and Restore All Defaults separate and explain each action’s scope.

## Delivery and acceptance

1. **Window** — Validate the toolbar, sizing, focus and pane restoration with real content in light and dark mode.
2. **Controls** — Move existing settings into their new panes, simplify copy and verify behavior against the inventory.
3. **Review** — Supply screenshots of every pane and record the following results on macOS 14 and the latest supported macOS.

- [ ] Edison builds, launches and repeatedly opens and closes Settings without crashes or duplicate windows.
- [ ] Every existing preference remains accessible. Saved values survive an upgrade and a relaunch.
- [ ] Each supported capture combination produces the same results as the baseline.
- [ ] A conflicting shortcut explains the problem inline. A corrected shortcut works after relaunch.
- [ ] Denied permissions show an actionable next step. Updated permission state is reflected on return.
- [ ] Canceling a theme preview or destructive action leaves prior state intact. Confirmed actions affect only the stated scope.
- [ ] Keyboard navigation and VoiceOver cover all controls. Long paths, error messages and unavailable Intelligence states remain readable without clipping.

## Boundaries

Settings presentation only. Preserve the clipboard, capture and processing engines, storage formats and user data. No new dependencies, backend, unrelated refactoring or additional product features.

## Implementation notes

- The six native panes replace category search as proposed. Each old category maps to its nearest pane. Search in the Hub is unchanged.
- Open the Editor and Copy to Clipboard remain independent. With the editor off, the capture goes to history and shows a thumbnail, with or without a clipboard copy. With the editor on, selecting Copy saves and copies it before opening; otherwise it opens without saving or copying. The capture engine is unchanged.
- Lowering either history limit keeps the existing delete-count check. Favorites are protected from expiry by age, but still count toward the item limit. The global reset shows the count before proceeding.
- The unsigned Editor screenshots job renders the Settings views in an AppKit window on macOS. The captures are layout evidence, not evidence of testing permissions, VoiceOver, or the native Settings scene interactively on every supported macOS version.
