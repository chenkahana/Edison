# Performance

What Edison's speed and memory were in December 2026, what changed in 2.7.1, and what to do next.

Unless a line says otherwise, numbers are from a GitHub virtual Mac (VirtualMac2,1: Apple M1, 3 cores, 7 GB, macOS 15.8.3)
with a made-up history. Settings allows up to 2,500 entries; 10,000 is a stress test. These Macs vary in speed from one
job to the next, so only numbers from the same job are a fair before and after. Scrolling, launching after a restart and the
on-device text model need a real Mac.

## Before and after 2.7.1

2.7.0 and the fixes, built the same way and run by turns on one Mac, twice each. Medians per keypress. Reopening the Hub,
which the fixes don't touch, took 270 and 247 ms, so the turns were even.

| | 2.7.0 | Fixes |
|---|---|---|
| Last key of `type:code`, 2,500 text entries | 1.9 s | 0.11 s |
| Typing a rare word, 2,500 entries | 87 ms | 53 ms |
| Typing "invoice total", 2,500 entries | 101 ms | 75 ms |
| Typing a rare word, 10,000 entries | 218 ms | 80 ms |
| Typing "invoice total", 10,000 entries | 184 ms | 92 ms |

One of the 16 typing attempts with the fixes never reached the search field and is left out. The test tool had similar
trouble with 2.7.0.

- **Kinds of long histories** ([#210](https://github.com/chenkahana/Edison/pull/210)): only 2,000 kinds were remembered, so
  longer histories were classified again on the main thread, twice per keypress. A stack sample shows it.
- **Search** ([#211](https://github.com/chenkahana/Edison/pull/211)): one scan for a rare word in 2,500 entries went from
  about 30 ms, usually twice per key, to 7–14 ms, once.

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

[#218](https://github.com/chenkahana/Edison/pull/218) fixes that defect. Core Animation was converting the whole 5K image to
the display's colours on the main thread; the fix does it before, on a background thread. The three versions were built the
same way and run by turns on one Mac, 12 captures of 5K each:

| Milliseconds | 2.7.0 | 2.7.1 | #218 |
|---|---|---|---|
| Longest stall | 162 (122–246) | 208 (146–426) | 32 (6–146) |
| Thumbnail landed | 865 (754–1166) | 652 (530–1122) | 736 (504–983) |
| Saved in history | 704 (631–1070) | 674 (568–1167) | 792 (566–1003) |
| Memory with the thumbnail up | 88 MB | 85 MB | 30 MB |

It is not a faster capture: by median the thumbnail landed 84 ms later than in 2.7.1 and the save finished 118 ms later. Both
are within the run's noise, so a small slowdown is neither shown nor ruled out.

Copying an edited 5K capture (an arrow drawn on it), 2.6.0 against 2.7.1, six copies each. This is the freeze in
[#199](https://github.com/chenkahana/Edison/issues/199), fixed by [#200](https://github.com/chenkahana/Edison/pull/200) in
2.6.1, so 2.7.0 already had the fix.

| Milliseconds | 2.6.0 | 2.7.1 |
|---|---|---|
| Longest stall | 259 (239–325) | 96 (71–119) |
| Until the clipboard has the copy | 263 (242–327) | 103 (79–129) |

The report measured 1.2–1.5 s on a macOS 27.3 virtual machine; this Mac didn't reproduce a freeze that long.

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
| 1 | Prepare a 5K capture's picture off the main thread ([#218](https://github.com/chenkahana/Edison/pull/218), in review) | 208 ms on the main thread in 2.7.1 | Measured: 32 ms | Done | The table above |
| 2 | Build the Hub window before it is first opened | First opening takes 0.5–1.8 s, and the main thread is blocked for 0.4–1.0 s of it | First opening close to a later one, about 0.25–0.4 s | A day | First openings by turns on one Mac; memory after launch must not grow much |
| 3 | Shorten the capture's landing animation | About 250–280 ms per capture | Whatever is cut from it | Under a day, a design decision | Capture to landed thumbnail |
| 4 | Do less on the main thread after a copy | Stalls of up to 85 ms at 1,000 entries and 170 ms at 10,000; about 10% of the main thread during copies goes to picking the next item to analyse | Not estimated | A day | Longest stall over six copies |
| 5 | Find out what is left of a keypress | 53–75 ms at 2,500 entries, of which the scan is 7–14 ms | Not known until profiled | A day to find out | Time per key |
| 6 | Move the history to SQLite | The whole file is read at launch and rewritten after every change | At 10,000 entries: up to 0.1 s at launch, and 176 ms of background work per change | The big move: migration, recovery and backups | Launch, save time, and recovery tests |

SQLite isn't needed for speed at the sizes Settings allows: saving already happens in the background, and search is fast
without a full-text index. It becomes worth it if the history limit grows well past 2,500, or to make saves safer.

## Measuring again

The tools are on the `perf/measure` branch, under `scripts/perf`. Every push there starts a job on a Mac, unless the commit
message contains `[skip ci]`. `run.py` has the scenarios, `versus` runs two builds by turns, and `receipt` times captures on published builds.
