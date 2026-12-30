# Performance

What Edison's speed and memory were in December 2026, what changed in 2.7.1, 2.7.3 and 2.7.4, and what to do next.

Unless a line says otherwise, numbers are from a GitHub virtual Mac (VirtualMac2,1: Apple M1, 3 cores, 7 GB, macOS 15.8.3)
with a made-up history. Settings allows up to 2,500 entries; 10,000 is a stress test. These Macs vary in speed from one
job to the next, so only numbers from the same job are a fair before and after. Scrolling, launching after a restart and the
on-device text model need a real Mac.

## What changed in 2.7.1, 2.7.3 and 2.7.4

Numbers for a change are only quoted here once they are measured on the released build.

- **Kinds of long histories** ([#210](https://github.com/chenkahana/Edison/pull/210)): only 2,000 kinds were remembered, so
  longer histories were classified again on the main thread, twice per keypress. Now every item's kind is kept. Not measured
  on a released build yet.
- **Search** ([#211](https://github.com/chenkahana/Edison/pull/211)): each key scans prepared text once, instead of the raw
  text, usually twice. Not measured on a released build yet.

### Captures

Published 2.7.0 and 2.7.1 by turns on one Mac: 5120×2880 display, 1,000 entries, animations on, six captures of each kind
per version, the first after each launch not counted. Medians, with the lowest and highest. A full-screen capture is timed
from the keystroke, an area (800×500 pixels) from releasing the mouse. "Saved" is when `history.json` has the new item,
and includes the 0.25 s Edison waits before writing. The stall is the longest time the main thread didn't answer, until
one second after everything was done.

| Milliseconds | 5K, 2.7.0 | 5K, 2.7.1 | Area, 2.7.0 | Area, 2.7.1 |
|---|---|---|---|---|
| Image first on screen | 500 (441–646) | 452 (310–509) | 67 (63–216) | 70 (56–157) |
| Thumbnail landed | 789 (723–926) | 675 (590–757) | 351 (340–486) | 329 (313–428) |
| PNG on disk | 366 (318–455) | 420 (338–492) | 51 (29–177) | 77 (51–155) |
| Saved in history | 667 (603–767) | 701 (633–775) | 329 (322–466) | 352 (335–425) |
| Longest stall | 127 (101–171) | 184 (151–231) | 21 (1–123) | 10 (1–65) |

- With [#209](https://github.com/chenkahana/Edison/pull/209) the thumbnail lands about 115 ms sooner at 5K, and the image
  arrives at the same moment as the PNG rather than after it. An area takes about the same time as in 2.7.0.
- The longest stall at 5K got about 57 ms longer, a defect introduced in 2.7.1. It comes before the image appears;
  afterwards neither version stalls for more than 16 ms, saving included.

[#218](https://github.com/chenkahana/Edison/pull/218), in 2.7.3, fixes that defect. Core Animation was converting the whole 5K
image to the display's colours on the main thread; the fix does it before, on a background thread. The published versions by
turns on one Mac, in [another job](https://github.com/chenkahana/Edison/actions/runs/52380501510), six rounds of four 5K
captures each:

| Milliseconds | 2.7.0 | 2.7.1 | 2.7.3 |
|---|---|---|---|
| Longest stall | 135 (93–231) | 220 (107–369) | 26 (12–48) |
| Image first on screen | 611 (440–921) | 506 (337–910) | 400 (272–716) |
| Thumbnail landed | 893 (702–1204) | 777 (597–1092) | 662 (557–916) |
| PNG on disk | 438 (306–691) | 494 (330–769) | 464 (330–659) |
| Saved in history | 752 (594–1011) | 792 (616–1114) | 772 (613–968) |

- The longest stall in any 2.7.3 capture is shorter than the shortest in 2.7.0. That is about the stall only: the other times
  overlap between versions.
- The thumbnail landed sooner than in 2.7.1 in five of the six rounds.
- Saving shows no clear difference from 2.7.1: sooner in four rounds, later in two.

Copying an edited 5K capture (an arrow drawn on it), 2.6.0 against 2.7.1, six copies each. This is the freeze in
[#199](https://github.com/chenkahana/Edison/issues/199), fixed by [#200](https://github.com/chenkahana/Edison/pull/200) in
2.6.1, so 2.7.0 already had the fix.

| Milliseconds | 2.6.0 | 2.7.1 |
|---|---|---|
| Longest stall | 259 (239–325) | 96 (71–119) |
| Until the clipboard has the copy | 263 (242–327) | 103 (79–129) |

The report measured 1.2–1.5 s on a macOS 27.3 virtual machine; this Mac didn't reproduce a freeze that long.

2.7.3 doesn't change this. In the job that compared the three versions, six copies each, the longest stall was 147 ms
(126–368) in 2.7.0, 149 ms (133–335) in 2.7.1 and 155 ms (105–279) in 2.7.3. That was another Mac, so don't compare it with
the table above.

### Opening the Hub

[#222](https://github.com/chenkahana/Edison/pull/222), in 2.7.4, builds the Hub window before it is first opened, once the Mac
is idle: at least 30 s after the history has loaded, with no input in any app for 10 s and no Edison window using the keyboard.
If the Hub is opened before that, it is built then, as in 2.7.3.

Published builds by turns on one Mac, in [one job](https://github.com/chenkahana/Edison/actions/runs/52587048355): eight rounds,
1,000 entries, animations on, and the Mac left idle after each launch until the window was built. Medians, with the lowest and
highest:

| | 2.7.3 | 2.7.4 |
|---|---|---|
| First Hub opening until visible | 630 ms (456–1071) | 374 ms (296–469) |
| Longest stall, 2–25 s after launch | 7 ms (5–24) | 8 ms (7–17) |
| Longest stall, 25–45 s after launch, when 2.7.4 builds the window | 10 ms (6–13) | 355 ms (305–642) |
| Memory before the Hub is opened | 19 MB (18–20) | 35 MB (33–36) |

- The first opening was faster in 2.7.4 in all eight rounds. The second and third take about as long in both versions.
- The cost is a stall while the Mac is idle, about 355 ms. Two of the eight launches were slower: 563 and 642 ms. Someone who
  comes back to Edison during it waits for the rest of it.
- The other cost is about 16 MB more memory, from then until the Hub is first opened.
- With the pointer kept moving, in two launches of 2.7.4, the window wasn't built: no stall was longer than 17 ms, and memory
  was 19–20 MB.

## Baseline

| | 1,000 entries | 10,000 entries | Version |
|---|---|---|---|
| Launch until the history is loaded, file cache emptied | 2.5 s | 2.3 s | 2.6.3 |
| Launch until the history is loaded, opened again | 0.46 s | 0.84 s | 2.6.3 |
| Memory after launch | 19 MB | 44 MB | 2.6.3 |
| Idle CPU | 0.02% | 0.03% | 2.6.3 |
| First Hub opening until visible, one try each | 1.8 s | 0.82 s | 2.7.0 |
| Later Hub openings until visible | 415 ms | 384 ms | 2.7.0 |
| Full-screen capture until the thumbnail lands | 827 ms | 726 ms | 2.7.0 |
| Area capture until the thumbnail lands | 540 ms | 502 ms | 2.7.0 |
| Longest main-thread stall while scrolling | not measured | about 32 ms | 2.6.3 |
| Longest main-thread stall after a copy | 85 ms | 170 ms | 2.6.3 |

From the image first appearing to the thumbnail landing takes about 250–280 ms, which is mostly animation.

Memory with full-screen captures, one idle minute after every image was read:

| | 2.6.3 | 2.7.0 |
|---|---|---|
| Start | 13 MB | 13 MB |
| After 100 captures | 124 MB | 19 MB |
| Highest point | 173 MB | 59 MB |

The change is [#204](https://github.com/chenkahana/Edison/pull/204), which reads images in a separate process. That process
isn't counted here; it quits when it is done.

2.7.1 with 1,000 captures in 19 minutes: 13 MB at the start, 30 MB after the last capture, and 37 MB nine minutes later, which
was also about the highest point. Reading the images hadn't caught up: 758 of 1,000 were done after eight minutes, so memory after
all of them are read is not measured. That is about 2.2 s per image, while captures were also running.

Separate steps, timed on their own:

| | 1,000 entries | 10,000 entries |
|---|---|---|
| Read the JSON history | 12 ms | 120 ms |
| Write it, in the background, after every change | 14 ms | 176 ms |
| SQLite prototype: read the newest 60 | not measured | 9 ms |
| SQLite prototype: add one entry | not measured | 0.08 ms |
| SQLite prototype: import the whole history once | not measured | 717 ms |

## What to do next

| | What | What it costs now | Expected win | Size | Proof |
|---|---|---|---|---|---|
| 1 | Prepare a 5K capture's picture off the main thread ([#218](https://github.com/chenkahana/Edison/pull/218)) | Stalled the main thread for 220 ms in 2.7.1 | 26 ms in 2.7.3 | Done in 2.7.3 | The captures above |
| 2 | Build the Hub window before it is first opened ([#222](https://github.com/chenkahana/Edison/pull/222)) | First opening took 630 ms in 2.7.3 | 374 ms in 2.7.4, for a stall while idle and 16 MB | Done in 2.7.4 | Opening the Hub, above |
| 3 | Shorten the capture's landing animation | About 250–280 ms per capture | Whatever is cut from it | Under a day, a design decision | Capture to landed thumbnail |
| 4 | Do less on the main thread after a copy | Stalls of up to 85 ms at 1,000 entries and 170 ms at 10,000; about 10% of the main thread during copies goes to picking the next item to analyse | Not estimated | A day | Longest stall over six copies |
| 5 | Find out what is left of a keypress | Not measured on a released build yet | Not known until profiled | A day to find out | Time per key |
| 6 | Move the history to SQLite | The whole file is read at launch and rewritten after every change | At 10,000 entries: up to 0.1 s at launch, and 176 ms of background work per change | The big move: migration, recovery and backups | Launch, save time, and recovery tests |

SQLite isn't needed for speed at the sizes Settings allows: saving already happens in the background, and search is fast
without a full-text index. It becomes worth it if the history limit grows well past 2,500, or to make saves safer.

## Measuring again

The tools are on the `perf/measure` branch, under `scripts/perf`. Every push there starts a job on a Mac, unless the commit
message contains `[skip ci]`. `run.py` has the scenarios, `versus` runs two builds by turns, and `receipt` and
`released` time captures on published builds. `idle` times Hub openings.
