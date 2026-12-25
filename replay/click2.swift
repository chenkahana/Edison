import AppKit
// click2 x y mode
let a = CommandLine.arguments; let p = CGPoint(x: Double(a[1])!, y: Double(a[2])!); let m = a[3]
let src = m.contains("s") ? CGEventSource(stateID: .hidSystemState) : nil
func post(_ t: CGEventType) { let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: 1); if m.contains("p") { e.setDoubleValueField(.mouseEventPressure, value: t == .leftMouseDown ? 1 : 0) }; e.post(tap: m.contains("a") ? .cgSessionEventTap : .cghidEventTap) }
CGWarpMouseCursorPosition(p); post(.mouseMoved); usleep(400000); post(.leftMouseDown); usleep(m.contains("l") ? 300000 : 120000); post(.leftMouseUp); usleep(300000)
print("cursor", NSEvent.mouseLocation)
