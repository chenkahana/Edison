import AppKit
import ApplicationServices
setvbuf(stdout, nil, _IONBF, 0)
let bid = "com.chenkahana.Edison"
func app() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bid).first }
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func s(_ e: AXUIElement, _ a: String) -> String { guard let v = attr(e, a) else { return "" }; return CFGetTypeID(v) == AXUIElementGetTypeID() ? "<el>" : "\(v)" }
func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
func acts(_ e: AXUIElement) -> [String] { var n: CFArray?; AXUIElementCopyActionNames(e, &n); return n as? [String] ?? [] }
func titleEl(_ e: AXUIElement) -> String { guard let t = attr(e, "AXTitleUIElement"), CFGetTypeID(t) == AXUIElementGetTypeID() else { return "" }; let x = t as! AXUIElement; return s(x, "AXValue") + s(x, "AXTitle") }
func line(_ e: AXUIElement) -> String {
  var o = s(e, "AXRole"); let sr = s(e, "AXSubrole"); if !sr.isEmpty { o += "/" + sr }
  for (k, a) in [("title","AXTitle"),("desc","AXDescription"),("value","AXValue"),("vdesc","AXValueDescription"),("help","AXHelp"),("sel","AXSelected"),("enabled","AXEnabled")] {
    let v = s(e, a); if v.isEmpty || (k == "sel" && v == "0") || (k == "enabled" && v == "1") { continue }; o += " \(k)=“\(v.prefix(160))”" }
  let t = titleEl(e); if !t.isEmpty { o += " labelledBy=“\(t)”" }
  return o }
func name(_ e: AXUIElement) -> String { [s(e,"AXTitle"), s(e,"AXDescription"), titleEl(e), s(e,"AXRole") == "AXStaticText" ? s(e,"AXValue") : ""].filter{!$0.isEmpty}.joined(separator: "|") }
func tree(_ e: AXUIElement, _ d: Int, _ f: (AXUIElement, Int) -> Bool) { if !f(e, d) || d > 30 { return }; for k in kids(e) { tree(k, d+1, f) } }
guard let a = app() else { print("NOAPP"); exit(2) }
let root = AXUIElementCreateApplication(a.processIdentifier)
let args = CommandLine.arguments
func windows() -> [AXUIElement] { attr(root, "AXWindows") as? [AXUIElement] ?? [] }
func find(_ role: String, _ text: String, _ scopes: [AXUIElement]) -> AXUIElement? {
  var exact: AXUIElement?, part: AXUIElement?
  for w in scopes { tree(w, 0) { e, _ in if exact == nil, role == "*" || s(e,"AXRole") == role { let n = name(e); if n == text || n.split(separator:"|").contains(Substring(text)) { exact = e } else if part == nil, n.contains(text) { part = e } }; return exact == nil } }
  return exact ?? part }
func key(_ code: CGKeyCode, _ fl: CGEventFlags) { for d in [true,false] { let ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: d)!; ev.flags = fl; ev.post(tap: .cghidEventTap); usleep(40000) } }
func flags(_ x: String) -> CGEventFlags { var f: CGEventFlags = []; if x.contains("c") { f.insert(.maskCommand) }; if x.contains("s") { f.insert(.maskShift) }; if x.contains("o") { f.insert(.maskAlternate) }; if x.contains("t") { f.insert(.maskControl) }; if x.contains("f") { f.insert(.maskSecondaryFn) }; return f }
func focused() -> AXUIElement? { guard let f = attr(root, "AXFocusedUIElement") else { return nil }; return (f as! AXUIElement) }
switch args[1] {
case "tree": for w in windows() { tree(w, 0) { e, d in print(String(repeating: "  ", count: d) + line(e)); return true } }
case "menu", "menux": // menu "Settings…"
  guard let bar = attr(root, "AXExtrasMenuBar") else { print("no extras bar"); exit(1) }
  let item = kids(bar as! AXUIElement)[0]
  if args.count < 3 { tree(item, 0) { e, d in print(String(repeating: "  ", count: d) + line(e)); return true }; exit(0) }
  var po = CGPoint.zero, sz = CGSize.zero
  AXValueGetValue(attr(item, "AXPosition") as! AXValue, .cgPoint, &po); AXValueGetValue(attr(item, "AXSize") as! AXValue, .cgSize, &sz)
  let pt = CGPoint(x: po.x + sz.width/2, y: po.y + sz.height/2)
  for t in [CGEventType.rightMouseDown, .rightMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: pt, mouseButton: .right)!.post(tap: .cghidEventTap); usleep(80000) }
  usleep(900000)
  guard let m = find("AXMenuItem", args[2], [item, root]) else { tree(root, 0) { e, d in if d < 5 { print(String(repeating: "  ", count: d) + line(e)) }; return true }; print("menu item missing"); exit(1) }
  if args[1] == "menux" { let r = AXUIElementPerformAction(m, "AXPress" as CFString).rawValue; usleep(1500000); AXUIElementSetAttributeValue(root, "AXFrontmost" as CFString, true as CFBoolean); print("menux", r); exit(0) }
  AXValueGetValue(attr(m, "AXPosition") as! AXValue, .cgPoint, &po); AXValueGetValue(attr(m, "AXSize") as! AXValue, .cgSize, &sz)
  let mp = CGPoint(x: po.x + sz.width/2, y: po.y + sz.height/2)
  for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { let ev = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: mp, mouseButton: .left)!; ev.setIntegerValueField(.mouseEventClickState, value: 1); ev.post(tap: .cghidEventTap); usleep(120000) }
  usleep(700000); AXUIElementSetAttributeValue(root, "AXFrontmost" as CFString, true as CFBoolean); print("menu clicked", sz.width > 0)
case "press", "showmenu":
  guard let e = find(args[2], args[3], windows()) else { print("NOT FOUND \(args[2]) \(args[3])"); exit(1) }
  let act = args[1] == "press" ? "AXPress" : "AXShowMenu"
  print("\(act) \(line(e)) ->", AXUIElementPerformAction(e, act as CFString).rawValue)
case "click": // real mouse click on an element
  var hit = find(args[2], args[3], windows()); if args[3].isEmpty { for w in windows() { tree(w, 0) { x, _ in if hit == nil, s(x,"AXRole") == args[2] { hit = x }; return hit == nil } } }; guard let e = hit else { print("NOT FOUND \(args[3])"); exit(1) }
  var po = CGPoint.zero, sz = CGSize.zero
  AXValueGetValue(attr(e, "AXPosition") as! AXValue, .cgPoint, &po); AXValueGetValue(attr(e, "AXSize") as! AXValue, .cgSize, &sz)
  let pt = CGPoint(x: po.x + sz.width/2, y: po.y + sz.height/2)
  for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { let ev = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: pt, mouseButton: .left)!; ev.setIntegerValueField(.mouseEventClickState, value: 1); ev.post(tap: .cghidEventTap); usleep(100000) }
  print("clicked", args[3])
case "row": // select the outline row holding a text
  guard var e = find("AXStaticText", args[2], windows()) else { print("NOT FOUND"); exit(1) }
  while s(e, "AXRole") != "AXRow", let p = attr(e, "AXParent") { e = p as! AXUIElement; if s(e, "AXRole") == "AXApplication" { break } }
  print("select", s(e, "AXRole"), AXUIElementSetAttributeValue(e, "AXSelected" as CFString, true as CFBoolean).rawValue)
case "type":
  for ch in args[2].utf16 { for d in [true,false] { let ev = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: d)!; var c = ch; ev.flags = []; ev.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c); ev.post(tap: .cghidEventTap); usleep(25000) } }
case "sel": if let f = focused() { print("text “\(s(f, "AXValue"))” selected “\(s(f, "AXSelectedText"))”") } else { print("no focus") }
case "title": print(windows().map { s($0, "AXTitle") })
case "get": guard let e = find(args[2], args[3], windows()) else { print("NOT FOUND"); exit(1) }; print(line(e))
case "focus": print(focused().map(line) ?? "none")
case "key": key(CGKeyCode(args[2])!, args.count > 3 ? flags(args[3]) : [])
case "tabs": // tab N times and list focus
  let n = Int(args[2])!; let f = args.count > 3 ? flags(args[3]) : []
  for i in 0..<n { key(48, f); usleep(250000); print(i+1, focused().map(line) ?? "none") }
case "wins":
  for w in windows() { print(line(w), s(w,"AXPosition"), s(w,"AXSize"), "main", s(w,"AXMain"), "modal", s(w,"AXModal")) }
  for i in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]] where (i["kCGWindowOwnerPID"] as? Int32) == a.processIdentifier { print("win", i["kCGWindowNumber"]!, "layer", i["kCGWindowLayer"]!, i["kCGWindowName"] ?? "", i["kCGWindowBounds"]!) }
case "close": for w in windows() { if let b = attr(w, "AXCloseButton") { print("close", AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString).rawValue) } }
case "pb": let p = NSPasteboard.general; print("change", p.changeCount, "types", (p.types ?? []).map(\.rawValue)); 
default: print("?") }
