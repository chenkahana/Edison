# Handoff

Where Edison work stands, so the next session can continue without re-deriving it. Update it after each landed
step. Last updated 2026-12-03 (after 2.2.4).

## 1. Done

| PR | What | Verified | Not verified |
|---|---|---|---|
| #103 | Capture overlay crash fix: the size badge, loupe readout and instruction text look their fonts up once, and a failed lookup is left out of the text attributes instead of crashing CoreText (`CaptureOverlayFonts` in `Edison/Core/Capture/CaptureEngine.swift`). | Crash mechanism reproduced from the crash report frame for frame; fault injection (system font lookups forced to nil, `swiftc -O`) aborts before the fix and draws with the default font after; Debug and Release builds; CI. | The original intermittent nil lookup was never reproduced in the app (0 nils in 2 million calls). |
| #109 | Retina captures: `pixelScale(of:)` reads the display mode (`pixelWidth / width`) instead of `CGDisplayPixelsWide`, which returns points in HiDPI modes. Area crops take their scale from the frozen frame (`CaptureGeometry.pixelRect`). Released as 2.2.3. | End to end on a temporary HiDPI virtual display next to two 1× displays: area capture was the wrong region at half size before, correct after; full-display and window captures were half resolution before, full after; 1× displays unchanged. `swift test --filter CaptureTests`; Release build with warnings as errors; CI. | A physical Retina display, Spaces and full-screen apps. |
| #111 | Save… did nothing (no panel, no alert, no file): the sandbox had `ENABLE_USER_SELECTED_FILES = readonly`, and AppKit refuses save panels without read/write ("Unable to display save panel: your app has the User Selected File Read entitlement but it needs User Selected File Read/Write"). Now `readwrite` in all four configurations; `SandboxEntitlementTests` guards it. Also fixes Hub Export… and Export Diagnostics. Released as 2.2.4. | On this Mac: 2.2.3 reproduced (log line above); Copy, Add to History, thumbnail drag and editor drag chip all worked. A sandboxed ad-hoc build and the released 2.2.4 (entitlement `user-selected.read-write`, notarized) both show the save sheet and write a 440×230 PNG of the selected area. Test fails on the old setting, passes on the new; CI. | Hub Export… and Export Diagnostics weren't clicked through. |
| — | Release pipeline: the five signing secrets were on the wrong repo, so every release failed with "Missing repository secrets". They're now set on `chenkahana/Edison`; releases publish on every app-changing merge to `main` (2.2 through 2.2.3 are out). | Release runs green; 2.2 DMG notarized and Developer ID signed (`spctl` accepted). | — |

## 2. In flight

Nothing. No open branches from this work.

## 3. Next steps, in order

1. Confirm installed copies took 2.2.3 through the updater: menu-bar icon › Check for Updates…, then
   `plutil -p "/Applications/Edison - Clipboard Manager.app/Contents/Info.plist" | grep CFBundleVersion`
   should show a build of 2026-12-02 or later.
2. History storage upscales large captures on Retina Macs (separate issue, not fixed). `ImageProcessing.resized(maxDimension: 2200)`
   in `Edison/Core/Clipboard/ImageProcessing.swift` redraws with `NSImage.lockFocus`, which renders at the attached
   screen's backing scale, so a 2880×1800 capture is stored as 4400×2750. The fix is to resize into an
   `NSBitmapImageRep` of explicit pixel size. Open an issue or a small PR.
3. Editor drag chip names the dropped file `….png.png`: `makeDragItemProvider` in `EditorWindowView.swift` sets
   `suggestedName` with the extension and Finder adds another. Drop the extension from `suggestedName`.
4. After Copy then Add to History in the editor, Edison logs `IIOImageSource … can't open …/images/<id>.png
   (fileExists == false)`: the in-place history update deletes the file Copy wrote while something still reads it.
5. The first key pressed after the capture overlay opens (Esc, Space) is ignored; the second one works. Not
   investigated. Likely the overlay app isn't key yet when the first key arrives (`RegionSelectionSession.begin`).

## 4. Open PRs and issues that matter

- #41 `docs/craft-research`: craft research plan, open since before this work; not touched here.
- No open issues.

## 5. How to resume

- Repo: `~/Edison` (main checkout, may be dirty; don't build there). Worktrees go under
  `~/.worktrees/Edison/<branch>`: `git -C ~/Edison worktree add -b <branch> ~/.worktrees/Edison/<branch> origin/main`.
- Build: `xcodebuild -project Edison.xcodeproj -scheme Edison -configuration Release -destination 'platform=macOS' -derivedDataPath ~/tmp/codex/edison-dd build CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`
  (the same strictness as CI's `xcode-test`).
- Tests: `swift test` (or `swift test --filter CaptureTests`).
- Release: merging to `main` with app changes publishes `vX.Y.Z` (see `docs/release.md`). Add a
  `## X.Y.Z — YYYY-MM-DD` section to `CHANGELOG.md` for user-visible changes.
- Acceptance for capture changes (runs on Chen's Mac, takes over the screen for a minute):
  - An unsigned local build has no Screen Recording permission of its own. Launch its binary directly from a
    terminal that has the permission (`".../Edison - Clipboard Manager.app/Contents/MacOS/Edison - Clipboard Manager" &`)
    so it runs under the terminal's grant, and quit the installed Edison first so only one app owns the shortcut.
  - A Retina display can be simulated without touching real displays with the private `CGVirtualDisplay` API
    (descriptor `maxPixelsWide/High` 2880×1800, settings `hiDPI = 1`, one mode 1440×900). Place it with
    `CGConfigureDisplayOrigin` and un-mirror it with `CGConfigureDisplayMirrorOfDisplay(..., kCGNullDirectDisplay)`,
    or macOS may mirror it onto the main display.
  - Drive captures with posted `CGEvent`s: the capture shortcut, then mouse down / dragged / up. Read the result
    from the newest non-thumbnail PNG in the app's `images` folder (sandboxed:
    `~/Library/Containers/com.chenkahana.Edison/Data/Library/Application Support/Edison/images`; unsigned local
    build: `~/Library/Application Support/Edison/images`).
- Device-only: anything needing a physical Retina display or the App Store build needs Chen's Mac.

## 6. Known traps

- Monosnap on this Mac is also bound to ⇧⌘S. Both apps open overlays, Monosnap's are on top and take the drag, and
  its result then lands in Edison's history through the clipboard. Quit Monosnap during capture tests and
  relaunch it after.
- After posting a shortcut with `CGEvent`, post `flagsChanged` key-ups for Shift and Command. Otherwise the system
  keeps them held: Shift squares the selection, and Chen's keyboard stays modified.
- Save and restore the general pasteboard around automated captures; Edison copies captures to the clipboard.
- Window-mode capture only picks normal-level (layer 0) windows. A test window at a higher level is skipped and
  the click selects whatever normal window is behind it, which can be private content.
- Swift trusts nonnull Objective-C annotations: `font == nil` on an `NSFont` from AppKit is optimized away. Check
  the pointer (see `CaptureOverlayFonts.checked`).
- `CGDisplayPixelsWide` is points, not pixels, in HiDPI modes. Use `CGDisplayCopyDisplayMode(id).pixelWidth`.
- CI's macOS runners sometimes never pick up a job ("not acquired by Runner … capacity constraints"); that's a
  cancellation, not a failure. Re-run with `gh run rerun <id> --failed`.
- The sandboxed app's `defaultSaveFolderPath` is a plain path, used only as the save panel's starting folder; it is
  not a security-scoped bookmark, so nothing may write there without the panel.
- This shell can't list `~/Documents` (privacy protection). Point save panels at a scratch folder with ⌘⇧G instead.
- Corporate endpoint security kills and deletes small binaries that dump the whole clipboard to a file. Don't
  build one; don't work around it.
- Never add Claude attribution to commits or PR bodies.
