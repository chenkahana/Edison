// Times the running Edison from outside: key presses in, window-server and accessibility answers out.
// Every command prints one JSON line. Times are milliseconds; `t0` is seconds since 1970, to line up with signposts.
import AppKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers

let args = Array(CommandLine.arguments.dropFirst())
let bundleID = "com.chenkahana.Edison"
func now() -> Double { Date().timeIntervalSince1970 }
func ms(_ from: Double, _ to: Double = now()) -> Double { ((to - from) * 10_000).rounded() / 10 }
func out(_ value: [String: Any]) {
    print(String(data: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), encoding: .utf8)!)
}
func fail(_ why: String) -> Never { out(["error": why]); exit(1) }
func running() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
func requirePID() -> pid_t { running()?.processIdentifier ?? { fail("Edison isn't running") }() }

// MARK: Input

let hyper: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl]
/// Returns the time the key went down.
@discardableResult
func press(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: UInt16? = nil) -> Double {
    let start = now()
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags
        if var text { event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &text) }
        event.post(tap: .cghidEventTap)
        if down { usleep(8_000) }
    }
    return start
}
func mouse(_ type: CGEventType, _ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
    event.flags = []
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.post(tap: .cghidEventTap)
}

// MARK: Windows

struct Window { let id: Int, layer: Int, alpha: Double, frame: CGRect }
/// Edison's windows on screen, without its menu bar item.
func windows(_ pid: pid_t) -> [Window] {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return all.compactMap { info in
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
              let layer = info[kCGWindowLayer as String] as? Int, layer < 24 || layer > 26,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return Window(id: info[kCGWindowNumber as String] as? Int ?? 0, layer: layer,
                      alpha: info[kCGWindowAlpha as String] as? Double ?? 1, frame: frame)
    }
}
func hubWindow(_ pid: pid_t) -> Window? { windows(pid).first { $0.frame.width > 700 && $0.frame.height < 760 && $0.alpha > 0 } }

// MARK: Main thread

/// Asks Edison's main thread a trivial question over and over. A slow answer means it was busy.
final class MainThreadWatch: @unchecked Sendable {
    private let element: AXUIElement
    private var stopped = false
    private let done = DispatchSemaphore(value: 0)
    private var samples: [(start: Double, ms: Double, ok: Bool)] = []
    init(_ pid: pid_t) {
        element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 60)
        Thread.detachNewThread { [self] in
            while !stopped {
                let start = now()
                var value: AnyObject?
                let result = AXUIElementCopyAttributeValue(element, kAXHiddenAttribute as CFString, &value)
                samples.append((start, ms(start), result == .success))
                usleep(4_000)
            }
            done.signal()
        }
    }
    func stop() -> [String: Any] {
        stopped = true
        done.wait()
        let answers = samples.filter(\.ok).map(\.ms).sorted()
        guard !answers.isEmpty else { return ["samples": 0] }
        func p(_ q: Double) -> Double { answers[min(answers.count - 1, Int(Double(answers.count) * q))] }
        return ["samples": answers.count, "p50": p(0.5), "p95": p(0.95), "p99": p(0.99), "max": answers.last!,
                "over17": answers.filter { $0 > 17 }.count, "over50": answers.filter { $0 > 50 }.count,
                "over100": answers.filter { $0 > 100 }.count,
                "stalls": samples.filter { $0.ok && $0.ms > 25 }.map { [$0.start, $0.ms] },
                "firstAnswer": samples.first(where: \.ok)?.start ?? 0]
    }
}
func cpuSeconds(_ pid: pid_t) -> Double {
    var info = proc_taskinfo()
    proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(info.pti_total_user + info.pti_total_system) * Double(base.numer) / Double(base.denom) / 1e9
}

// MARK: Commands

switch args.first ?? "" {
case "launch": // launch APP [arguments…]: starts Edison and watches it for 8 s
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.arguments = Array(args.dropFirst(2))
    configuration.activates = false
    configuration.createsNewApplicationInstance = true
    let start = now()
    var pid: pid_t = 0
    let opened = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: args[1]), configuration: configuration) { app, _ in
        pid = app?.processIdentifier ?? 0
        opened.signal()
    }
    opened.wait()
    let opening = ms(start)
    guard pid > 0 else { fail("Edison didn't start") }
    let watch = MainThreadWatch(pid)
    sleep(8)
    out(["t0": start, "opened": opening, "pid": Int(pid), "main": watch.stop()])

case "hub": // hub: opens the Hub with its shortcut, then closes it
    let pid = requirePID()
    guard hubWindow(pid) == nil else { fail("the Hub is already open") }
    let watch = MainThreadWatch(pid)
    let start = press(9, hyper)
    var first = 0.0, frame = CGRect.null, settledAt = 0.0
    while now() - start < 15 {
        if let hub = hubWindow(pid) {
            if first == 0 { first = now() }
            if hub.frame != frame { frame = hub.frame; settledAt = now() } else if now() - settledAt > 0.25 { break }
        }
        usleep(2_000)
    }
    guard first > 0 else { fail("the Hub didn't open") }
    usleep(500_000)
    let main = watch.stop()
    if args.contains("shot") { sleep(1); try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-x", args.last!]).waitUntilExit() }
    if !args.contains("keep") { press(53); sleep(1) }
    out(["t0": start, "visible": ms(start, first), "settled": ms(start, settledAt), "main": main,
         "frame": "\(Int(frame.width))x\(Int(frame.height))"])

case "capture": // capture full|area: until the thumbnail is up
    let pid = requirePID()
    let watch = MainThreadWatch(pid)
    var start = 0.0
    if args[1] == "full" {
        start = press(5, hyper)
    } else {
        press(1, hyper)
        sleep(2)
        let from = CGPoint(x: 200, y: 150), to = CGPoint(x: 1000, y: 650)
        mouse(.mouseMoved, from); usleep(200_000)
        mouse(.leftMouseDown, from)
        for step in 1...10 {
            let t = Double(step) / 10
            mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            usleep(20_000)
        }
        usleep(200_000)
        start = now()
        mouse(.leftMouseUp, to)
    }
    var carrier = 0.0, thumbnail = 0.0
    while now() - start < 20, thumbnail == 0 {
        for window in windows(pid) where window.layer == 3 {
            if window.frame.width < 500 { if window.alpha >= 1 { thumbnail = now() } }
            else if window.frame.width > 1000, carrier == 0 { carrier = now() }
        }
        usleep(2_000)
    }
    let main = watch.stop()
    guard thumbnail > 0 else { press(53); fail("no thumbnail; windows \(windows(pid))") }
    out(["t0": start, "motionStarts": carrier > 0 ? ms(start, carrier) : -1, "thumbnail": ms(start, thumbnail), "main": main])

case "type": // type TEXT: into the open Hub's search, one key at a time
    let pid = requirePID()
    press(3, .maskCommand)
    usleep(600_000)
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 60)
    func field() -> String? {
        var focused: AnyObject?, value: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let focused,
              AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
    var typed = "", keys: [Double] = []
    let began = now()
    for unit in args[1].utf16 {
        typed += String(decoding: [unit], as: UTF16.self)
        let start = press(0, [], text: unit)
        while field() != typed, now() - start < 20 { usleep(1_000) }
        // One more answer after the field changed: filtering and layout in that turn are over.
        var value: AnyObject?
        usleep(2_000)
        AXUIElementCopyAttributeValue(app, kAXHiddenAttribute as CFString, &value)
        keys.append(ms(start))
        usleep(120_000)
    }
    let ended = now()
    if args.count > 2 { sleep(1); try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-x", args[2]]).waitUntilExit() }
    press(53); usleep(600_000)
    out(["t0": began, "t1": ended, "keys": keys, "field": typed])

case "scroll": // scroll SECONDS: a steady trackpad-like scroll over the open Hub
    let pid = requirePID()
    guard let hub = hubWindow(pid) else { fail("the Hub isn't open") }
    let point = CGPoint(x: hub.frame.midX, y: hub.frame.midY)
    CGWarpMouseCursorPosition(point)
    mouse(.mouseMoved, point)
    usleep(500_000)
    let watch = MainThreadWatch(pid), cpu = cpuSeconds(pid), start = now(), seconds = Double(args[1])!
    var events = 0
    while now() - start < seconds {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -60, wheel3: 0)!
        event.post(tap: .cghidEventTap)
        events += 1
        usleep(8_000)
    }
    let elapsed = now() - start
    let used = cpuSeconds(pid) - cpu
    out(["t0": start, "events": events, "cpuPercent": (used / elapsed * 1000).rounded() / 10, "main": watch.stop()])

case "arrows": // arrows COUNT: moves the selection right, one key at a time
    let pid = requirePID(), watch = MainThreadWatch(pid), cpu = cpuSeconds(pid), start = now()
    for _ in 0..<Int(args[1])! { press(124); usleep(90_000) }
    let elapsed = now() - start
    out(["t0": start, "cpuPercent": ((cpuSeconds(pid) - cpu) / elapsed * 1000).rounded() / 10, "main": watch.stop()])

case "copies": // copies COUNT: new text on the clipboard every 1.5 s
    let pid = requirePID(), watch = MainThreadWatch(pid), start = now()
    for index in 0..<Int(args[1])! {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Copy \(index) at \(now())", forType: .string)
        usleep(1_500_000)
    }
    out(["t0": start, "main": watch.stop()])

case "idle": // idle SECONDS: processor time while nothing happens
    let pid = requirePID(), cpu = cpuSeconds(pid), start = now()
    sleep(UInt32(args[1])!)
    out(["t0": start, "cpuPercent": ((cpuSeconds(pid) - cpu) / (now() - start) * 10_000).rounded() / 100])

case "key": press(CGKeyCode(args[1])!, args.count > 2 ? hyper : []); out([:])

case "images": // images FOLDER COUNT: screenshot-like PNGs and their 200-pixel previews
    let folder = URL(fileURLWithPath: args[1])
    func write(_ image: CGImage, _ name: String) {
        let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
    func draw(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        body(context)
        return context.makeImage()!
    }
    for index in 0..<Int(args[2])! {
        let image = draw(2880, 1800) { context in
            context.setFillColor(CGColor(red: 0.9 + Double(index % 10) / 100, green: 0.95, blue: 0.97, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 2880, height: 1800))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for row in 0..<50 {
                ("\(index) \(row): the quick brown fox jumps over the lazy dog, invoice \(index * row)" as NSString)
                    .draw(at: NSPoint(x: 60, y: row * 35), withAttributes: [.font: NSFont.systemFont(ofSize: 26)])
            }
        }
        write(image, "\(index).png")
        write(draw(200, 125) { $0.interpolationQuality = .high; $0.draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 125)) }, "\(index)-thumb.png")
    }
    out(["images": args[2]])

case "motion": // whether macOS asks apps to reduce motion
    out(["reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])

case "allow": // clicks Allow in macOS's screen-recording reminder, if it is up
    var clicked = 0
    for _ in 0..<4 {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let frame = all.compactMap({ info -> CGRect? in
            guard info[kCGWindowOwnerName as String] as? String == "UserNotificationCenter",
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }).first else { break }
        let point = CGPoint(x: frame.midX, y: frame.maxY - 65)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { mouse(type, point); usleep(250_000) }
        clicked += 1
        sleep(2)
    }
    out(["clicked": clicked])

default: fail("unknown command")
}
