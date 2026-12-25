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
| 1 | Recording what you copy | #159 #160 #161 #169 #178 #182 #191 #192 | One rewrite of how `ClipboardMonitor` reads a change | ☐ | ☐ | ☐ |
| 2 | Keeping history intact | #162 #166 #168 #170 | One item lifecycle in `ClipboardCoordinator` | ☐ | ☐ | ☐ |
| 3 | Capture sessions | #157 #172 #173 #174 #194 | Overlay lifetime and screen coordinates in `CaptureEngine` | ☐ | ☐ | ☐ |
| 4 | Editor safety | #158 #164 #165 | Unsaved work and redaction | ☐ | ☐ | ☐ |
| 5 | Image size and speed | #167 #171 #175 #193 | One image pipeline, off the main thread | ☐ | ☐ | ☐ |
| 6 | Hub and pasting | #180 #183 #184 #188 #189 | Keyboard, focus and paste target | ☐ | ☐ | ☐ |
| 7 | Search | #176 #177 | One text-matching rule | ☐ | ☐ | ☐ |
| 8 | App and release | #181 #185 #186 | Launch, sandbox access and entitlements | ☐ | ☐ | ☐ |

Groups 1 to 4 and #180 and #181 hold every launch blocker, so they matter most if time runs short.

## Finish

- Full test suite and Release build pass, and the VM stress test is repeated on the finished build.
- `CHANGELOG.md` has a section for the release.
- This file and the progress comments are removed, and the description lists every issue the pull request closes.
- Merging is left to Chen.

## Overlap to resolve

#196 also changes `ClipboardCoordinator` and `AppState`. Whichever merges second needs a merge from `main`.
