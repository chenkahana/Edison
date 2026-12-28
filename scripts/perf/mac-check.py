#!/usr/bin/env python3
"""Three Edison checks that need a real Mac: launch after a restart, scrolling, and the on-device text model.

    python3 mac-check.py

Best run right after restarting, before Edison is open. Takes up to five minutes and asks you to scroll once.
It changes no settings and sends nothing anywhere. It does copy five made-up paragraphs, which replaces your clipboard
and adds five entries to Edison's history; each starts with "Edison speed check", so they are easy to find and delete.
"""
import json, os, platform, re, shutil, signal, statistics, subprocess, sys, tempfile, time
import xml.etree.ElementTree as ET
from datetime import datetime

NAME = "Edison - Clipboard Manager"
BUNDLE = "com.chenkahana.Edison"
WORK = tempfile.mkdtemp(prefix="edison-check-")
report = []
failures = []


def sh(*command, **options):
    return subprocess.run(command, capture_output=True, text=True, **options).stdout.strip()


def say(line):
    print(line, flush=True)


def result(line):
    report.append(line)
    say("   " + line)


def pid():
    return sh("pgrep", "-x", NAME).split("\n")[0]


def failed(line):
    """No data is a failed check, never a good result."""
    failures.append(line)
    result("FAILED: " + line)


def debug(line):
    if "--debug" in sys.argv:
        say("DEBUG " + line)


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
        return failed("Launch: Edison opened, but its log didn't show the history loading")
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
    say("\nLast, scrolling. Press Return here and wait for the chime. Then open the Hub, scroll your history")
    input("steadily back and forth until the second chime (about 15 seconds). Press Return to start: ")
    trace, notes = os.path.join(WORK, "scroll.trace"), os.path.join(WORK, "xctrace.txt")
    # Only the dropped-frame instrument: the whole template also profiles every app, and can take minutes to save.
    instruments = sh("xcrun", "xctrace", "list", "instruments").split("\n")
    debug(f"instruments {[i for i in instruments if re.search('hitch|display|anim', i, re.I)]}")
    what = ["--instrument", "Hitches"] if "Hitches" in instruments else ["--template", "Animation Hitches"]
    recorder = subprocess.Popen(["xcrun", "xctrace", "record", *what, "--all-processes", "--time-limit", "18s", "--no-prompt",
                                 "--output", trace], stdout=open(notes, "w"), stderr=subprocess.STDOUT)
    waited = time.time()
    while recorder.poll() is None and time.time() - waited < 60 and not re.search("Starting recording|Ctrl-C", open(notes).read()):
        time.sleep(0.2)
    time.sleep(1)
    if recorder.poll() is not None:
        return failed("Scrolling: Instruments couldn't record: " + open(notes).read().strip()[-200:])
    say("Open the Hub and scroll now…")
    chime()
    before = cpu_seconds()
    time.sleep(15)
    used = cpu_seconds() - before
    chime()
    result(f"Scrolling: Edison used {used / 15 * 100:.0f}% of one core")
    say("Thanks, you can stop. Reading the recording takes up to three minutes…")
    try:
        recorder.wait(timeout=150)
    except subprocess.TimeoutExpired:
        recorder.send_signal(signal.SIGINT)
        try:
            recorder.wait(timeout=20)
        except subprocess.TimeoutExpired:
            recorder.kill()
        debug(open(notes).read())
        return failed("Scrolling: Instruments didn't finish saving, so late frames weren't counted")
    schemas = re.findall(r'schema="([^"]*)"', sh("xcrun", "xctrace", "export", "--input", trace, "--toc"))
    table = next((name for name in ("hitches-summary", "hitches") if name in schemas), None)
    if not table:
        return failed("Scrolling: no dropped-frame table in the recording")
    rows = table_rows(trace, table)
    debug(f"{table}: {len(rows)} rows {rows[:3]}")
    if "--debug" in sys.argv:
        for name in ("hitches-lifetime-interval", "hitches-ca-commit-interval"):
            sample = table_rows(trace, name)
            debug(f"{name}: {len(sample)} rows {sample[:2]}")
    # No late frames only means something if any frames were recorded.
    if not rows and not table_rows(trace, "display-surface-swap"):
        return failed("Scrolling: Instruments recorded no frames, so late frames weren't counted")
    late, elsewhere = [], 0
    for row in rows:
        length = next((raw for name, (raw, _) in row.items() if name and "duration" in name and raw), None)
        if length is None:
            continue
        if any(NAME in (shown or "") for _, shown in row.values()):
            late.append(float(length) / 1e6)
        else:
            elsewhere += 1
    result(f"Scrolling: {len(late)} late frames in Edison in 15 s, {sum(late):.0f} ms late in total, worst {max(late, default=0):.0f} ms "
           f"({elsewhere} late frames not marked as Edison's)")


def model_check(log):
    if int(platform.mac_ver()[0].split(".")[0]) < 26 and "--debug" not in sys.argv:
        return result("Text model: skipped, it needs macOS 26 or later")
    say("\nNext, the on-device text model. This copies five made-up paragraphs, so it replaces what is on your clipboard.")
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
    debug(f"stages {stages}; messages {[e.get('eventMessage') for _, e in log.events(start)][:12]}")
    times = stages.get("textModel")
    if not stages:
        return failed("Text model: Edison logged nothing about the five copies")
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
        for name, check in (("Launch", lambda: launch_check(apps[0], log)), ("Text model", lambda: model_check(log)), ("Scrolling", scroll_check)):
            try:
                if name != "Launch" and not pid():
                    result(f"{name}: skipped, Edison isn't running")
                else:
                    check()
            except Exception as error:  # one failed check mustn't lose the others
                failed(f"{name}: {type(error).__name__}: {str(error)[:200]}")
    finally:
        log.process.terminate()
        shutil.rmtree(WORK, ignore_errors=True)
        say("\n--- Copy from here ---\n" + "\n".join(report) + "\n--- to here ---")
    if failures:
        sys.exit(f"{len(failures)} of 3 checks FAILED and measured nothing.")


main()
