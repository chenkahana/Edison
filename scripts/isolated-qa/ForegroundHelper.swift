import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 110), styleMask: [.titled],
    backing: .buffered, defer: false
)
window.isReleasedWhenClosed = false
window.title = "Edison temporary QA helper"
window.contentView = NSTextField(labelWithString: "Synthetic foreground fixture")
window.center()
app.activate(ignoringOtherApps: true)
window.makeKeyAndOrderFront(nil)
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { app.terminate(nil) }
app.run()
