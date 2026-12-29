import AppKit
import Quartz
import SwiftUI

// MARK: - ContentSizeReader

struct ContentSizeReader: View {
    @Binding var width: CGFloat
    @Binding var height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear {
                    width = proxy.size.width
                    height = proxy.size.height
                }
                .onChange(of: proxy.size) { _, newValue in
                    width = newValue.width
                    height = newValue.height
                }
        }
    }
}

// MARK: - HubItemIconView

struct HubItemIconView: View {
    let icon: HubItemIcon
    let tint: Color
    let size: CGFloat

    var body: some View {
        Group {
            switch icon {
            case let .system(name):
                Image(systemName: name)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(tint)
            case let .app(image):
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size + 3, height: size + 3)
                    .clipShape(RoundedRectangle(cornerRadius: max(3, size * 0.3), style: .continuous))
            }
        }
    }
}

// MARK: - ClipboardSourceApplicationIconProvider

enum ClipboardSourceApplicationIconProvider {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for sourceApplication: ClipboardSourceApplication?) -> NSImage? {
        guard let bundleIdentifier = sourceApplication?.bundleIdentifier else {
            return nil
        }

        let key = bundleIdentifier as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }

        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

// MARK: - HubClipboardTextView
// Used by both HubShelfCardView and HubListRowView (W3.2).

/// The Hub's active free-text search terms (HistorySearchQuery.terms), read by card text views to
/// highlight matches. An environment key rather than an init parameter so the layout views between
/// HubView and the cards (HubShelfView, HubListView, the grid's ForEach) don't all need to thread
/// it through.
private struct HubSearchTermsKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

extension EnvironmentValues {
    var hubSearchTerms: [String] {
        get { self[HubSearchTermsKey.self] }
        set { self[HubSearchTermsKey.self] = newValue }
    }
}

struct HubClipboardTextView: View {
    let fontSize: CGFloat
    let fontWeight: Font.Weight
    let lineLimit: Int?

    @Environment(\.hubSearchTerms) private var searchTerms

    private let content: String

    init(text: String, fontSize: CGFloat, fontWeight: Font.Weight, lineLimit: Int?) {
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.lineLimit = lineLimit
        self.content = HubStructuredTextFormatter.content(for: text)
    }

    var body: some View {
        Group {
            if searchTerms.isEmpty {
                Text(content)
            } else {
                Text(Self.highlighted(content, matching: searchTerms))
            }
        }
        .font(.system(size: fontSize, weight: fontWeight))
        .foregroundStyle(HubTheme.textPrimary)
        .multilineTextAlignment(.leading)
        .lineLimit(lineLimit)
    }

    /// Backgrounds every occurrence of each term, ignoring case and accents as search does; overlapping matches just
    /// re-highlight the same text, which is harmless.
    static func highlighted(_ text: String, matching terms: [String]) -> AttributedString {
        var attributed = AttributedString(text)
        for term in terms where !term.isEmpty {
            var searchRange = attributed.startIndex..<attributed.endIndex
            while let range = attributed[searchRange].range(
                of: term,
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            ) {
                attributed[range].backgroundColor = HubTheme.accentBrand.opacity(0.32)
                searchRange = range.upperBound..<attributed.endIndex
            }
        }
        return attributed
    }
}

// MARK: - HubAccessibilityBanner

/// Shown in the Hub while Edison lacks Accessibility access, before you pick an item rather than
/// after: Return still copies the item, but only Accessibility lets Edison press ⌘V for you.
struct HubAccessibilityBanner: View {
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HubBanner(
            icon: "hand.raised.fill",
            text: "Return copies the item, but Edison can't paste it for you without Accessibility access.",
            buttonTitle: "Open Accessibility Settings",
            action: onOpenSettings,
            onDismiss: onDismiss
        )
    }
}

struct HubHistoryProblemBanner: View {
    let problem: HistoryLoadProblem
    let onDismiss: () -> Void

    var body: some View {
        HubBanner(
            icon: "exclamationmark.triangle.fill",
            text: text,
            buttonTitle: problem.backupURL == nil ? nil : "Show Backup",
            action: { problem.backupURL.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } },
            onDismiss: onDismiss
        )
    }

    private var text: String {
        guard problem.backupURL != nil else {
            return "Your history couldn't be read or backed up. To protect it, Edison isn't saving new items."
        }
        return problem.keptSome
            ? "Some of your history couldn't be read. Edison kept the rest, and a backup of the original for 30 days."
            : "Your history couldn't be read. Edison started a new one and kept the original for 30 days."
    }
}

/// A message across the top of the Hub, with an optional button.
private struct HubBanner: View {
    let icon: String
    let text: String
    var buttonTitle: String?
    var action: () -> Void = {}
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: HubTheme.Space.x3) {
            Image(systemName: icon)
                .font(HubTheme.TypeRamp.size14Medium)
                .foregroundStyle(HubTheme.accentBrand)
                .accessibilityHidden(true)
            Text(text)
                .font(HubTheme.TypeRamp.size12Medium)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if let buttonTitle {
                Button(buttonTitle, action: action)
                    .font(HubTheme.TypeRamp.size12Semibold)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(HubTheme.TypeRamp.size11Bold)
                    .foregroundStyle(HubTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Hide")
            .accessibilityLabel("Hide")
        }
        .padding(.horizontal, HubTheme.Space.x4)
        .padding(.vertical, HubTheme.Space.x2)
        .background(
            Capsule(style: .continuous)
                .fill(HubTheme.accentBrand.opacity(0.14))
        )
        .accessibilityElement(children: .contain)
    }
}

// MARK: - HubToastView

struct HubToastView: View {
    let title: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: HubTheme.Space.x3) {
            Text(title)
                .font(HubTheme.TypeRamp.size12Medium)
                .foregroundStyle(HubTheme.textPrimary)
            Button(buttonTitle, action: action)
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.accentBrand)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, HubTheme.Space.x5)
        .padding(.vertical, HubTheme.Space.x3)
        .background(
            Capsule(style: .continuous)
                .fill(HubTheme.cardFill)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(HubTheme.glassStroke, lineWidth: 1)
        )
    }
}

// MARK: - HubMessageBanner

/// A dismissible banner for a capture error or background alert, with actions specific to what went
/// wrong (so "Screen Recording" only appears when that is actually the problem). Used both inside the
/// Hub and, via `MessageHUD`, as a floating panel when the Hub is closed.
struct HubMessageBanner: View {
    struct Action {
        let title: String
        let handler: () -> Void
    }

    static let maxWidth: CGFloat = 420

    let message: String
    var actions: [Action] = []
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: HubTheme.Space.x3) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(HubTheme.TypeRamp.size12Regular)
            Text(message)
                .font(HubTheme.TypeRamp.size12Medium)
                .foregroundStyle(HubTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: HubTheme.Space.x3)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.title) {
                    action.handler()
                    dismiss()
                }
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.accentBrand)
                .buttonStyle(.plain)
                .fixedSize()
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(HubTheme.TypeRamp.size10Semibold)
                    .foregroundStyle(HubTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, HubTheme.Space.x5)
        .padding(.vertical, HubTheme.Space.x3)
        .frame(maxWidth: Self.maxWidth)
        .background(
            Capsule(style: .continuous)
                .fill(HubTheme.cardFill)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        )
        // Over other apps' windows the card color alone is see-through.
        .background(.thickMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(HubTheme.glassStroke, lineWidth: 1)
        )
    }
}

// MARK: - HubItemActionMenu

struct HubItemActionMenu: View {
    let item: ClipboardItem
    let collections: [ItemCollection]
    let isInCollection: (UUID) -> Bool
    let onPaste: () -> Void
    let onPasteAsPlainText: () -> Void
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleCollectionMembership: (UUID) -> Void
    let onExport: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void
    var onEditImage: (() -> Void)?
    var onOpen: (() -> Void)?

    var body: some View {
        Button("Paste", action: onPaste)
        if case .text = item.payload {
            Button("Paste as Plain Text", action: onPasteAsPlainText)
                .keyboardShortcut(.return, modifiers: [.shift])
                .accessibilityLabel("Paste as Plain Text")
        }
        Button("Copy", action: onCopy)
        if case .image = item.payload, let onEditImage {
            Divider()
            Button("Annotate Image…", action: onEditImage)
                .keyboardShortcut("e", modifiers: [.command])
        }
        if let url = item.barcodeURL {
            Button("Open QR Code Link") { NSWorkspace.shared.open(url) }
        }
        if item.contentKind == .link, let onOpen {
            Button("Open Link", action: onOpen)
                .keyboardShortcut("o", modifiers: [.command])
        } else if item.isFilePayload, let onOpen {
            Button("Show in Finder", action: onOpen)
                .keyboardShortcut("o", modifiers: [.command])
        }
        Divider()
        Button(item.isFavorite ? "Remove Favorite" : "Add Favorite", action: onToggleFavorite)
        if !collections.isEmpty {
            Menu("Collections") {
                ForEach(Array(collections.enumerated()), id: \.element.id) { index, collection in
                    collectionMenuButton(collection: collection, index: index)
                }
            }
        }
        Divider()
        if item.otherFileURLs == nil {
            Button("Export…", action: onExport)
        }
        Button("Share…", action: onShare)
        Divider()
        Button(role: .destructive, action: onDelete) {
            Label("Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func collectionMenuButton(collection: ItemCollection, index: Int) -> some View {
        let button = Button {
            onToggleCollectionMembership(collection.id)
        } label: {
            Label(
                collection.name,
                systemImage: isInCollection(collection.id) ? "checkmark.circle.fill" : "circle"
            )
        }
        if index < 9, let key = "\(index + 1)".first {
            button.keyboardShortcut(KeyEquivalent(key), modifiers: [.command, .option])
        } else {
            button
        }
    }
}

// MARK: - HubKeyInterception

struct HubKeyEventContext: Equatable {
    let keyCode: UInt16
    let modifierFlags: NSEvent.ModifierFlags
    let characters: String?
    let charactersIgnoringModifiers: String?
    let isEditingText: Bool
    let hasMarkedText: Bool
    let isSearchFieldFocused: Bool
    let isCardFocused: Bool
    let isControlFocused: Bool

    init(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags = [],
        characters: String? = nil,
        charactersIgnoringModifiers: String? = nil,
        isEditingText: Bool = false,
        hasMarkedText: Bool = false,
        isSearchFieldFocused: Bool = false,
        isCardFocused: Bool = false,
        isControlFocused: Bool = false
    ) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.isEditingText = isEditingText
        self.hasMarkedText = hasMarkedText
        self.isSearchFieldFocused = isSearchFieldFocused
        self.isCardFocused = isCardFocused
        self.isControlFocused = isControlFocused
    }
}

enum HubKeyAction: Equatable {
    case passToSystem
    case confirm(ClipboardWriteMode)
    case cancel
    case focusSearch
    case quickPaste(Int)
    case toggleCollectionAtIndex(Int)
    case cycleCollection(Int)
    case newCollection
    case editItem
    case openItem
    case undo
    case deleteItem
    case quickLook
    case deleteSearchCharacter
    case move(MoveCommandDirection)
    case typeSearch(String)
    case beginSearchComposition
}

enum HubKeyInterception {
    private static let quickPasteKeyCodes: [UInt16: Int] = [
        18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8
    ]
    private static let reservedKeyCodes: Set<UInt16> = [36, 48, 49, 51, 53, 76, 117, 123, 124, 125, 126]

    static func shouldInterceptSearchFieldKey(hasMarkedText: Bool) -> Bool {
        !hasMarkedText
    }

    /// The letter to match a shortcut against. Hebrew, Russian and similar layouts type Latin letters only while ⌘ is
    /// held, and `charactersIgnoringModifiers` leaves ⌘ out.
    static func shortcutCharacters(
        modifierFlags: NSEvent.ModifierFlags,
        characters: String?,
        charactersIgnoringModifiers: String?
    ) -> String? {
        guard modifierFlags.contains(.command), !modifierFlags.contains(.control),
              let characters, !characters.isEmpty else { return charactersIgnoringModifiers }
        return characters
    }

    static func route(_ context: HubKeyEventContext) -> HubKeyAction {
        if context.hasMarkedText {
            return .passToSystem
        }

        let modifiers = context.modifierFlags.intersection([.command, .option, .control, .shift, .function])

        if context.keyCode == 48 {
            return .passToSystem
        }

        // Collection shortcuts (PLAN: collections, P25). They reuse HubWindowAccessor's matchers so the
        // router and the collection tests agree: Opt+Cmd+1-9 toggles the selected item in that
        // collection, Cmd+[ and Cmd+] cycle collections, Cmd+Shift+N starts a new one.
        if let idx = HubWindowAccessor.collectionAssignmentIndex(
            keyCode: context.keyCode,
            modifierFlags: context.modifierFlags
        ) {
            return .toggleCollectionAtIndex(idx)
        }
        if let delta = HubWindowAccessor.collectionCycleDelta(
            charactersIgnoringModifiers: context.charactersIgnoringModifiers,
            modifierFlags: context.modifierFlags
        ) {
            return .cycleCollection(delta)
        }
        if HubWindowAccessor.isNewCollectionShortcut(
            charactersIgnoringModifiers: context.charactersIgnoringModifiers,
            modifierFlags: context.modifierFlags
        ) {
            return .newCollection
        }

        if modifiers == [.command] {
            if context.charactersIgnoringModifiers?.lowercased() == "f" {
                return .focusSearch
            }
            if let idx = quickPasteKeyCodes[context.keyCode] {
                return .quickPaste(idx)
            }
            if !context.isEditingText {
                if context.keyCode == 51 {
                    return .deleteItem
                }
                switch context.charactersIgnoringModifiers?.lowercased() {
                case "e": return .editItem
                case "o": return .openItem
                case "z": return .undo
                default: break
                }
            }
            return .passToSystem
        }

        if modifiers.contains(.command) || modifiers.contains(.control) {
            return .passToSystem
        }

        if context.isEditingText {
            return .passToSystem
        }

        if context.isControlFocused {
            return (context.keyCode == 53 && modifiers.isEmpty) ? .cancel : .passToSystem
        }

        if let mode = HubWindowAccessor.confirmMode(
            keyCode: context.keyCode,
            modifierFlags: context.modifierFlags
        ) {
            return .confirm(mode)
        }

        if context.keyCode == 49 && modifiers.isEmpty {
            if context.isCardFocused {
                return .confirm(.sourceFormatting)
            }
            if context.isSearchFieldFocused {
                return .typeSearch(" ")
            }
            return .quickLook
        }

        if context.keyCode == 53 && modifiers.isEmpty {
            return .cancel
        }

        let nonFunctionModifiers = modifiers.subtracting(.function)
        if nonFunctionModifiers.isEmpty {
            switch context.keyCode {
            case 51 where modifiers.isEmpty, 117:
                return .deleteSearchCharacter
            case 123: return .move(.left)
            case 124: return .move(.right)
            case 125: return .move(.down)
            case 126: return .move(.up)
            default: break
            }
        }

        if let text = printableSearchText(
            characters: context.characters,
            modifierFlags: context.modifierFlags
        ) {
            return .typeSearch(text)
        }

        if isDeadKeyComposition(
            keyCode: context.keyCode,
            characters: context.characters,
            charactersIgnoringModifiers: context.charactersIgnoringModifiers,
            modifierFlags: context.modifierFlags
        ) {
            return .beginSearchComposition
        }

        return .passToSystem
    }

    static func printableSearchText(
        characters: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> String? {
        let modifiers = modifierFlags.intersection([.command, .option, .control, .shift, .function])
        guard modifiers.subtracting([.shift, .option]).isEmpty else { return nil }
        guard let characters, !characters.isEmpty else { return nil }
        guard isPrintableNonWhitespace(characters) else { return nil }
        return characters
    }

    private static func isDeadKeyComposition(
        keyCode: UInt16,
        characters: String?,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        guard !reservedKeyCodes.contains(keyCode) else { return false }
        let modifiers = modifierFlags.intersection([.command, .option, .control, .shift, .function])
        guard modifiers.subtracting([.shift, .option]).isEmpty else { return false }
        guard characters?.isEmpty == true,
              let base = charactersIgnoringModifiers,
              !base.isEmpty else { return false }
        return isPrintableNonWhitespace(base)
    }

    private static func isPrintableNonWhitespace(_ text: String) -> Bool {
        guard text.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)) == nil else {
            return false
        }
        return !text.unicodeScalars.contains { (0xF700...0xF8FF).contains($0.value) }
    }

    @MainActor
    static func isTextInputResponder(_ responder: NSResponder?) -> Bool {
        responder is NSTextView || responder is NSText
    }

    @MainActor
    static func hasActiveMarkedText(in window: NSWindow?) -> Bool {
        hasMarkedText(responder: window?.firstResponder)
    }

    @MainActor
    static func hasMarkedText(responder: NSResponder?) -> Bool {
        (responder as? any NSTextInputClient)?.hasMarkedText() ?? false
    }

    @MainActor
    static func isControlResponder(_ responder: NSResponder?, excluding readerView: NSView?) -> Bool {
        guard let responder, responder !== readerView, !isTextInputResponder(responder) else {
            return false
        }
        return responder is NSControl
    }

    @MainActor
    static func moveTextCaretToEnd(in window: NSWindow?) {
        guard let textView = window?.firstResponder as? NSTextView else { return }
        let end = (textView.string as NSString).length
        textView.selectedRange = NSRange(location: end, length: 0)
    }
}

// MARK: - HubWindowAccessor

struct HubWindowAccessor: NSViewRepresentable {
    let focusedField: HubFocusTarget?
    let onResolveWindow: (NSWindow?) -> Void
    let onMoveCommand: (MoveCommandDirection) -> Void
    let onConfirmSelection: () -> Void
    let onConfirmPlainTextSelection: () -> Void
    let onDismiss: () -> Void
    let onCancel: () -> Void
    let onFocusSearch: () -> Void
    let onTypeSearch: (String) -> Void
    let onBeginSearchComposition: () -> Void
    let onDeleteSearchCharacter: () -> Void
    let onDeleteItem: () -> Void
    let onQuickLook: () -> Void
    let onQuickPaste: (Int) -> Void
    let onToggleCollectionAtIndex: (Int) -> Void
    let onCycleCollection: (Int) -> Void
    let onNewCollection: () -> Void
    let onEditItem: () -> Void
    let onOpenItem: () -> Void
    let onUndo: () -> Void
    let onCommandHeldChanged: (Bool) -> Void

    private static let digitKeyCodes: [UInt16: Int] = [
        18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8
    ]

    static func confirmMode(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> ClipboardWriteMode? {
        guard keyCode == 36 || keyCode == 76 else { return nil }
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.numericPad, .capsLock])
        if modifiers == [.shift] { return .plainText }
        if modifiers.isEmpty { return .sourceFormatting }
        return nil
    }

    static func collectionAssignmentIndex(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Int? {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers == [.command, .option] else { return nil }
        return digitKeyCodes[keyCode]
    }

    static func collectionCycleDelta(
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Int? {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers == [.command] else { return nil }
        switch charactersIgnoringModifiers {
        case "[": return -1
        case "]": return 1
        default: return nil
        }
    }

    static func isNewCollectionShortcut(
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        return modifiers == [.command, .shift]
            && charactersIgnoringModifiers?.lowercased() == "n"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> HubWindowReaderView {
        let view = HubWindowReaderView()
        view.onResolveWindow = onResolveWindow
        view.onAttachWindow = { [weak coordinator = context.coordinator] hostView, window in
            coordinator?.attach(view: hostView, to: window)
        }
        return view
    }

    func updateNSView(_ nsView: HubWindowReaderView, context: Context) {
        context.coordinator.parent = self
        nsView.onResolveWindow = onResolveWindow
        nsView.resolveWindow()
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var parent: HubWindowAccessor
        private weak var window: NSWindow?
        private weak var readerView: HubWindowReaderView?
        nonisolated(unsafe) private var eventMonitor: Any?

        init(parent: HubWindowAccessor) {
            self.parent = parent
        }

        deinit {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }
        }

        func attach(view: HubWindowReaderView, to window: NSWindow?) {
            guard self.window !== window || self.readerView !== view else {
                parent.onResolveWindow(window)
                return
            }

            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
            self.window?.delegate = nil
            self.readerView = view
            // Without this, a window built before it is first shown gives search the keyboard on every opening.
            window?.initialFirstResponder = view
            self.window = window
            self.window?.delegate = self
            parent.onResolveWindow(window)
            if window != nil {
                installEventMonitor()
                focusKeyboardHostIfNeeded()
            }
        }

        private func installEventMonitor() {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self,
                      let window = self.window,
                      window.isKeyWindow,
                      event.window === window,
                      window.attachedSheet == nil else {
                    return event
                }
                if event.type == .flagsChanged {
                    self.handleFlagsChanged(event)
                    return event
                }
                return self.handleKeyDown(event) ? nil : event
            }
        }

        func windowDidBecomeKey(_ notification: Notification) {
            focusKeyboardHostIfNeeded()
        }

        func windowDidResignKey(_ notification: Notification) {
            parent.onCommandHeldChanged(false)
            guard let window,
                  window.attachedSheet == nil,
                  window.childWindows?.isEmpty ?? true,
                  // Quick Look is a separate panel, not a sheet or child window of the Hub, so it
                  // becoming key used to read as "focus left Edison" and closed the Hub under it.
                  !(NSApp.keyWindow is QLPreviewPanel) else { return }
            parent.onDismiss()
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard sender.attachedSheet == nil,
                  sender.childWindows?.isEmpty ?? true else { return false }
            parent.onDismiss()
            return false
        }

        private func focusKeyboardHostIfNeeded() {
            guard let window, let readerView else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self, window.isKeyWindow else { return }
                guard self.parent.focusedField == nil,
                      !HubKeyInterception.isTextInputResponder(window.firstResponder) else { return }
                window.makeFirstResponder(readerView)
            }
        }

        func handleFlagsChanged(_ event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            parent.onCommandHeldChanged(modifiers == [.command])
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            guard let window,
                  event.window == window || window.isKeyWindow else { return false }

            let firstResponder = window.firstResponder
            let isEditingText = HubKeyInterception.isTextInputResponder(firstResponder)
            let hasMarkedText = HubKeyInterception.hasMarkedText(responder: firstResponder)
            let isSearchFieldFocused = parent.focusedField == .search
            let isCardFocused: Bool
            if case .card = parent.focusedField {
                isCardFocused = true
            } else {
                isCardFocused = false
            }
            let isControlFocused = !isEditingText && !isCardFocused
                && HubKeyInterception.isControlResponder(firstResponder, excluding: readerView)

            let context = HubKeyEventContext(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags,
                characters: event.characters,
                charactersIgnoringModifiers: HubKeyInterception.shortcutCharacters(
                    modifierFlags: event.modifierFlags,
                    characters: event.characters,
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers
                ),
                isEditingText: isEditingText,
                hasMarkedText: hasMarkedText,
                isSearchFieldFocused: isSearchFieldFocused,
                isCardFocused: isCardFocused,
                isControlFocused: isControlFocused
            )

            switch HubKeyInterception.route(context) {
            case .passToSystem:
                return false
            case .confirm(.sourceFormatting):
                parent.onConfirmSelection()
            case .confirm(.plainText):
                parent.onConfirmPlainTextSelection()
            case .cancel:
                parent.onCancel()
            case .focusSearch:
                parent.onFocusSearch()
            case let .quickPaste(idx):
                parent.onQuickPaste(idx)
            case let .toggleCollectionAtIndex(idx):
                parent.onToggleCollectionAtIndex(idx)
            case let .cycleCollection(delta):
                parent.onCycleCollection(delta)
            case .newCollection:
                parent.onNewCollection()
            case .editItem:
                parent.onEditItem()
            case .openItem:
                parent.onOpenItem()
            case .undo:
                parent.onUndo()
            case .deleteItem:
                parent.onDeleteItem()
            case .quickLook:
                parent.onQuickLook()
            case .deleteSearchCharacter:
                parent.onDeleteSearchCharacter()
            case let .move(direction):
                parent.onMoveCommand(direction)
            case let .typeSearch(text):
                parent.onTypeSearch(text)
                // Place caret at end so AppKit's select-on-focus doesn't overwrite the typed character.
                DispatchQueue.main.async { [weak window] in
                    HubKeyInterception.moveTextCaretToEnd(in: window)
                }
            case .beginSearchComposition:
                parent.onBeginSearchComposition()
                DispatchQueue.main.async { [weak window] in
                    guard let textView = window?.firstResponder as? NSTextView else { return }
                    HubKeyInterception.moveTextCaretToEnd(in: window)
                    textView.interpretKeyEvents([event])
                }
            }
            return true
        }
    }

    final class HubWindowReaderView: NSView {
        var onResolveWindow: (NSWindow?) -> Void = { _ in }
        var onAttachWindow: (HubWindowReaderView, NSWindow?) -> Void = { _, _ in }

        override var acceptsFirstResponder: Bool { true }
        // Exclude from Tab key-view loop so Full Keyboard Access moves straight to visible controls and cards.
        override var canBecomeKeyView: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolveWindow()
        }

        func resolveWindow() {
            let window = self.window
            onAttachWindow(self, window)
            onResolveWindow(window)
        }
    }
}

// MARK: - QuickLookBridge

/// Previews the whole visible history, like Finder: ←/→ in the panel move `currentPreviewItemIndex`,
/// which this mirrors back into the Hub's selection, and selecting a different card while the panel
/// is open moves the panel to match.
struct QuickLookBridge: NSViewRepresentable {
    let items: [ClipboardItem]
    let selectedIndex: Int
    let urlProvider: (ClipboardItem) -> URL?
    @Binding var isPresented: Bool
    let onIndexChange: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            context.coordinator.open(at: selectedIndex)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.parent = self
        if isPresented {
            context.coordinator.sync(to: selectedIndex)
        } else {
            QLPreviewPanel.shared()?.close()
        }
    }

    final class Coordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
        var parent: QuickLookBridge
        private var indexObservation: NSKeyValueObservation?

        init(parent: QuickLookBridge) {
            self.parent = parent
        }

        func open(at index: Int) {
            let panel = QLPreviewPanel.shared()!
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.currentPreviewItemIndex = index
            if !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
            observeIndex(of: panel)
        }

        /// Called on every SwiftUI update while the panel is open: moves the panel to match a
        /// selection change that came from outside the panel (anything other than the panel's own
        /// ←/→, which already is the current index and so is a no-op here).
        func sync(to index: Int) {
            let panel = QLPreviewPanel.shared()!
            guard panel.dataSource === self else {
                open(at: index)
                return
            }
            if panel.currentPreviewItemIndex != index {
                panel.currentPreviewItemIndex = index
            }
        }

        private func observeIndex(of panel: QLPreviewPanel) {
            indexObservation = panel.observe(\.currentPreviewItemIndex, options: [.new]) { [weak self] _, change in
                guard let self, let newIndex = change.newValue, newIndex >= 0 else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onIndexChange(newIndex)
                }
            }
        }

        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { parent.items.count }

        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
            guard parent.items.indices.contains(index),
                  let url = parent.urlProvider(parent.items[index]) else {
                return nil
            }
            return url as NSURL
        }

        func previewPanelDidClose(_ panel: QLPreviewPanel!) {
            parent.isPresented = false
        }
    }
}
