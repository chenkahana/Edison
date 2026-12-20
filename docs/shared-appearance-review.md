# Shared appearance review

Sources: suite catalog `0.1.0-proposal.3`, design revision `ac78072c3d3355b4e9f00221e44cf53e9153381b`, source SHA-256 `6fffe97e399545cf2707ad8a0c068619effb830cea0c4d8f15ade093100da620`. `Edison/Resources/catalog.generated.json` is a generated artifact, never edited by hand. Regenerate and compare it with the approved suite revision before release. Both Edison distribution targets and SwiftPM should bundle it, with no dependency on a private checkout.

## What changes here

- Settings → Appearance: System, six stock previews, local custom themes seeded from a preset. Preview is temporary across open Edison windows. Apply commits a stock choice; Save and Apply commits a valid custom. Cancel, leave the pane, or close Settings to discard a preview. Custom themes can be edited, duplicated and deleted; deleting the applied theme returns to System.
- Hub uses background for the shelf, main for the search well and selected cards, surface for unselected cards, accent for search focus and selection. The Editor uses background and toolbar structure, with separately paired label/fill on active tools and Copy. Settings keeps its native layout on quieter related surfaces. Named themes use opaque bases for predictable contrast; System keeps Edison's OS-aware glass and native colors.
- Menubar, onboarding, clipboard content-specific colors, screenshot data, annotation controls' actual colors, and rendering/export definitions are not theme data. The appearance preference is stored in its own versioned local record; there is no theme sync.

## Verification before release

- `swift test --filter AppearanceStoreTests`: exact catalog pin, all presets and both contrast modes, temporary vs. committed selection, System fallback, stable IDs, invalid custom data, create/edit/duplicate/delete/relaunch.
- The existing Editor screenshots workflow runs `EditorWindowLayoutTests` with `EDISON_UI_ARTIFACTS` set. Review `theme-darcula-*`, `theme-bright-*`, and `theme-invalid-custom.png` from the real SwiftUI views. The native fixture tests also assert PNG equality before and after theming and check preset preview and System restoration in existing windows. Screenshots use synthetic clipboard content and the repository’s public Edison site fixture; no personal data is needed.
- Build both Xcode variants unsigned. In an installed build, switch presets with Hub and editor already open, including System after an OS appearance change. Check settings close/cancel, Increase Contrast, Reduce Transparency, keyboard focus, quick paste/paste-back, and editing an annotation with no export change. The screenshot fixture renders the views and does not simulate OS-level hotkeys, color-panel interactions, or full window routing.
- This change must not be merged to `main` merely to preview it: a matching main push can sign and release a public DMG and update the appcast.
