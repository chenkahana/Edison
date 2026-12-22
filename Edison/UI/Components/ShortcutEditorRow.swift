import AppKit
import Carbon
import SwiftUI

struct ShortcutEditorRow: View {
    let action: ShortcutAction
    @Binding var shortcut: Shortcut?
    var validationIssues: [ShortcutValidationIssue]
    var failedRegistration: Bool

    var body: some View {
        let standard = ShortcutSet.defaultShortcut(for: action)
        let messages = (failedRegistration ? ["macOS couldn't register this. Another app may be using it."] : [])
            + validationIssues.map(\.message)
        HStack(spacing: HubTheme.Space.x2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                ForEach(messages, id: \.self) { message in
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let standard, standard != shortcut {
                RowButton(symbol: "arrow.uturn.backward", label: "Restore default for \(action.title)") { shortcut = standard }
            }
            if shortcut != nil {
                RowButton(symbol: "xmark", label: "Clear \(action.title)") { shortcut = nil }
            }
            KeyRecorderView(shortcut: $shortcut, actionTitle: action.title, hasIssue: !messages.isEmpty)
                .frame(width: 132, height: 26)
        }
    }
}

private struct RowButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct KeyRecorderView: NSViewRepresentable {
    @Binding var shortcut: Shortcut?
    let actionTitle: String
    let hasIssue: Bool

    func makeCoordinator() -> Coordinator { Coordinator(shortcut: $shortcut) }

    func makeNSView(context: Context) -> KeyRecorderField {
        let field = KeyRecorderField()
        field.setAccessibilityElement(true)
        field.setAccessibilityRole(.button)
        field.setAccessibilityLabel("Record shortcut for \(actionTitle)")
        field.coordinator = context.coordinator
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ field: KeyRecorderField, context: Context) {
        field.displayShortcut = shortcut
        field.hasIssue = hasIssue
        field.needsDisplay = true
    }

    final class Coordinator: NSObject {
        var shortcutBinding: Binding<Shortcut?>
        weak var field: KeyRecorderField?

        init(shortcut: Binding<Shortcut?>) {
            self.shortcutBinding = shortcut
        }

        func commit(_ shortcut: Shortcut?) {
            shortcutBinding.wrappedValue = shortcut
        }
    }
}

final class KeyRecorderField: NSView {
    fileprivate weak var coordinator: KeyRecorderView.Coordinator?
    var displayShortcut: Shortcut?
    var hasIssue = false
    private(set) var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            // A registered hotkey never reaches the recorder; it would run its action instead of showing a conflict.
            if isRecording { HotKeyCenter.shared.suspend() } else { HotKeyCenter.shared.resume() }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }
    private var monitor: Any?

    // Automatic or restored window focus must not arm the recorder (#127).
    private var explicitlyActivating = false
    // With Full Keyboard Access, Tab reaches it like any button, and Space or Return starts recording.
    override var acceptsFirstResponder: Bool { explicitlyActivating || NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 { _ = activateRecorder() } else { super.keyDown(with: event) }
    }

    override func accessibilityValue() -> Any? {
        isRecording ? "Type a shortcut" : displayShortcut.map(shortcutDescription) ?? "Not set"
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopRecording()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self, selector: #selector(finishRecording), name: NSWindow.didResignKeyNotification, object: newWindow
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.14) : .quaternarySystemFill).setFill()
        shape.fill()
        (isRecording ? NSColor.controlAccentColor : hasIssue ? .systemOrange : .separatorColor).setStroke()
        shape.lineWidth = isRecording || hasIssue ? 1.5 : 1
        shape.stroke()

        let label: String
        if isRecording {
            label = "Type Shortcut…"
        } else if let displayShortcut {
            label = shortcutDescription(displayShortcut)
        } else {
            label = "Record Shortcut"
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = .leftToRight
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: isRecording || displayShortcut == nil ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let size = str.size()
        str.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        _ = activateRecorder()
    }

    override func accessibilityPerformPress() -> Bool {
        activateRecorder()
    }

    override func becomeFirstResponder() -> Bool {
        acceptsFirstResponder && super.becomeFirstResponder()
    }

    private func activateRecorder() -> Bool {
        guard let window else { return false }
        explicitlyActivating = true
        defer { explicitlyActivating = false }
        guard window.makeFirstResponder(self), window.firstResponder === self else { return false }
        isRecording = true
        installMonitor()
        return true
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return true
    }

    private func stopRecording() {
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Keeps the focus for someone using the keyboard, so Tab goes on from this row.
    @objc private func finishRecording() {
        guard isRecording else { return }
        if acceptsFirstResponder { stopRecording() } else { window?.makeFirstResponder(nil) }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            return self.record(event)
        }
    }

    /// Returns the event when the recorder doesn't use it.
    func record(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        finishRecording()
        switch event.keyCode {
        case 48 where mods.isDisjoint(with: [.command, .option, .control]):
            return event // Tab and Shift-Tab move on.
        case 53:
            return nil
        case 51:
            set(nil)
        default:
            set(Shortcut(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers(from: mods)))
        }
        return nil
    }

    private func set(_ shortcut: Shortcut?) {
        displayShortcut = shortcut
        needsDisplay = true
        coordinator?.commit(shortcut)
    }

    fileprivate func shortcutDescription(_ shortcut: Shortcut) -> String {
        var parts: [String] = []
        if shortcut.modifiers & UInt32(controlKey) != 0 { parts.append("\u{2303}") }
        if shortcut.modifiers & UInt32(optionKey) != 0 { parts.append("\u{2325}") }
        if shortcut.modifiers & UInt32(shiftKey) != 0 { parts.append("\u{21E7}") }
        if shortcut.modifiers & UInt32(cmdKey) != 0 { parts.append("\u{2318}") }
        parts.append(keyName(for: UInt16(shortcut.keyCode)))
        return parts.joined()
    }

    private func keyName(for keyCode: UInt16) -> String {
        let special: [UInt16: String] = [
            36: "\u{21A9}", 48: "\u{21E5}", 49: "Space", 51: "\u{232B}", 53: "\u{238B}",
            123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
            115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
            101: "F9", 103: "F11", 109: "F10", 111: "F12",
            122: "F1", 120: "F2", 118: "F4"
        ]
        if let name = special[keyCode] { return name }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        // Like Mac menus, show the key from an ASCII-capable layout, not the current input source, so a
        // Hebrew/Arabic/Russian layout does not put a non-Latin letter (and RTL order) into the label.
        guard let kb = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutData = TISGetInputSourceProperty(kb, kTISPropertyUnicodeKeyLayoutData) else {
            return "?"
        }
        let layout = unsafeBitCast(layoutData, to: CFData.self)
        let layoutPtr = unsafeBitCast(CFDataGetBytePtr(layout), to: UnsafePointer<UCKeyboardLayout>.self)
        UCKeyTranslate(layoutPtr, keyCode, UInt16(kUCKeyActionDisplay), 0,
                       UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                       &deadKeyState, 4, &length, &chars)
        let result = String(utf16CodeUnits: chars, count: length).uppercased()
        return result.isEmpty ? "?" : result
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        return mods
    }
}
