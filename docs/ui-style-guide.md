# UI Style Guide

## Purpose
This document captures the UI changes Edison should make so the clipboard experience feels very close to Paste while reading as even more native to modern macOS. It is adapted from the external deep-research report and rewritten into repo-friendly implementation guidance.

## The optical bar (standing standard, Chen 2026-11-28)

Chen's bar for every product he ships (Boaz, Jimmy, Edison, the site): "This is the level of details we need to
achieve." All UI work and UI reviews in this repo check against it:

- **Optical spacing over equal-number padding.** Equal pixel values rarely look equal; adjust per side until the
  visual weight is balanced.
- **Concentric border radii.** Nested rounded elements share a center: outer radius = inner radius + the gap
  between them.
- **Icons sized relative to text.** Size icons in line-height units (lh/em), aligned optically to cap height and
  baseline, never in absolute pixels that ignore the text they sit next to.
- **Balanced visual gaps.** Judge whitespace by eye: gaps between groups read larger than gaps within them.

Reviews are screenshot reviews, not code-value reviews: numerically equal but optically off is a reject.

## Product intent
Edison should feel like:
- A native macOS utility first
- A keyboard-first clipboard shelf second
- A polished glass interface without looking gimmicky

The goal is not to invent a brand-new interaction model. The goal is to adopt the best parts of the Paste mental model and implement them with stronger macOS materials, accessibility behavior, and engineering guardrails.

## Experience goals
- Present history as a floating shelf with a horizontal visual timeline
- Keep the primary workflow fast enough for hotkey-driven reuse
- Use glass and translucency as a system effect, not as a custom blur trick
- Reserve warm brand tinting for accents, not for large background fills
- Preserve readability and usability when transparency, motion, or contrast settings change

## Layout model

### Primary surface
The main clipboard UI should be a wide floating shelf that opens near the bottom of the screen and displays recent items in a horizontally scrollable timeline.

Recommended structure:
1. Header bar with search, scope controls, and pinboard or collection navigation
2. Primary item rail with large preview cards
3. Optional preview or detail pane for expanded inspection
4. Contextual actions surfaced through menus, keyboard shortcuts, and direct item interaction

### Item cards
Cards should feel roomy, highly legible, and quick to scan. They should surface:
- content preview
- content type
- relative time
- source app when available
- selection state
- quick action affordances only when necessary

Recommended default sizes:
- Shelf height, compact: `156`
- Shelf height, regular: `240`
- Search pill height: `36`
- Text or link card: `200 x 180`
- Image card: `180 x 180`

## Visual system

### Design principles
- Prefer system materials over custom blur math
- Use large radii and subtle layering to create depth
- Keep the overall palette restrained and professional
- Put color emphasis into item-type accents, focus states, and micro-highlights
- Let wallpaper and system appearance do part of the visual work

### Color tokens

#### Accent palette
- `accent.brand`: `#FF9400`
- `accent.brandAlt`: `#FFB250`
- `surface.black`: `#101010`

#### Light appearance
- `text.primary`: `rgba(0, 0, 0, 0.90)`
- `text.secondary`: `rgba(0, 0, 0, 0.60)`
- `text.tertiary`: `rgba(0, 0, 0, 0.38)`
- `glass.base`: `rgba(255, 255, 255, 0.52)`
- `glass.tintWarm`: `rgba(255, 180, 90, 0.10)`
- `glass.stroke`: `rgba(255, 255, 255, 0.26)`
- `divider.onGlass`: `rgba(0, 0, 0, 0.10)`
- `shadow.key`: `rgba(0, 0, 0, 0.18)`
- `shadow.ambient`: `rgba(0, 0, 0, 0.08)`
- `selection.fill`: `rgba(0, 122, 255, 0.18)`

#### Dark appearance
- `text.primary`: `rgba(255, 255, 255, 0.92)`
- `text.secondary`: `rgba(255, 255, 255, 0.70)`
- `text.tertiary`: `rgba(255, 255, 255, 0.45)`
- `glass.base`: `rgba(30, 30, 30, 0.58)`
- `glass.tintWarm`: `rgba(255, 148, 0, 0.10)`
- `glass.stroke`: `rgba(255, 255, 255, 0.14)`
- `divider.onGlass`: `rgba(255, 255, 255, 0.10)`
- `shadow.key`: `rgba(0, 0, 0, 0.55)`
- `shadow.ambient`: `rgba(0, 0, 0, 0.30)`
- `selection.fill`: `rgba(10, 132, 255, 0.28)`

#### Content-type accents
- `type.link`: `#0A84FF`
- `type.text`: `#34C759`
- `type.image`: `#FF3B30`
- `type.file`: `#8E8E93`

Use these colors as header strips, badges, or icon accents. Avoid saturating entire cards with them.

### Material strategy
Use `NSVisualEffectView` for the primary glass surfaces.

Recommended mapping:
- `material.glassPrimary` -> `.hudWindow`
- `material.glassSecondary` -> `.popover`
- `material.glassSidebar` -> `.sidebar`

Recommended blending:
- Shelf root: `.behindWindow`
- Nested cards: avoid nested blur; use semi-opaque fills over the root material

### Glass layering recipe
Each major glass surface should use this stack:
1. Backdrop material via `NSVisualEffectView`
2. Warm tint wash at low opacity
3. Specular highlight overlay
4. Optional subtle noise to reduce banding

Suggested top highlight:
- Light mode: `linear-gradient(180deg, rgba(255,255,255,0.22), rgba(255,255,255,0.00))`
- Dark mode: `linear-gradient(180deg, rgba(255,255,255,0.10), rgba(255,255,255,0.00))`

### Radii
| Token | Value |
| --- | ---: |
| `radius.window` | `28` |
| `radius.card` | `18` |
| `radius.menu` | `12` |
| `radius.pill` | `999` |

The overall feel should be intentionally round and shelf-like, not just mildly rounded.

### Shadows
Use restrained, two-layer shadows:

- `shadow.ambient`: `0 2 10 0 rgba(0,0,0,0.08)`
- `shadow.key`: `0 10 28 -6 rgba(0,0,0,0.18)`

For nested cards, reduce the shadow intensity by about forty percent so they feel seated on the shelf rather than floating independently.

### Spacing
Use an 8-point base grid with 4-point sub-steps.

| Token | Value |
| --- | ---: |
| `space.1` | `4` |
| `space.2` | `8` |
| `space.3` | `12` |
| `space.4` | `16` |
| `space.5` | `20` |
| `space.6` | `24` |

### Typography
Use system typography so Edison stays aligned with macOS.

- UI font: SF Pro via system APIs
- Monospace: SF Mono or the system monospaced font
- Symbols: SF Symbols only unless a concept cannot be represented well

Recommended type roles:

| Role | Size | Weight | Line height |
| --- | ---: | --- | ---: |
| `title.shelf` | `13` | `Semibold` | `16` |
| `body.card` | `12` | `Regular` | `16` |
| `meta.card` | `10` | `Regular` | `13` |
| `kbd.hint` | `10` | `Medium` | `13` |
| `search.text` | `13` | `Regular` | `16` |

### Iconography
- Use SF Symbols for search, pin, trash, share, quick look, edit, rename, and source-app hints where appropriate
- Prefer hierarchical rendering for toolbar icons
- Keep toolbar icons in the `14-16 pt` range
- Keep card badges around `12 pt`

## Interaction model

### Core shortcuts
Edison should preserve the keyboard-first expectations users already have from similar tools.

| Action | Shortcut |
| --- | --- |
| Toggle shelf | `Shift-Command-V` |
| Search | `Command-F` or type-to-search |
| Quick Look | `Space` |
| Edit | `Command-E` |
| Rename | `Command-R` |
| New item | `Command-N` |
| Paste Stack mode | `Shift-Command-C` |

### Selection and navigation
- Arrow keys navigate between items
- Trackpad and mouse scroll the timeline
- Return pastes the selected item
- Double-click pastes the selected item
- Command-click and Shift-click enable multi-select
- Multi-select paste should preserve selection order semantics

### Quick paste
Quick paste number badges should be visible on eligible cards when the feature is active. Holding Command and pressing the displayed number should paste that item immediately.

### Preview and edit flow
- `Space` opens Quick Look style preview
- Preview should support links, images, text, and files
- `Command-E` enters edit mode from the current selection or preview
- `Command-R` should rename the item when supported
- Editing should feel lightweight and local, not like navigating to a new screen

### Direct paste
When Edison can paste directly into the active app, it should do so. When Accessibility permission is missing, fall back to copying the item and clearly explain the fallback in calm, native language.

### Drag and drop
Dragging items into another app should remain a first-class flow.

During drag:
- Scale the dragged card to about `1.02`
- Increase shadow depth slightly
- Use a compact drag preview with content preview and multi-item badge when needed

### Context menus
Use context menus as the main overflow action surface.

Recommended grouping:
- Primary: Paste, Paste as Plain Text, Copy
- Secondary: Edit, Rename, Pin, Delete
- Tertiary: Quick Look, Share

Show keyboard equivalents whenever possible.

### UI state map
```mermaid
stateDiagram-v2
    [*] --> Hidden

    Hidden --> ShelfVisible: Shift-Command-V or menu bar click
    ShelfVisible --> Hidden: Escape or click outside

    ShelfVisible --> Searching: Type or Command-F
    Searching --> ShelfVisible: Escape or clear search

    ShelfVisible --> MultiSelect: Shift-click or Command-click
    MultiSelect --> ShelfVisible: Escape or click empty space

    ShelfVisible --> QuickLook: Space
    QuickLook --> ShelfVisible: Space or Escape

    ShelfVisible --> ContextMenu: Right-click or Control-click
    ContextMenu --> ShelfVisible: Select action or Escape

    ShelfVisible --> Editing: Command-E or Edit
    Editing --> ShelfVisible: Save or Escape

    ShelfVisible --> Dragging: Drag item
    Dragging --> ShelfVisible: Drop or Escape

    ShelfVisible --> PasteStackMode: Shift-Command-C
    PasteStackMode --> ShelfVisible: Exit stack mode
    PasteStackMode --> Hidden: Escape
```

## Accessibility

### Transparency and contrast
- Respect Reduce Transparency and replace glass with opaque surfaces
- Use opaque fallbacks such as `#F2F2F7` in light mode and `#1C1C1E` in dark mode
- Aim for at least `4.5:1` contrast for primary text in worst-case wallpaper conditions
- Do not rely on color alone for item state, grouping, or selection

### Larger text
- Use scalable text styles instead of fixed metrics for core text
- Let cards grow vertically before over-truncating content
- Preserve shelf usability up to large accessibility text sizes

### VoiceOver and keyboard
Each card should expose:
- label: content type plus title or summary
- value: copied time plus source app
- actions: Paste, Copy, Quick Look, Pin, Delete

Recommended focus order:
1. Search field
2. Pinboard or collection controls
3. Item list from left to right
4. Preview pane

## Implementation notes

### Architecture
Use a hybrid approach:
- AppKit for windowing, window level, materials, and panel behavior
- SwiftUI for card layouts, content previews, and view composition where productive

### Window setup
- Use a borderless `NSPanel` for the shelf
- Make the panel feel lightweight and fast to show or dismiss
- Put a single `NSVisualEffectView` at the root
- Avoid large numbers of nested visual effect views

### Animation
Use short, intentional motion.

| Token | Value |
| --- | --- |
| `anim.fast` | `0.12s` |
| `anim.standard` | `0.20s` |
| `anim.emphasis` | `0.28s` |
| `curve.standard` | `easeInOut` |
| `curve.spring` | `spring(response: 0.32, dampingFraction: 0.82, blendDuration: 0)` |

Recommended use:
- Hover and focus transitions use `anim.fast`
- Open and close transitions use `anim.standard`
- Preview expansion and drag lift use `anim.emphasis`

### Performance guardrails
- Keep the blurred region bounded to the visible shelf
- Avoid continuously animating blur or material changes
- Animate opacity, transform, and overlay layers instead
- Treat Reduce Transparency testing as a required regression pass

## Developer handoff checklist
- Add design tokens in Swift as a single source of truth
- Centralize colors, radii, spacing, shadow, and motion tokens
- Define reusable components for shelf, search pill, item card, preview, and confirmation surfaces
- Define accessibility labels and actions per component
- Add a keyboard-navigation matrix for all major flows
- Verify direct paste permissions and fallback copy behavior

## Example token payload
```json
{
  "meta": {
    "name": "EdisonGlass",
    "version": "1.0"
  },
  "color": {
    "accentBrand": "#FF9400",
    "text": {
      "primaryLight": "rgba(0,0,0,0.90)",
      "secondaryLight": "rgba(0,0,0,0.60)",
      "primaryDark": "rgba(255,255,255,0.92)",
      "secondaryDark": "rgba(255,255,255,0.70)"
    },
    "glass": {
      "baseLight": "rgba(255,255,255,0.52)",
      "baseDark": "rgba(30,30,30,0.58)",
      "strokeLight": "rgba(255,255,255,0.26)",
      "strokeDark": "rgba(255,255,255,0.14)",
      "tintWarmLight": "rgba(255,180,90,0.10)",
      "tintWarmDark": "rgba(255,148,0,0.10)"
    },
    "selection": {
      "fillLight": "rgba(0,122,255,0.18)",
      "fillDark": "rgba(10,132,255,0.28)"
    }
  },
  "radius": {
    "window": 28,
    "card": 18,
    "menu": 12,
    "pill": 999
  },
  "space": {
    "1": 4,
    "2": 8,
    "3": 12,
    "4": 16,
    "5": 20,
    "6": 24
  },
  "motion": {
    "fast": 0.12,
    "standard": 0.20,
    "emphasis": 0.28,
    "curve": {
      "standard": "easeInOut",
      "spring": {
        "response": 0.32,
        "dampingFraction": 0.82,
        "blendDuration": 0
      }
    }
  }
}
```

## Example macOS glass wrapper
```swift
import AppKit
import SwiftUI

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

struct GlassBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(NSColor.windowBackgroundColor))
            } else {
                VisualEffectView(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                )
                .overlay(
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.0)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                )
            }
        }
    }
}
```


# Motion and interaction

Status: plan for review. No code. Same file is meant to live as docs/motion.md in Boaz, Jimmy and Edison.
Pillars: simplicity, stability, accuracy. Bar: amazing, not fine.

### 0. Principle and global rules
Motion shows what the object physically does. If nothing moved, no motion. Every transition answers: what moved, from where, around what axis.
- Transform and opacity only. No layout animation. (Blur only on small elements.)
- Springs on native, one shared curve on web.
- Every motion has a reduced-motion twin (quick fade or a cut). Low Power Mode too.
- Always interruptible. Never blocks input.
- One hero transition per screen. The rest are small.
- Dependency: the Duo unfold must match the real device motion from Chen's reference. The reel he sent (10 UI/UX tips) does not show the Duo, so the Duo still needs its own reference clip.

### A. Shared motion spec
Durations: fast 180ms, standard 320ms, hero 700-900ms.
Springs: snappy (response 0.35, damping 0.86), settle (response 0.55, damping 0.82).
Web curve: fast start, soft settle (single cubic-bezier, defined once).
Edison: extend docs/ui-style-guide.md instead of adding a new file.

### A2. Chen's tips from the reel, applied
(Reel: "10 Design tips for better UI/UX". Tip 10 is a comment prompt, not a tip.)
1. Pulse to confirm. Boaz: bookmark saved, tab pinned, link copied. Jimmy: downloaded, queued, followed. Edison: copied to shelf, screenshot saved. Site: form sent, download started. 250ms, scale 1.0 to 1.04 to 1.0, with a check.
2. Expand the same element. Boaz: tab to tab peek or command bar. Jimmy: artwork to Now Playing (exists). Edison: thumbnail to editor. Site: mini card to full scene.
3. Crossfade icons with blur. Jimmy play/pause, downloaded state. Boaz reload/stop, lock. Edison tool swaps. Native: symbol content transitions (check blurReplace availability in the SDK first). Web: scale 0.9, blur 4px, opacity, small elements only.
4. Rubber band past the edge. Custom drag surfaces only: Boaz sidebar width and tab reorder, Jimmy mini player drag and scrubber ends, Edison shelf drag. Resistance curve past the limit.
5. Reveal with masks. Site poster letters (exist), Edison image reveal after capture, Jimmy artwork load-in over a blurred placeholder. On web, clip-path on one composited element at a time.
6. Stage the focus. Dim background to about 35% and scale it to 0.98 in 180ms: Boaz popups and command bar, Jimmy sleep timer and speed sheets, Edison annotate mode, site overlays.
7. Fitts's law. Audit targets: 44pt minimum, primary action in thumb reach. Boaz toolbar and rail, Jimmy mini player, Edison toolbar, site download buttons.
8. Hick's law. Fewer visible choices: Boaz menus and command bar grouped, Jimmy secondary actions in a More menu, Edison default four tools, site nav of three. Design review, no animation.
9. Doherty threshold (under 400ms). Optimistic UI: Jimmy like/follow/queue update at once and roll back on failure, Boaz new tab appears at once, Edison thumbnail shows before processing, site placeholders for images. Measure with os_signpost on native and performance marks on web.

### A3. Carry, don't cut (from Chen's third reel: Glide Studio, "Don't cut. Carry.")
Three written rules. They apply to Boaz, Jimmy, Edison and the site.

1. Shared element. The thing the user tapped is the thing that becomes the next screen. It morphs into the page it opens. No cut, no fade-swap.
   Native: matchedGeometryEffect or navigationTransition(.zoom) with matchedTransitionSource. Web: one element animated with transform from its origin rect to its target rect (FLIP), never two elements cross-fading.
2. Reverse symmetry. Back is the exact reverse of forward: same element, same path, same duration, symmetric easing (ease-in-out, or the same spring), shrinking into its original slot. The origin must still exist and be visible when it returns (lists that reorder must return to the right row).
   Test: record forward and back, play the back clip reversed. It should match.
3. Origin-anchored menus. A menu or popover grows from the control that opened it (transform-origin at that control) and closes back into it. Everything behind dims (stage the focus, tip 6). Never appear from screen center.

Per app:
- Boaz: tab to tab peek, command bar from its trigger, popups and menus from their button, Duo panels from the hinge. Rule 3 sharpening: "anchors to trigger" means transform-origin = trigger center, closing runs back into the same point, and the dim layer fades with it. Dismiss by tap-outside is also reverse-symmetric.
- Jimmy: Now Playing zoom (rule 1, exists), back zoom to the same row (rule 2, check), sleep timer/speed/chapter sheets grow from their control (rule 3).
- Edison: capture lifts into thumbnail, thumbnail grows into the editor and shrinks back to the same corner (1, 2). Shelf menus from their button (3).
- Site: scenes (below), any future nav menu or dropdown from its nav item. Today the nav is plain links with no menu, so rule 3 has nothing to apply to yet.

Acceptance checklist for every transition PR: names its shared element, shows forward and reverse frames, states its origin point, and notes Reduce Motion behavior.

### A4. Ten niche visual hacks (Chen's fourth reel: "10 Niche Design Hacks", under 50 seconds)
This reel is static visual craft, not motion. Rules for polish on every surface (SwiftUI and CSS). Reduced motion does not apply, but contrast and Dark Mode do.

1. Concentric radius. A nested rounded shape uses outer radius = inner radius + the padding between them. SwiftUI: ConcentricRectangle / .containerShape where available, else compute it. CSS: border-radius: calc(var(--inner) + var(--pad)). Applies to cards inside cards, thumbnails in rows, the Duo bezel and screen, site phone and Mac mocks.
2. Alpha borders. Borders and dividers are the foreground color at low opacity (about 8-15%), never a fixed grey, so they adapt to any background and to Dark Mode.
3. OKLCH palettes. Define colors in OKLCH so equal lightness steps look equal. Web: oklch() custom properties. Native: keep asset colors, but derive tints and states by lightness only (Color(.displayP3)).
4. OKLCH gradients. Interpolate gradients in oklch (CSS: linear-gradient in oklch, ...) to avoid the grey middle. Native has no equivalent switch: add a mid stop by hand to any two-hue gradient.
5. Matched icon weight. Icon stroke weight matches the neighboring text weight at the same size. SwiftUI: Image(systemName:).font(...) / .imageScale with the same Font as the label; avoid mixing a bold icon with regular text.
6. Masked edges. Scrolling carousels and lists fade at the edges with a mask gradient instead of hard-clipping. SwiftUI: .scrollEdgeEffectStyle or mask(LinearGradient). CSS: mask-image on the scroller.
7. Blurred icon swaps. Icon changes crossfade with scale and blur (this is A2 tip 3, same rule).
8. Dark Mode depth. In dark UI, raised surfaces are lighter, not darker or shadowed. Menus and cards sit one lightness step above the page.
9. Dynamic viewport. Use svh/dvh, never 100vh, on mobile web (site already follows this for pinned scenes).
10. Multiply blending. Product images on white backgrounds sit on tinted cards via mix-blend-mode: multiply, so the white drops out. Web only, for screenshots and app images on the site.

### Mapping
Boaz: 1 (Duo bezel/screen radii, tab pills inside sidebar), 2 (sidebar and popup dividers), 8 (popups, command bar), 5 (toolbar icons vs labels), 6 (tab strip edge fade). Needs Mac/Xcode and eyes.
Jimmy: 1 (artwork inside rows), 5 (transport and queue icons), 6 (Discover carousels), 8 (Now Playing panel, sheets). Needs device.
Edison: 1 (Hub cards, editor chrome), 2 (card borders), 5, 8 (shelf over dark). Needs Mac build.
Site: 1 (phone and Mac mock bezels; check Jimmy scene, Edison scene), 2, 4 (Jimmy purple and Edison orange gradients), 6 (app/poster carousels), 9 (done), 10 (Mac screenshots on the Boaz page, Edison screenshots). Pure code, verifiable here.

Caution: the site's dark mode is a whole-page invert filter, so OKLCH tuning and rule 8 do not work there as written: inverting makes raised surfaces darker. A real dark mode (own dark tokens) would be needed first. Flag, don't fix now.

### B. Boaz
- Duo posture change (fold, open, rotate): layout follows the hardware. Rail and content split across both screens when open, one screen when folded, reorient on turn. SwiftUI matchedGeometryEffect for items that move between layouts, snappy spring, driven by size class and geometry, not timers. Boaz already has an unfolded portrait duo layout; this animates existing layouts.
- Tab open/close/switch: tab grows from the tap point, closes by collapsing toward the sidebar.
- Space switch: horizontal slide, light sidebar parallax.
- Command bar, pills, popups: scale from 0.96 plus opacity, anchored to trigger, no bounce.
- Mac: same spring values. Sidebar collapse uses the native sidebar width animation.
- No animation over web content while a page loads.
Needs: Mac/Xcode build and a device (CI checks compile and tests only). Duo reflow needs a real Duo or an iPad with Stage Manager. Pure code: tokens, layout-state logic.
Placement: release/0.5.0 has stacked PRs in flight, so this file waits as a draft. Motion work goes on its own PR after Chen approves.

### C. Jimmy
Facts from the repo: deployment target iOS 27.0 (project.yml), so zoom transitions need no fallback. Already used in AppShell, QueueView, DiscoverView, LibrarySupportViews. AccessibilityService has a reduce-motion flag.
1. Audit: list every transition, tag hero/small/none, confirm each consults reduce-motion (the flag exists; its use everywhere is unconfirmed).
2. Polish: Now Playing zoom follows the finger and is interruptible. Zoom back returns to the correct row even when lists reorder. Play/pause symbol morph. Skip: small directional nudge plus haptic. Sleep timer, speed, chapters, transcript open from the control that launched them. Scrub: no animation, direct follow. Watch and widgets: no custom motion.
Needs an iPhone for feel. Pure code: the audit and token alignment.

### D. Edison (Mac, menu bar: capture, annotate, shelf)
Facts from the repo: macOS 14+, no iOS target, no image search mentioned in README or docs. The plan follows the real product. The image-search branch is marked and conditional.
The captured image is the hero object.
1. Capture: the dragged region lifts off the screen (small scale-up, shadow) and settles as a corner thumbnail.
2. Annotate: thumbnail grows into the editor from where it sits. Closing reverses it.
3. Save: image shrinks and travels to the menu-bar icon or Hub shelf, which settles with a brief pulse.
4. Quick paste (command-number): chosen card lifts and fades toward the cursor, 180ms.
5. Shelf search: field stays put, results settle in with 20ms stagger capped at 8 rows.
6. Hub cards: hover lift 2pt max. No motion on data refresh unless the row is new.
Conditional branch, only if image search exists: the screenshot becomes the query. It pins top-left as a thumbnail, one soft scan sweep (transform-only, one pass, no looping spinner), results settle in beside it. A tapped result zooms up with the query thumbnail still visible.
Guardrails: hero motion only on capture and save. Layer transforms and NSVisualEffectView, no AppKit layout animation.
Needs: Mac build. Test capture overlay on multi-display and Retina. The fixtures workflow (docs/pasteboard-fixture-workflow.md) can supply deterministic screenshots.

### E. Site (chenkahana.com)
By payoff:
1. Boaz Duo section (live; redo to match the real Duo reference).
2. Jimmy: phone mock, mini player artwork expands to the full player on scroll.
3. Edison: Mac mock, region lifts off, shrinks into the menu bar, shelf settles open.
4. Hero poster letters on the shared curve.
5. Page transitions: simple fade and translate only.
6. Download section: optional small hinge peek on the QR card.
Guardrails: one pinned scene per page, svh sizing, pre-decoded Wix-hosted images, static reduced-motion fallback, split snippets under the 12K cap. Verify with scripted screenshots at 6 scroll points on desktop and a 390px frame. iPhone feel is Chen's check. The autoplay loop stays as the fallback.

### F. Order of work
1. Match the real Duo motion on the site. Chen approves.
2. Motion spec (A) plus cheap tips: pulse, stage the focus, Doherty and Fitts audits, Hick review.
3. Jimmy audit and polish (C).
4. Boaz tab, space, popup motion, then Duo reflow (B), after the 0.5.0 stack lands.
5. Edison capture, save, shelf (D).
6. Site Jimmy and Edison scenes (E2, E3) in parallel with 3-5.
Each app step is its own PR with green CI. Chen checks on a device before the next.

### Honest markers
- Pure code, verifiable without a device: motion spec, Jimmy audit, site scenes, Fitts/Hick/Doherty audits.
- Needs a Mac/Xcode build or CI: all Swift changes.
- Needs a device or Chen's eyes: Duo reflow, player gestures, capture overlay, all feel.
