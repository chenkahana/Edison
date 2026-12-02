# Edison settings: diagnosis, research, and phased plan

Chen, 2026-12-02: "Settings aren't loading, and they need refinement, it needs to be great."

## The loading bug (fixed in PR #104)

Root cause found in code: every settings section used synthesized `Codable`, which requires every non-optional key in the saved JSON. When #25 added `CaptureSettings.showMagnifierAndDimensions` and #82 added `IntelligenceSettings.isEnabled`, every settings blob saved by an older build stopped decoding. `SettingsStore.current` catches the failure and returns `.default`, so from then on the app always showed defaults: settings "weren't loading". Saves from newer builds were fine, which made it look intermittent. The fix decodes field by field with per-field defaults, pinned by tests using the exact pre-#25/#82 blob shape. (Not device-verified; the unit tests reproduce the exact decode failure and its fix in CI.)

## What good looks like (sources checked 2026-12-02)

- Apple HIG, Settings: defaults that suit most people, minimize the number of settings, put task-specific options where the task happens, respect systemwide settings instead of duplicating them. macOS: settings item in the app menu, dim minimize/maximize, window title reflects the pane, restore the most recently viewed pane. (developer.apple.com/design/human-interface-guidelines/settings)
- sindresorhus/human-interface-guidelines-extras: `Form` with grouped style and sections; the window should not be translucent; no license/update/About tab in a settings window; Escape should not close it; it should appear in the Window menu. (github.com/sindresorhus/human-interface-guidelines-extras)
- macOS Settings Window Guidelines (zenn.dev/usagimaru, based on macOS 15.5, tracking macOS 26): "Settings…" with ⌘, in the app menu; modeless with immediate effect, never Save/Cancel/Apply buttons; only the close button enabled; ⌘. or Escape handling per convention; toolbar with the `.preference` style and both icon and label per tab, General first and Advanced last. Notes the macOS 26 move to sidebar-style settings like System Settings, with toolbar-style still correct on earlier systems.
- Layout Guidelines (marioaguzman.github.io/design/layoutguidelines): consistent margins, aligned control columns, grouped sections with clear labels.

## Where Edison stands today

Already right: modeless immediate save through `onChange`; a real Settings scene with ⌘,; search across panes with keywords; pane order with General first; grouped form sections; real decisions as alerts (Restore All Defaults, clear history), status as inline text.

Gaps, against the guidance above:
1. The window always opens on General; HIG says restore the most recently viewed pane.
2. The window is a fixed 960x720 with no resizing. Fine for most panes; theShortcuts and Privacy panes have long content. (Zenn: allow zoom/resize only where a pane's content needs it, zoom not full screen.)
3. About lives inside Settings; hig-extras says it does not belong there. Low stakes, Chen's call.
4. `HubGlassBackground` behind the detail column makes the settings window translucent; hig-extras says a settings window should not be. This is Edison's design language, so it is a taste call for Chen, not a rule violation to fix silently.
5. Sidebar vs toolbar: Edison uses a `NavigationSplitView` sidebar. On macOS 26 that matches System Settings; on macOS 14-15 the convention is the preference toolbar. Edison's floor is macOS 14. Recommendation: keep the sidebar (it matches where the platform went and carries the search field), and note the tradeoff rather than rebuild.
6. Per-pane content: several task-specific options could live where the task happens (editor default style inside the editor; capture result choice in the capture flow), per HIG "prefer letting people modify task-specific options without going to your settings area". Each move is a small design call.
7. Craft rules (design/docs/craft-rules.md): settings controls need the same audit as the rest of Edison: pressed states (rule 5), hit targets 28pt on Mac (rule 8), concentric radii via HubTheme.Radius (rule 4, mostly fine), pop-up types (rule 13: "Copied, Press Cmd-V to Paste" in HubView is a status message in an alert and should be a toast/MessageHUD).

## Decisions (delegated by Chen, 2026-12-02: "Read the guidelines, read the best practice and make a choice")

1. **About leaves Settings.** Guidance is unambiguous (hig-extras: no About tab in a settings window; HIG puts About in the app menu). As a menu bar app Edison's natural home for it is the status bar menu, opening the standard macOS About panel, which already shows icon, name, version and build. The bundle identifier line moves to the Permissions & Support pane, where diagnostics live.
2. **Opaque background in the Settings window.** hig-extras says a settings window should not be translucent, System Settings is opaque, and translucency costs readability under dense controls. Glass stays in the Hub and editor, where it is Edison's brand; Settings is a tool.
3. **Options stay in Settings.** What Edison stores are persistent app-level defaults (launch at login, capture behavior, history limits), which HIG explicitly places in the app's settings area ("Put general, infrequently changed settings in your custom settings area"). The HIG preference for point-of-use options targets per-task choices; moving these would add editor and capture UI for options people set once. One future exception worth building as a feature, not a move: a "Make Default" for annotation style inside the editor.

## Phased plan

- **Phase 0, loading (PR #104):** tolerant decoding plus tests. Lands first; everything else is polish on top of settings that actually persist.
- **Phase 1, window conventions:** restore the most recently viewed pane (persist the selection); confirm the window appears in the Window menu and that Escape does not close it (SwiftUI Settings scene defaults); keep ⌘, and immediate save. One PR.
- **Phase 2, content audit:** walk every setting against "would most people ever change this?" and "does this belong where the task happens?". Produce the move/remove list as a doc for Chen's calls, then one PR per approved move. Includes the About-pane question and the translucency question.
- **Phase 3, craft pass:** rules 5 and 8 across settings controls, the rule 13 toast fix in HubView, radii check on any nested cards. One PR with the grep audit in the description.
- **Phase 4, per-pane refinement:** labels, footer explanations, sane grouping per pane (General, Shortcuts, Capture, Editor, Privacy, Intelligence, Permissions). Small PRs, device check by Chen for feel.

Cross-app conventions captured in chenkahana/design, docs/settings-panels.md, so Boaz and Jimmy inherit the same rules.
