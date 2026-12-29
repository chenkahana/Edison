"""Runs Edison's performance scenarios on a CI Mac and writes results.json.

    run.py APP WORK_FOLDER LABEL SCENARIO…

Scenarios, each short enough for one job: launch, hub (opening, search, scroll, copies), capture, memory (100 captures),
profile (samples while busy). "prepare" only writes the synthetic histories, so they can be cached.
"""
import json, os, re, shutil, statistics, subprocess, sys, time
from datetime import datetime

APP, WORK, LABEL = sys.argv[1], sys.argv[2], sys.argv[3]
SCENARIOS = sys.argv[4:]
HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "Edison - Clipboard Manager"
DATA = os.path.expanduser("~/Library/Containers/com.chenkahana.Edison/Data/Library/Application Support/Edison")
OUT = os.path.join(WORK, "out", LABEL)
KEYS = {"openHub": 9, "captureScreenshot": 1, "pasteAsPlainText": 35, "captureWindow": 13, "captureFullScreen": 5,
        "capturePreviousArea": 15, "editLastScreenshot": 14, "toggleHistoryPause": 46}
results = {}


def sh(*command, **options):
    return subprocess.run(command, capture_output=True, text=True, **options)


def note(name, value):
    results.setdefault(name, []).append(value)
    brief = {k: v for k, v in value.items() if k != "signposts"} if isinstance(value, dict) else value
    if isinstance(brief, dict) and isinstance(brief.get("main"), dict):
        brief = {**brief, "main": {k: v for k, v in brief["main"].items() if k != "stalls"}}
    print(f"{LABEL} | {name} | {json.dumps(brief)}", flush=True)
    with open(os.path.join(OUT, "results.json"), "w") as file:
        json.dump(results, file, indent=1)


def probe(*arguments, optional=False):
    done = sh(os.path.join(WORK, "probe"), *map(str, arguments))
    try:
        value = json.loads(done.stdout.strip().splitlines()[-1])
    except (IndexError, ValueError):
        value = {"error": (done.stdout + done.stderr)[-400:]}
    if "error" in value and not optional:
        note("problems", {"command": arguments[0], **value})
    return value


def pid():
    return sh("pgrep", "-x", NAME).stdout.split("\n")[0]


def quit_edison():
    sh("pkill", "-9", "-x", NAME)
    time.sleep(1.5)


def arguments(limit=20000, intelligence=True):
    settings = {"schemaVersion": 1, "privacy": {"historyLimit": limit}, "intelligence": {"isEnabled": intelligence}}
    shortcuts = {"map": [part for name, code in KEYS.items() for part in (name, {"keyCode": code, "modifiers": 6400})]}
    data = lambda value: "<" + json.dumps(value).encode().hex() + ">"
    return ["-edison.firstRun.done", "YES", "-SUEnableAutomaticChecks", "NO",
            "-edison.settings.v1", data(settings), "-edison.shortcuts.v2", data(shortcuts)]


class Signposts:
    """Edison's own signposts, streamed for as long as the block runs."""
    def __enter__(self):
        self.path = os.path.join(WORK, "signposts.ndjson")
        self.file = open(self.path, "w")
        self.process = subprocess.Popen(["log", "stream", "--signpost", "--style", "ndjson", "--predicate",
                                         'subsystem == "com.chenkahana.Edison"'], stdout=self.file, stderr=subprocess.DEVNULL)
        time.sleep(2)
        return self

    def __exit__(self, *_):
        self.process.terminate()
        self.process.wait()
        self.file.close()

    def intervals(self, since=0.0, until=1e12):
        time.sleep(1.5)
        begun, found = {}, []
        for line in open(self.path):
            try:
                event = json.loads(line)
            except ValueError:
                continue
            name, kind = event.get("signpostName"), event.get("signpostType")
            if not name or not kind:
                continue
            at = datetime.strptime(event["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z").timestamp()
            key = (name, event.get("signpostID"), event.get("processID"))
            if kind == "begin":
                begun[key] = at
            elif kind == "end" and key in begun:
                start = begun.pop(key)
                if since <= start <= until:
                    found.append({"name": name, "start": start, "end": at, "ms": round((at - start) * 1000, 2)})
        return found


def install(count, folder="histories"):
    quit_edison()
    shutil.rmtree(DATA, ignore_errors=True)
    os.makedirs(DATA)
    if count:
        source = os.path.join(WORK, folder, str(count))
        sh("cp", "-Rc", source + "/.", DATA, check=True)
        note("history size", {"entries": count, "json MB": round(os.path.getsize(DATA + "/history.json") / 1e6, 2)})


def launch(posts=None, **options):
    value = probe("launch", APP, *arguments(**options))
    if posts and "t0" in value:
        load = [p for p in posts.intervals(value["t0"]) if p["name"] == "History Load"]
        if load:
            loaded = load[0]["end"]
            value["loadSignpost"] = load[0]["ms"]
            value["historyLoaded"] = round((loaded - value["t0"]) * 1000, 1)
            # The main thread taking the history in: filtering, checking files, trimming.
            value["blockedAfterLoad"] = round(sum(length for start, length in value["main"]["stalls"] if loaded - 0.05 < start + length / 1000 and start < loaded + 1), 1)
    return value


def memory():
    text = sh("sudo", "vmmap", "--summary", pid()).stdout
    scale = {"K": 1 / 1024, "M": 1, "G": 1024}
    read = lambda label: next((round(float(n) * scale[u], 1) for n, u in re.findall(re.escape(label) + r":\s+([\d.]+)([KMG])", text)), None)
    helper = sh("pgrep", "-x", "VisionService").stdout.strip()
    return {"MB": read("Physical footprint"), "peak MB": read("Physical footprint (peak)"), "helper running": bool(helper)}, text


def loaded_count():
    return len(json.load(open(DATA + "/history.json"))["items"])


def screenshots():
    items = json.load(open(DATA + "/history.json"))["items"]
    images = [i for i in items if "image" in i["payload"]]
    return len(images), sum((i.get("intelligence") or {}).get("visionPass") is not None for i in images)


def prepare():
    """The synthetic histories. Cached between runs, so every run times the same data."""
    pictures = os.path.join(WORK, "histories", "pictures")
    if not os.path.exists(pictures):
        os.makedirs(pictures)
        probe("images", pictures, 40)
    if len(os.listdir(pictures)) != 80:
        shutil.rmtree(pictures)
        sys.exit("the sample pictures weren't written")
    for count in (1000, 2500, 10000):
        folder = os.path.join(WORK, "histories", str(count))
        if not os.path.exists(folder):
            sh(sys.executable, os.path.join(HERE, "history.py"), folder, str(count), pictures, check=True)


    # Takes a second, so it isn't part of the cache.
    folder = os.path.join(WORK, "histories-text", "2500")
    if not os.path.exists(folder):
        sh(sys.executable, os.path.join(HERE, "history.py"), folder, "2500", pictures, "text", check=True)


def launches():
    for count in (1000, 10000):
        install(count)
        with Signposts() as posts:
            for kind in ("cold", "warm"):
                for _ in range(5):
                    quit_edison()
                    if kind == "cold":
                        sh("sudo", "purge")
                        time.sleep(2)
                    note(f"launch {kind} {count}", launch(posts))
            time.sleep(20)
            note(f"idle {count}", {**probe("idle", 30), **memory()[0]})
            check(count)


def check(count):
    note(f"check {count}", {"entries on disk": loaded_count(), "corrupt files": [f for f in os.listdir(DATA) if "corrupt" in f]})


def hub():
    for count in (1000, 10000):
        install(count)
        with Signposts() as posts:
            launch()
            for index in range(6):
                shot = ("shot", f"{OUT}/hub-{count}.png") if index == 5 else ()
                note(f"hub {'first' if index == 0 else 'again'} {count}", probe("hub", *shot))
            for text in ("zephyrquartz", "invoice total"):
                for turn in range(3):
                    probe("hub", "keep")
                    value = probe("type", text, *([f"{OUT}/search-{count}-{text[:4]}.png"] if turn == 0 else []))
                    if "t0" in value:
                        value["filter"] = [p["ms"] for p in posts.intervals(value["t0"], value["t1"]) if p["name"] == "Search Filter"]
                    note(f"search {count} {text}", value)
                    probe("key", 53)  # typing ends with one Esc, which clears the search; this one closes the Hub
                    time.sleep(1)
            probe("hub", "keep")
            for _ in range(2):
                note(f"scroll {count}", probe("scroll", 8))
            note(f"arrows {count}", probe("arrows", 40))
            probe("key", 53)
            note(f"after scroll {count}", memory()[0])
            copies = probe("copies", 6)
            if "t0" in copies:
                copies["save"] = [p["ms"] for p in posts.intervals(copies["t0"]) if p["name"] == "History Save"]
            note(f"copies {count}", copies)
            check(count)


def captures():
    for count in (1000, 10000):
        install(count)
        with Signposts() as posts:
            launch()
            for kind in ("full", "area"):
                for _ in range(8):
                    value = probe("capture", kind)
                    if "t0" in value:
                        value["capture"] = [p["ms"] for p in posts.intervals(value["t0"] - 5) if p["name"] == "Capture"][-1:]
                    note(f"capture {kind} {count}", value)
                    time.sleep(6.5)
            sizes = sorted(os.scandir(DATA + "/images"), key=lambda f: -f.stat().st_mtime)[:2]
            note(f"capture files {count}", [f.stat().st_size for f in sizes])


def animations_on():
    """The runner starts with Reduce Motion set."""
    plist = os.path.expanduser("~/Library/Preferences/com.apple.universalaccess.plist")
    sh("defaults", "write", "com.apple.universalaccess", "reduceMotion", "-bool", "false")
    sh("sudo", "defaults", "write", plist[:-6], "reduceMotion", "-bool", "false")
    sh("sudo", "chown", os.environ["USER"], plist)
    sh("killall", "cfprefsd")
    sh("killall", "universalaccessd")
    time.sleep(3)
    note("reduce motion", probe("motion"))


def motion():
    """Captures and Hub openings with macOS's animations on."""
    animations_on()
    for count in (1000, 10000):
        install(count)
        with Signposts() as posts:
            launch()
            for index in range(6):
                note(f"moving hub {'first' if index == 0 else 'again'} {count}", probe("hub"))
            for kind in ("full", "area"):
                for _ in range(8):
                    value = probe("capture", kind)
                    if "t0" in value:
                        value["capture"] = [p["ms"] for p in posts.intervals(value["t0"] - 5) if p["name"] == "Capture"][-1:]
                    note(f"moving capture {kind} {count}", value)
                    time.sleep(6.5)


def types():
    """The filters that need to know what kind of text an entry is. The last key completes the filter."""
    for count in (1000, 2500, 10000):
        install(count)
        with Signposts() as posts:
            launch()
            for _ in range(2):
                probe("hub", "keep")
                value = probe("type", "type:code")
                if "t0" in value:
                    value["filter"] = [p["ms"] for p in posts.intervals(value["t0"], value["t1"] + 5) if p["name"] == "Search Filter"]
                note(f"type filter {count}", value)
                probe("key", 53)
                time.sleep(1)


def use(version):
    global APP
    quit_edison()
    APP = os.path.join(WORK, "apps", version, NAME + ".app")
    # macOS ties the permission to the first build that uses it. Local builds have no signature in common, so grant it again.
    for service in ("ScreenCapture", "Accessibility", "PostEvent"):
        sh("sudo", "sqlite3", "/Library/Application Support/com.apple.TCC/TCC.db",
           "insert or replace into access(service,client,client_type,auth_value,auth_reason,auth_version,flags,indirect_object_identifier) "
           f"values('kTCCService{service}','com.chenkahana.Edison',0,2,4,1,0,'UNUSED')", check=True)
    sh("sudo", "pkill", "-x", "tccd")


def main_thread(path):
    """Everything the main thread was doing, without the waiting."""
    inside, seen, idle = False, 0, None
    for line in open(path, errors="replace"):
        thread = re.match(r"\s+\d+ Thread_", line)
        if thread:
            if seen:
                break
            inside, seen = True, 1
            continue
        found = re.match(r"([\s+!:|]*)(\d+) (.*)", line)
        if not inside or not found:
            continue
        depth = len(found[1])
        if idle is not None and depth > idle:
            continue
        idle = depth if re.search("mach_msg|__CFRunLoopServiceMachPort", found[3]) else None
        if idle is None and int(found[2]) >= 12:
            seen += 1
            print(f"STACK | {os.path.basename(path)} | {int(found[2]):5} | {' ' * (depth // 2)}{found[3][:150]}")
    if seen < 5:
        note("problems", {"command": "sample", "error": f"no main thread stacks in {path}"})


def stall():
    """The 5K stall: 2.7.0, 2.7.1 and the fix, built the same way, by turns on one Mac. Then where the time goes."""
    animations_on()
    versions = ("2.7.0", "2.7.1", "fix")
    for turn in range(6):
        for version in versions[turn % 3:] + versions[:turn % 3]:
            use(version)
            install(1000)
            launch()
            probe("receipt", "full", DATA, optional=True)
            probe("allow")
            time.sleep(8)
            for _ in range(2):
                for kind in ("full", "area"):
                    note(f"{version} capture {kind}", probe("receipt", kind, DATA))
                    if kind == "full":
                        note(f"{version} memory, thumbnail up", memory()[0])
                    time.sleep(7)
            note(f"{version} memory, thumbnail gone", memory()[0])
    medians([f"{version} capture {kind}" for version in versions for kind in ("full", "area")], 12)
    medians([f"{version} memory, thumbnail up" for version in versions], 12, ("MB", "peak MB"))
    medians([f"{version} memory, thumbnail gone" for version in versions], 6, ("MB", "peak MB"))
    for version in versions:
        use(version)
        launch()
        probe("receipt", "full", DATA, optional=True)
        time.sleep(8)
        path = f"{OUT}/sample-{version}.txt"
        watcher = subprocess.Popen(["sudo", "sample", NAME, "8", "1", "-mayDie", "-file", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(3)
        note(f"{version} while sampled", probe("receipt", "full", DATA))
        watcher.wait()
        main_thread(path)


def firstopen():
    """The first Hub opening after a launch, with and without the window built ahead, by turns on one Mac."""
    versions = ("before", "after")
    names = []
    for count in (1000, 10000):
        for turn in range(6):
            for version in versions[turn % 2:] + versions[:turn % 2]:
                use(version)
                install(count)
                launch()
                quiet, before = probe("watch", 12), memory()[0]
                first = probe("hub")
                again = probe("hub")
                row = {"MB before opening": before["MB"], "MB after opening": memory()[0]["MB"]}
                for key, value in (("stall after launch", quiet), ("first", first), ("again", again)):
                    if "error" in value:
                        row = {"error": f"{key}: {value['error']}"}
                        break
                    row[f"{key}" if key.startswith("stall") else f"{key} stall"] = value["main"]["max"]
                    if "visible" in value:
                        row[f"{key} visible"] = value["visible"]
                name = f"{version} open {count}"
                note(name, row)
                names += [name] if name not in names else []
        check(count)
    medians(names, 6, ("first visible", "first stall", "again visible", "again stall", "stall after launch", "MB before opening", "MB after opening"))


def reopen():
    """Five Hub openings after each launch, with the window built on demand, built early, and built early with keyboard focus kept off search.
    These are branch builds, so the numbers are provisional: they decide what to ship, and aren't for release notes."""
    animations_on()
    versions = ("demand", "early", "focus")
    print("PROVISIONAL | branch builds, not a released version", flush=True)
    for turn in range(6):
        for version in versions[turn % 3:] + versions[:turn % 3]:
            use(version)
            install(1000)
            started = launch()  # watches the main thread long enough to include building the window early
            quiet = probe("watch", 5)
            row = {"launch stall": max(started["main"]["max"], quiet["main"]["max"])} if "main" in started and "main" in quiet else {"error": f"launch: {started} {quiet}"}
            if "error" not in row:  # building early starts 2 s after the history loads, once launching itself is over
                late = [length for start, length in started["main"]["stalls"] if start > started["t0"] + 2] + [quiet["main"]["max"]]
                row["stall 2 s after launch"] = max(late)
            row["MB before opening"] = memory()[0]["MB"]
            for index in range(1, 6):
                value = probe("hub")
                if "error" in value:
                    row = {"error": f"opening {index}: {value['error']}"}
                    break
                row[f"visible {index}"], row[f"stall {index}"], row[f"focus {index}"] = value["visible"], value["main"]["max"], value["focus"]
            else:
                row["MB after opening"] = memory()[0]["MB"]
            note(f"{version} reopen", row)
    medians([f"{version} reopen" for version in versions], 6,
            ["launch stall", "stall 2 s after launch", "MB before opening", "MB after opening"] + [f"{kind} {index}" for kind in ("visible", "stall") for index in range(1, 6)])
    for version in versions:
        use(version)
        launch()
        probe("watch", 5)
        for name, openings, seconds in (("first", 1, 11), ("later", 3, 17)):
            path = f"{OUT}/sample-{version}-{name}.txt"
            watcher = subprocess.Popen(["sudo", "sample", NAME, str(seconds), "1", "-mayDie", "-file", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(5)  # sample takes a while to start
            for _ in range(openings):
                note(f"{version} {name} while sampled", probe("hub"))
            watcher.wait()
            if "openHub" not in open(path, errors="replace").read():
                note("problems", {"command": "sample", "error": f"the Hub opening isn't in {path}"})
            main_thread(path)


def idle():
    """The Hub window built on demand or once the Mac is idle, by turns: the hold-up in the first 25 s after launch and later,
    memory, and the first openings. Then the same with someone using the mouse. Branch builds are provisional; "published" compares
    the released 2.7.3 and 2.7.4."""
    animations_on()
    published = LABEL == "published"
    versions, rounds = (("2.7.3", "2.7.4"), 8) if published else (("demand", "idle"), 6)
    if published:
        for version in versions:
            check_version(version)
    else:
        print("PROVISIONAL | branch builds, not a released version", flush=True)

    def started():
        begun = launch()
        early, late = probe("watch", 17), probe("watch", 20)
        for value in (begun, early, late):
            if "main" not in value:
                return {"error": f"after launch: {value}"}
        soon = [length for start, length in begun["main"]["stalls"] if start > begun["t0"] + 2] + [early["main"]["max"]]
        return {"stall 2-25 s after launch": max(soon), "stall 25-45 s after launch": late["main"]["max"], "MB before opening": memory()[0]["MB"]}

    for turn in range(rounds):
        for version in versions[turn % 2:] + versions[:turn % 2]:
            use(version)
            install(1000)
            row = started()
            for index in range(1, 4):
                value = probe("hub")
                if "error" in value:
                    row = {"error": f"opening {index}: {value['error']}"}
                    break
                row[f"visible {index}"], row[f"stall {index}"], row[f"focus {index}"] = value["visible"], value["main"]["max"], value["focus"]
            note(f"{version} idle", row)
    keys = ["stall 2-25 s after launch", "stall 25-45 s after launch", "MB before opening"]
    medians([f"{version} idle" for version in versions], rounds, keys + [f"{kind} {index}" for kind in ("visible", "stall") for index in range(1, 4)])
    use(versions[1])
    for _ in range(2):
        install(1000)
        moving = subprocess.Popen([os.path.join(WORK, "probe"), "wiggle", "70"], stdout=subprocess.DEVNULL)
        note("idle while in use", started())
        moving.terminate()
        moving.wait()
    medians(["idle while in use"], 2, keys)


def medians(names, expected, keys=("shown", "landed", "png", "saved", "stall", "stallAfterShown", "copied")):
    print("RECEIPT | medians (lowest-highest), ms")
    for name in names:
        values = [v for v in results.get(name, []) if "error" not in v]
        if len(values) != expected:
            note("problems", {"command": name, "error": f"{len(values)} of {expected} measurements worked"})
        for key in keys:
            found = [v[key] for v in values if v.get(key) is not None]
            if found:
                print(f"RECEIPT | {name} | {key} | {statistics.median(found):.0f} ({min(found):.0f}-{max(found):.0f}) | n={len(found)}", flush=True)


def receipt():
    """Published builds by turns on one Mac: captures on 2.7.0 and 2.7.1, then copying an edited capture on 2.6.0 and 2.7.1."""
    animations_on()

    def turns(old, new, measure):
        for order in ((old, new), (new, old), (old, new)):
            for version in order:
                use(version)
                install(1000)
                launch()
                probe("receipt", "full", DATA, optional=True)  # the first one after a launch is slower, so it isn't counted
                probe("allow")
                time.sleep(8)
                measure(version)

    def captures(version):
        for _ in range(2):
            for kind in ("full", "area"):
                note(f"{version} capture {kind}", probe("receipt", kind, DATA))
                time.sleep(7)

    def edits(version):
        for _ in range(2):
            probe("capture", "full")
            time.sleep(7)
            note(f"{version} edited copy", probe("editcopy"))
            time.sleep(3)

    turns("2.7.0", "2.7.1", captures)
    turns("2.6.0", "2.7.1", edits)
    medians([f"{version} capture {kind}" for version in ("2.7.0", "2.7.1") for kind in ("full", "area")]
            + ["2.6.0 edited copy", "2.7.1 edited copy"], 6)


def check_version(version):
    found = sh("defaults", "read", f"{WORK}/apps/{version}/{NAME}.app/Contents/Info.plist", "CFBundleShortVersionString").stdout.strip()
    if found != version:
        sys.exit(f"FAILED: the app for {version} says it is {found}")


def released():
    """Published 2.7.0, 2.7.1 and 2.7.3 by turns on one Mac: 5K captures, then copying an edited one."""
    animations_on()
    versions = ("2.7.0", "2.7.1", "2.7.3")
    for version in versions:
        check_version(version)
    for turn in range(6):
        for version in versions[turn % 3:] + versions[:turn % 3]:
            use(version)
            install(1000)
            launch()
            probe("receipt", "full", DATA, optional=True)  # the first one after a launch is slower, so it isn't counted
            probe("allow")
            time.sleep(8)
            for _ in range(4):
                note(f"{version} round {turn + 1}", {})
                note(f"{version} capture full", probe("receipt", "full", DATA))
                time.sleep(7)
            probe("capture", "full")
            time.sleep(7)
            note(f"{version} edited copy", probe("editcopy"))
    medians([f"{version} capture full" for version in versions], 24)
    medians([f"{version} edited copy" for version in versions], 6)


def versus():
    """One short turn of everything the fixes touch, and Hub openings, which they don't: those show how even the turns are.
    Run it for the old and the new build by turns on one Mac."""
    animations_on()
    install(1000)
    with Signposts() as posts:
        launch()
        for index in range(5):
            note(f"hub {'first' if index == 0 else 'again'}", probe("hub"))
        for kind in ("full", "area"):
            for _ in range(5):
                value = probe("capture", kind)
                if "t0" in value:
                    value["capture"] = [p["ms"] for p in posts.intervals(value["t0"] - 5) if p["name"] == "Capture"][-1:]
                note(f"capture {kind}", value)
                time.sleep(6.5)
    for count in (2500, 10000):
        install(count)
        with Signposts() as posts:
            launch()
            time.sleep(12)
            for text in ("zephyrquartz", "invoice total"):
                for _ in range(2):
                    probe("hub", "keep")
                    value = probe("type", text)
                    if "t0" in value:
                        value["filter"] = [p["ms"] for p in posts.intervals(value["t0"], value["t1"]) if p["name"] == "Search Filter"]
                    note(f"search {count} {text}", value)
                    time.sleep(2)
                    probe("key", 53)
                    time.sleep(1)
    classify([("2500 all text", 2500, "histories-text")])


def classify(cases=(("2500 all text", 2500, "histories-text"), ("2500 mixed", 2500, "histories"), ("10000 mixed", 10000, "histories"))):
    """Is `type:code` slow because the main thread classifies text again? Times it, then samples the same typing."""
    for name, count, folder in cases:
        install(count, folder)
        with Signposts() as posts:
            launch()
            time.sleep(12)  # Edison classifies everything once in the background; let it finish
            for turn in range(4):
                sampled = turn == 3
                probe("hub", "keep")
                if sampled:
                    path = f"{OUT}/sample-classify {name}.txt"
                    watcher = subprocess.Popen(["sudo", "sample", NAME, "20" if count > 5000 else "10", "1", "-mayDie", "-file", path],
                                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    time.sleep(3)  # it reads symbols before it starts recording
                value = probe("type", "type:code")
                if "t0" in value:
                    value["filter"] = [p["ms"] for p in posts.intervals(value["t0"], value["t1"] + 5) if p["name"] == "Search Filter"]
                note(f"classify {name}{' while sampled' if sampled else ''}", value)
                if sampled:
                    watcher.wait()
                # Typing can still be catching up; a key sent meanwhile left the Hub open for the next turn.
                time.sleep(6 if count > 5000 else 3)
                probe("key", 53)
                time.sleep(1)
        digest(f"classify {name}")


def after_captures():
    install(0)
    launch(limit=2500)
    note("memory", {"captures": 0, **memory()[0]})
    taken = 0
    for target in (1000,):
        began = time.time()
        while taken < target:
            probe("key", 5, "hyper")
            taken += 1
            time.sleep(1.0)
            if taken % 100 == 0:
                note("memory while capturing", {"captures": taken, "seconds": round(time.time() - began), **memory()[0]})
        # Until Vision has read them all, then one idle minute.
        waited = time.time()
        stored = read = 0
        while time.time() - waited < 480:
            time.sleep(10)
            stored, read = screenshots()
            if stored and stored == read:
                break
        note("memory", {"captures": taken, "stage": "analysis done", "stored": stored, "read": read,
                        "analysis tail s": round(time.time() - waited), **memory()[0]})
        time.sleep(60)
        value, text = memory()
        note("memory", {"captures": taken, "stage": "one idle minute later", **value})
        open(f"{OUT}/vmmap-{taken}.txt", "w").write(text)


def script():
    """Runs mac-check.py the way a person would: Edison closed, then opening the Hub and scrolling when it asks."""
    launch()
    quit_edison()
    given = arguments(limit=2500)
    for key, value in zip(given[::2], given[1::2]):
        kind = ["-data", value.strip("<>")] if value.startswith("<") else ["-bool", value]
        print(sh("defaults", "write", os.path.join(DATA, "../../Preferences/com.chenkahana.Edison"), key[1:], *kind).stderr, end="")
    sh("killall", "cfprefsd")
    install(2500)
    path = f"{OUT}/mac-check.log"
    person = subprocess.Popen([sys.executable, "-u", os.path.join(HERE, "mac-check.py"), "--debug"], stdin=subprocess.PIPE,
                              stdout=open(path, "w"), stderr=subprocess.STDOUT, text=True)
    person.stdin.write("\n" * 5)
    person.stdin.flush()
    began, scrolled = time.time(), False
    while person.poll() is None and time.time() - began < 600:
        if not scrolled and "scroll now" in open(path).read():
            scrolled = True
            note("script hub", probe("hub", "keep"))
            note("script scroll", probe("scroll", 8))
        time.sleep(0.5)
    person.kill()
    print(open(path).read(), flush=True)
    if person.wait() != 0:
        note("problems", {"command": "mac-check.py", "error": f"exit {person.returncode}"})


def profile():
    install(10000)
    sampler = lambda name, seconds: subprocess.Popen(["sudo", "sample", NAME, str(seconds), "1", "-wait", "-mayDie", "-file", f"{OUT}/sample-{name}.txt"],
                                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    def during(name, seconds, *steps):
        watcher = sampler(name, seconds)
        time.sleep(1)
        for step in steps:
            step()
        watcher.wait()
    during("launch", 5, launch)
    during("hub", 4, lambda: probe("hub"), lambda: probe("hub"))
    probe("hub", "keep")
    during("search", 6, lambda: probe("type", "zephyrquartz"))
    during("scroll", 7, lambda: probe("scroll", 8))
    probe("key", 53)
    time.sleep(1)
    during("copies", 6, lambda: probe("copies", 4))
    during("capture", 4, lambda: probe("capture", "full"))
    for name in ("launch", "hub", "search", "scroll", "copies", "capture"):
        digest(name)


def digest(name):
    """Prints Edison's own functions on the main thread, with the share of the time they were running."""
    try:
        lines = open(f"{OUT}/sample-{name}.txt", errors="replace").read().split("\n")
    except OSError as error:
        return print(f"PROFILE | {name} | {error}")
    total, shown, inside = 0, 0, False
    for line in lines:
        thread = re.match(r"\s+(\d+) Thread_", line)
        if thread:
            inside = total == 0
            total = total or int(thread[1])
            continue
        if line.startswith("Total number"):
            break
        found = re.match(r"([\s+!:|]*)(\d+) (.*)", line)
        if inside and found and "(in Edison" in line and int(found[2]) >= max(3, total * 0.02) and shown < 60:
            print(f"PROFILE | {name} | {int(found[2]) * 100 / total:5.1f}% | {' ' * (len(found[1]) // 4)}{re.sub(r'  .in Edison.*', '', found[3])[:170]}")
            shown += 1
    top = next((i for i, line in enumerate(lines) if line.startswith("Sort by top of stack")), None)
    for line in lines[top + 1:top + 13] if top else []:
        if not line.strip():
            break
        print(f"PROFILE | {name} | top of stack | {line.strip()[:170]}", flush=True)


def main():
    os.makedirs(OUT, exist_ok=True)
    prepare()
    if SCENARIOS == ["prepare"]:
        return
    info = lambda key: sh("defaults", "read", APP + "/Contents/Info.plist", key).stdout.strip()
    note("machine", {"build": f"{info('CFBundleShortVersionString')} ({info('CFBundleVersion')})", "label": LABEL,
                     "model": sh("sysctl", "-n", "hw.model").stdout.strip(), "chip": sh("sysctl", "-n", "machdep.cpu.brand_string").stdout.strip(),
                     "cores": sh("sysctl", "-n", "hw.ncpu").stdout.strip(), "memory GB": int(sh("sysctl", "-n", "hw.memsize").stdout) // 2**30,
                     "macOS": sh("sw_vers", "-productVersion").stdout.strip(), "image": os.environ.get("ImageVersion", "")})
    # The first captures on a new Mac bring up macOS's own reminder; get that over with. This also makes the container.
    quit_edison()
    launch()
    for _ in range(2):
        probe("capture", "full", optional=True)
        time.sleep(3)
        probe("allow")
        probe("key", 53)
        time.sleep(4)
    for scenario in SCENARIOS:
        {"launch": launches, "hub": hub, "capture": captures, "memory": after_captures, "profile": profile, "motion": motion, "types": types, "classify": classify, "versus": versus, "receipt": receipt, "released": released, "stall": stall, "firstopen": firstopen, "reopen": reopen, "idle": idle, "script": script}[scenario]()
    quit_edison()
    if "problems" in results:
        sys.exit(f"FAILED: {len(results['problems'])} measurements didn't work, so this run doesn't count as clean")


main()
