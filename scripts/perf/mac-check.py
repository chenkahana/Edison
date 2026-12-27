#!/usr/bin/env python3
"""Three Edison checks that need a real Mac: launch after a restart, scrolling, and the on-device text model.

    python3 mac-check.py

Best run right after restarting, before Edison is open. Takes about two minutes and asks you to scroll once.
It changes no settings and sends nothing anywhere. It does copy five made-up paragraphs, which replaces your clipboard
and adds five entries to Edison's history; each starts with "Edison speed check", so they are easy to find and delete.
"""
import glob, json, os, platform, re, shutil, statistics, subprocess, sys, tempfile, time
import xml.etree.ElementTree as ET
from datetime import datetime

NAME = "Edison - Clipboard Manager"
BUNDLE = "com.chenkahana.Edison"
WORK = tempfile.mkdtemp(prefix="edison-check-")
report = []


def sh(*command, **options):
    return subprocess.run(command, capture_output=True, text=True, **options).stdout.strip()


def say(line):
    print(line, flush=True)


def result(line):
    report.append(line)
    say("   " + line)


def pid():
    return sh("pgrep", "-x", NAME).split("\n")[0]


def cpu_seconds():
    parts = [float(p) for p in sh("ps", "-o", "cputime=", "-p", pid()).replace("-", ":").split(":")]
    return sum(value * 60 ** power for power, value in enumerate(reversed(parts[-3:])))


def chime():
    subprocess.run(["afplay", "/System/Library/Sounds/Ping.aiff"], stderr=subprocess.DEVNULL)


class EdisonLog:
    """What Edison itself writes to the system log: step names and times, never clipboard text."""
    def __init__(self):
        self.path = os.path.join(WORK, "log.ndjson")
        self.process = subprocess.Popen(
            ["log", "stream", "--signpost", "--level", "debug", "--style", "ndjson", "--predicate", f'subsystem == "{BUNDLE}"'],
            stdout=open(self.path, "w"), stderr=subprocess.DEVNULL)
        time.sleep(3)

    def events(self, since):
        for line in open(self.path, errors="replace"):
            try:
                event = json.loads(line)
                at = datetime.strptime(event["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z").timestamp()
            except (ValueError, KeyError):
                continue
            if at >= since:
                yield at, event


def launch_check(app, log):
    minutes = (time.time() - int(re.search(r"sec = (\d+)", sh("sysctl", "-n", "kern.boottime"))[1])) / 60
    if pid():
        return result(f"Launch: skipped, Edison was already open ({minutes:.0f} min after the restart)")
    start = time.time()
    subprocess.run(["open", app])
    loaded = None
    while time.time() - start < 60 and loaded is None:
        time.sleep(0.5)
        loaded = next((at for at, e in log.events(start) if e.get("signpostName") == "History Load" and e.get("signpostType") == "end"), None)
    if loaded is None:
        return result("Launch: Edison opened, but its log didn't show the history loading")
    result(f"Launch: history ready after {loaded - start:.2f} s, {minutes:.0f} min after the restart")
    time.sleep(5)


def table_rows(trace, schema):
    """Rows of one Instruments table as {column: (raw value, shown value)}. Repeated values are references to earlier ones."""
    text = sh("xcrun", "xctrace", "export", "--input", trace, "--xpath", f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]')
    if not text:
        return []
    root = ET.fromstring(text[text.index("<?xml"):] if "<?xml" in text else text)
    known = {node.get("id"): node for node in root.iter() if node.get("id")}
    rows = []
    for node in root.iter("node"):
        names = [c.findtext("mnemonic") for c in node.iter("col")]
        for row in node.iter("row"):
            cells = [known.get(cell.get("ref"), cell) for cell in row]
            rows.append({name: (cell.text, cell.get("fmt")) for name, cell in zip(names, cells)})
    return rows


def scroll_check():
    if not sh("xcode-select", "-p").endswith("Contents/Developer") or not sh("xcrun", "--find", "xctrace"):
        return result("Scrolling: skipped, it needs Xcode")
    say("\nNext, scrolling. Press Return here and wait for the chime. Then open the Hub, scroll your history")
    input("steadily back and forth until the second chime (about 15 seconds). Press Return to start: ")
    trace = os.path.join(WORK, "scroll.trace")
    recorder = subprocess.Popen(["xcrun", "xctrace", "record", "--template", "Animation Hitches", "--all-processes",
                                 "--time-limit", "18s", "--no-prompt", "--output", trace],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    output = ""
    for line in recorder.stdout:
        output += line
        if "Starting recording" in line or "Ctrl-C" in line:
            break
    if recorder.poll() is not None:
        return result("Scrolling: Instruments couldn't record: " + output.strip()[-200:])
    time.sleep(1)
    say("Open the Hub and scroll now…")
    chime()
    before = cpu_seconds()
    time.sleep(15)
    used = cpu_seconds() - before
    chime()
    say("Thanks, you can stop. Reading the recording takes up to a minute…")
    output += recorder.communicate(timeout=300)[0]
    schemas = re.findall(r'schema="([^"]*)"', sh("xcrun", "xctrace", "export", "--input", trace, "--toc"))
    if "hitches" not in schemas:
        return result(f"Scrolling: no dropped-frame table in the recording ({', '.join(sorted(set(schemas)))[:300]})")
    rows = table_rows(trace, "hitches")
    if "--debug" in sys.argv:
        say(f"DEBUG schemas {sorted(set(schemas))}\nDEBUG {len(rows)} rows {rows[:3]}")
    late = [float(row["duration"][0]) / 1e6 for row in rows
            if any(NAME in (shown or "") for _, shown in row.values()) and (row.get("duration") or (None,))[0]]
    result(f"Scrolling: {len(late)} late frames in Edison in 15 s, {sum(late):.0f} ms late in total, worst {max(late, default=0):.0f} ms; "
           f"CPU {used / 15 * 100:.0f}% of one core")


def model_check(log):
    if int(platform.mac_ver()[0].split(".")[0]) < 26 and "--debug" not in sys.argv:
        return result("Text model: skipped, it needs macOS 26 or later")
    say("\nLast, the on-device text model. This copies five made-up paragraphs, so it replaces what is on your clipboard.")
    if input("Press Return to go on, or type s and Return to skip: ").strip().lower() == "s":
        return result("Text model: skipped")
    start, before = time.time(), cpu_seconds()
    topics = ("a train timetable that changed in spring", "repairing a wooden kitchen chair", "a recipe for lentil soup",
              "planning a small vegetable garden", "choosing a tent for a rainy weekend")
    for number, topic in enumerate(topics, 1):
        text = (f"Edison speed check {number}: notes about {topic}. The first part lists what is needed and why it matters. "
                "The second part explains the order of the steps, what can go wrong, and how long each one usually takes. "
                "The last part is a short summary for someone who has never done it before.")
        subprocess.run(["pbcopy"], input=text, text=True)
        time.sleep(8)
    time.sleep(10)
    stages = {}
    for _, event in log.events(start):
        found = re.match(r"(\w+): ([\d,.]+)\s?ms$", event.get("eventMessage") or "")
        if found:
            stages.setdefault(found[1], []).append(float(found[2].replace(",", "")))
    if "--debug" in sys.argv:
        say(f"DEBUG stages {stages}; messages {[e.get('eventMessage') for _, e in log.events(start)][:12]}")
    times = stages.get("textModel")
    result(f"Text model: {len(times)} texts, median {statistics.median(times):.0f} ms, slowest {max(times):.0f} ms" if times
           else "Text model: it didn't run (Apple Intelligence off, Low Power Mode, or Smart features off in Edison)")
    result(f"Edison used {cpu_seconds() - before:.1f} s of CPU for the five copies")


def main():
    apps = [a for a in (f"/Applications/{NAME}.app", os.path.expanduser(f"~/Applications/{NAME}.app")) if os.path.exists(a)]
    if not apps:
        sys.exit(f"{NAME} isn't in Applications")
    version = sh("defaults", "read", apps[0] + "/Contents/Info.plist", "CFBundleShortVersionString")
    result(f"Edison {version} on {sh('sysctl', '-n', 'hw.model')}, {sh('sysctl', '-n', 'machdep.cpu.brand_string')}, "
           f"{int(sh('sysctl', '-n', 'hw.memsize')) // 2**30} GB, macOS {platform.mac_ver()[0]}")
    log = EdisonLog()
    try:
        launch_check(apps[0], log)
        if not pid():
            return result("Edison isn't running, so the other checks were skipped")
        scroll_check()
        model_check(log)
    finally:
        log.process.terminate()
        shutil.rmtree(WORK, ignore_errors=True)
        say("\n--- Copy from here ---\n" + "\n".join(report) + "\n--- to here ---")


main()
