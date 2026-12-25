// Clicks Allow in macOS's monthly screen-recording reminder, if it is up. Prints what it saw.
import AppKit
func prompt() -> CGRect? {
  let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in all {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    guard let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) else { continue }
    if (240...300).contains(r.width), (300...420).contains(r.height), owner != "Edison - Clipboard Manager", owner != "Dock" { print("prompt from", owner, r); return r }
  }
  return nil
}
for _ in 0..<4 {
  guard let r = prompt() else { print("no prompt"); exit(0) }
  let p = CGPoint(x: r.midX, y: r.maxY - 65)
  for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(250000) }
  sleep(2)
}
print(prompt() == nil ? "allowed" : "STILL UP"); exit(prompt() == nil ? 0 : 1)
