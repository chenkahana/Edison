# Launch fixes plan (temporary)

This file is removed before the pull request is ready for review.

It covers 34 issues from the 2.5.0 launch audit. Three more already have their own pull requests and are not touched here: #163 (#196), #179 (#195) and #187 (#190).

## How each group is worked

1. **Plan:** write the exact design, the edge cases and the tests into this file. Commit, comment.
2. **Build:** make the change. Commit, comment.
3. **Test:** add regression tests, run the whole suite, check live what tests can't show. Commit, comment.

A group starts when the one before it is done. Any test that fails sends its group back to phase 2.

## Groups, in order

| # | Group | Issues | Why together | Plan | Build | Test |
|---|---|---|---|---|---|---|
| 1 | Recording what you copy | #159 #160 #161 #169 #178 #182 #191 #192 | One rewrite of how `ClipboardMonitor` reads a change | ☑ | ☑ | ☑ |
| 2 | Keeping history intact | #162 #166 #168 #170 | One item lifecycle in `ClipboardCoordinator` | ☑ | ☑ | ☑ |
| 3 | Capture sessions | #157 #172 #173 #174 #194 | Overlay lifetime and screen coordinates in `CaptureEngine` | ☑ | ☑ | ☑ |
| 4 | Editor safety | #158 #164 #165 | Unsaved work and redaction | ☑ | ☑ | ☑ |
| 5 | Image size and speed | #167 #171 #175 #193 | One image pipeline, off the main thread | ☑ | ☑ | ☑ |
| 6 | Hub and pasting | #180 #183 #184 #188 #189 | Keyboard, focus and paste target | ☑ | ☑ | ☑ |
| 7 | Search | #176 #177 | One text-matching rule | ☑ | ☑ | ☑ |
| 8 | App and release | #181 #185 #186 | Launch, sandbox access and entitlements | ☑ | ☐ | ☐ |

Groups 1 to 4 and #180 and #181 hold every launch blocker, so they matter most if time runs short.

## Finish

- Full test suite and Release build pass, and the VM stress test is repeated on the finished build.
- `CHANGELOG.md` has a section for the release.
- This file and the progress comments are removed, and the description lists every issue the pull request closes.
- Merging is left to Chen.

## Overlap to resolve

#196 also changes `ClipboardCoordinator` and `AppState`. Whichever merges second needs a merge from `main`.

---

## Group 1: Recording what you copy

**Reading a change is split in two.** A short read stage takes the bytes off the clipboard on its own queue. A second serial queue does the slow part (resizing, saving files). Items still arrive in the order they were copied.

| Issue | Design |
|---|---|
| #178 | Once the bytes are read and the change count still matches, the copy is safe. Nothing after that may drop it. |
| #191 | If a change has nothing readable yet, keep it pending and look again on the next checks, for about 5 seconds. The source app is remembered from the first look. |
| #159 | A file URL wins over text. Exception: if the first item also holds an image (screenshot tools do this), the image wins, as today. |
| #160 | One history item holds every copied file, in a new optional `otherFileURLs` field. Older versions ignore it and show the first file. Paste, Share and Show in Finder use all files. Export is offered only for a single file. |
| #161 | Read PNG, TIFF, JPEG, HEIC, GIF, WebP or BMP, whichever the item has. |
| #161 | Edison's own captures are skipped by marking the clipboard change as seen straight after writing it. This replaces the payload matching, which never matched an image. |
| #182 | Before Edison overwrites the clipboard, it finishes reading any copy it hasn't recorded yet. |
| #169 | Resuming marks the current clipboard as seen. A pause also survives a relaunch; the dimmed menu-bar icon and the Hub's pill show it. |
| #192 | Stored text is made native UTF-8 when it is read, off the main thread. Comparing two items checks length first, then bytes in place, with no copies. |

**Privacy:** the concealed, transient and auto-generated markers are checked before reading and again after, in case an app adds the marker late.

**Not covered:** animated GIFs are stored as a still image. Dragging a multi-file card out gives the first file.

**Tests:** each row above on a private pasteboard; several files with old and new JSON; late writes; a second copy made during a slow image; text comparison for equal, different and look-alike (é in two forms) strings.

---

## Group 2: Keeping history intact

| Issue | Design |
|---|---|
| #162 | When a copy replaces an identical item, the new one takes over its favorite, and its place in every collection. |
| #166 | The age limit is applied whenever an item is added and once an hour. Removed items also leave their collections. |
| #168 | Deleting remembers which collections held the item, and where. Undo puts it back. It still returns to the front of history, which an existing test asks for. |
| #170 | Quitting finishes a pending delete. At launch, image files no item refers to are removed. |

**Safety of the image cleanup:** it is skipped when no items were loaded, so a history that failed to load can't cost anyone their images. It also leaves files from the last hour alone.

**Tests:** copy again with favorite and two collections; an aged item removed by a new copy; undo in the same position in a collection; quit during the undo window; cleanup keeps used and recent files, and does nothing for an empty history.

---

## Group 3: Capture sessions

| Issue | Design |
|---|---|
| #157 | While a selection is open, every capture shortcut and menu item is ignored, and gives the open selection the keyboard. Only the selection blocks; a slow screenshot after it can't lock capture. |
| #172 | Window and display frames from ScreenCaptureKit are measured from the top left. Convert them to AppKit's bottom-left coordinates before finding the display, its scale and the start of the animation. |
| #173 | A new capture first closes the thumbnail, then waits 60 ms for the screen to redraw. The thumbnail's screenshot is already in history. |
| #173 | A thumbnail that is sliding out closes only itself, not a newer one. |
| #174 | Remember the previous area relative to its display. Reuse only the part that still fits, and treat the area as gone when its display is. |
| #194 | If a regular app becomes active while a selection is open, the selection takes the keyboard back. The overlay becomes a non-activating panel, because macOS can refuse to activate Edison over another app. The system prompt isn't a regular app, so it is left alone. |

**Tests:** the coordinate conversions, on main and secondary displays; the remembered area after the display moves, shrinks and disappears. The overlay, the thumbnail and the keyboard need the running app, so those are checked in the virtual machine.

---

## Group 4: Editor safety

**One rule covers #158 and #165: unsaved edits are saved to history as a new item, never dropped.** No question is asked, because a capture often starts from a shortcut in another app, and a dialog at quit can block logging out. Closing the editor yourself still asks, as today.

| Issue | Design |
|---|---|
| #158 | Before another capture or image replaces the open one, its unsaved edits go to history. The original item isn't overwritten. Choosing Edit Last Screenshot for the capture already open keeps the open edits. |
| #165 | Quitting saves unsaved edits the same way. |
| #165 | Text being typed moves from the view into the session, so every way of closing, replacing or quitting includes it. |
| #164 | The pixelated image is drawn on white, so a redaction is always solid, in the editor and in the export. |

**Tests:** replace with edits, without edits and with half-typed text; edit the same capture again; quit with edits; redact black text on a transparent image and check every pixel under it is opaque and none show the text's edges.

---

## Group 5: Image size and speed

| Issue | Design |
|---|---|
| #167 | Store the original pixels. A copied PNG is saved byte for byte; other formats become a full-size PNG. Previews already use a separate 200 px copy, and recognition reads its own reduced copy, so nothing else needs the smaller image. History takes more disk space for large images. |
| #171 | Write the display's scale into each capture, so a 400×300 pt area is 400×300 pt when pasted. This also makes the editor's sizes and pixelation correct on Retina. |
| #175 | Encode an area capture off the main thread. A capture with no annotations and no crop is stored as it is, without a second encode. Previews are made straight from the file data instead of decoding the full image several times. |
| #193 | Release image buffers right after each copy and each analysis. Then measure before and after with on-device intelligence on and off, to see what is left and why. |

**Limit:** saving an annotated screenshot still encodes on the main thread, because it happens on an explicit Save or Copy that needs the result at once.

**Tests:** a 5120×2880 PNG comes back byte for byte; a TIFF with 1× and 2× versions keeps the larger one; a rotated photo is stored upright; point size survives; an unedited capture isn't encoded again; preview size.

---

## Group 6: Hub and pasting

| Issue | Design |
|---|---|
| #180 | Without Accessibility access, close the Hub before showing "press ⌘V", so the keys reach the user's app. Let the message wrap instead of cutting it off. |
| #183 | With ⌘ held, match the letter the layout types *with ⌘*. Hebrew and Russian layouts give Latin letters there. Applies to the Hub and the editor. |
| #184 | If the editor or Settings is in front, paste into it. If nothing there accepts a paste, say the text was copied. |
| #188 | After the selected item disappears, select the one that took its place, or the last one. Changing the search or a filter still selects the newest. |
| #189 | Pick the display when the Hub opens. While it is open it stays on its display. |

**Tests:** event order without access; key routing with Hebrew and Russian characters; which app a paste goes to; the next selection at the start, middle and end. The two-display case needs two real displays, so it is checked by reading only.

---

## Group 7: Search

| Issue | Design |
|---|---|
| #176 | Ignore accents and Hebrew vowel marks as well as case, everywhere search compares text. Highlighting uses the same rule. |
| #177 | Compare topics with hyphens and spaces treated as the same. |

**Tests:** café and שָׁלוֹם found without marks, and the reverse; the match highlighted; a hyphenated topic and a two-word topic both found from their menu entry.

---

## Group 8: App and release

| Issue | Design |
|---|---|
| #181 | At launch, before history is opened, look for a running copy of Edison. If there is one, open its Hub and quit. The copy that started first stays. |
| #181 | "Quit & Reopen" starts the new copy while the old one is closing. It leaves a short-lived note, and the new copy then waits for the old one to finish saving instead of quitting. Debug builds skip the check. |
| #185 | Save a read-only security-scoped bookmark with each file. If the file can't be read from its stored location, use the bookmark for paste, Share, Export, Quick Look, Show in Finder and dragging. A moved file is found the same way. Items added before this version have no bookmark and stay as they are. |
| #186 | Turn off `RUNTIME_EXCEPTION_DEBUGGING_TOOL` in all four configurations. |

**Tests:** which copy stays; bookmarks saved, decoded and used after a file moves. In the signed app: open two copies, use Quit & Reopen, read a file after a relaunch, and list the entitlements.
