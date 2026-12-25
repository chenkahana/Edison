// Presses ⌘C, then reads the picture the moment the clipboard changes, as an immediate paste would. paste out.png
import AppKit
let pb = NSPasteboard.general, before = pb.changeCount, t0 = Date()
func ms() -> Int { Int(Date().timeIntervalSince(t0) * 1000) }
for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: down)!; e.flags = .maskCommand; e.post(tap: .cghidEventTap); usleep(20000) }
while pb.changeCount == before { if ms() > 20000 { print("clipboard never changed"); exit(1) }; usleep(1000) }
let changed = ms(); let data = pb.data(forType: .png)
try? data?.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("clipboard changed at", changed, "ms, picture received at", ms(), "ms,", data?.count ?? 0, "bytes")
