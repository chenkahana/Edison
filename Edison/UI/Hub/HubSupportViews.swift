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

    /// Backgrounds every case-insensitive occurrence of each term; overlapping matches just
    /// re-highlight the same text, which is harmless.
    static func highlighted(_ text: String, matching terms: [String]) -> AttributedString {
        var attributed = AttributedString(text)
        for term in terms where !term.isEmpty {
            var searchRange = attributed.startIndex..<attributed.endIndex
            while let range = attributed[searchRange].range(of: term, options: .caseInsensitive) {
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
        HStack(spacing: HubTheme.Space.x3) {
            Image(systemName: "hand.raised.fill")
                .font(HubTheme.TypeRamp.size14Medium)
                .foregroundStyle(HubTheme.accentBrand)
                .accessibilityHidden(true)
            Text("Return copies the item, but Edison can't paste it for you without Accessibility access.")
                .font(HubTheme.TypeRamp.size12Medium)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Open Accessibility Settings", action: onOpenSettings)
                .font(HubTheme.TypeRamp.size12Semibold)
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
                .lineLimit(2)
            Spacer(minLength: HubTheme.Space.x3)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.title) {
                    action.handler()
                    dismiss()
                }
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.accentBrand)
                .buttonStyle(.plain)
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
        .frame(maxWidth: 420)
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
        Button("Export…", action: onExport)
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

// MARK: - HubWindowAccessor

struct HubWindowAccessor: NSViewRepresentable {
    let onResolveWindow: (NSWindow?) -> Void
    let onMoveCommand: (MoveCommandDirection) -> Void
    let onConfirmSelection: () -> Void
    let onConfirmPlainTextSelection: () -> Void
    let onDismiss: () -> Void
    let onCancel: () -> Void
    let onFocusSearch: () -> Void
    let onTypeSearch: (String) -> Void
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
            .subtracting(.numericPad)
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
        view.onKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        view.onFlagsChanged = { [weak coordinator = context.coordinator] event in
            coordinator?.handleFlagsChanged(event)
        }
        return view
    }

    func updateNSView(_ nsView: HubWindowReaderView, context: Context) {
        context.coordinator.parent = self
        nsView.onResolveWindow = onResolveWindow
        nsView.onKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        nsView.resolveWindow()
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        var parent: HubWindowAccessor
        private weak var window: NSWindow?
        private weak var readerView: HubWindowReaderView?

        init(parent: HubWindowAccessor) {
            self.parent = parent
        }

        func attach(view: HubWindowReaderView, to window: NSWindow?) {
            guard self.window !== window || self.readerView !== view else {
                parent.onResolveWindow(window)
                return
            }

            self.window?.delegate = nil
            self.readerView = view
            self.window = window
            self.window?.delegate = self
            parent.onResolveWindow(window)
            focusKeyboardHost()
        }

        func windowDidBecomeKey(_ notification: Notification) {
            focusKeyboardHost()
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

        private func focusKeyboardHost() {
            guard let window,
                  let readerView else { return }

            DispatchQueue.main.async {
                guard window.isKeyWindow else { return }
                window.makeFirstResponder(readerView)
            }
        }

        func handleFlagsChanged(_ event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            parent.onCommandHeldChanged(modifiers == [.command])
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            guard let window,
                  event.window == window || window.isKeyWindow else { return false }

            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command] {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "e":
                    parent.onEditItem()
                    return true
                case "o":
                    parent.onOpenItem()
                    return true
                case "z":
                    parent.onUndo()
                    return true
                default:
                    break
                }
            }

            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command],
               event.charactersIgnoringModifiers?.lowercased() == "f" {
                parent.onFocusSearch()
                return true
            }

            // Cmd+Delete → delete selected item
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command],
               event.keyCode == 51 {
                parent.onDeleteItem()
                return true
            }

            // Cmd+1-9 → quick paste
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command],
               let idx = HubWindowAccessor.digitKeyCodes[event.keyCode] {
                parent.onQuickPaste(idx)
                return true
            }

            // Opt+Cmd+1-9 → toggle selected item in collection 1-9
            if let idx = HubWindowAccessor.collectionAssignmentIndex(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags
            ) {
                parent.onToggleCollectionAtIndex(idx)
                return true
            }

            if let delta = HubWindowAccessor.collectionCycleDelta(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags
            ) {
                parent.onCycleCollection(delta)
                return true
            }

            if HubWindowAccessor.isNewCollectionShortcut(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags
            ) {
                parent.onNewCollection()
                return true
            }

            if let mode = HubWindowAccessor.confirmMode(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags
            ) {
                if mode == .plainText {
                    parent.onConfirmPlainTextSelection()
                } else {
                    parent.onConfirmSelection()
                }
                return true
            }

            if let text = printableSearchText(from: event) {
                parent.onTypeSearch(text)
                return true
            }

            switch event.keyCode {
            case 49: // Space → Quick Look
                parent.onQuickLook()
                return true
            case 51, 117:
                parent.onDeleteSearchCharacter()
                return true
            case 123:
                parent.onMoveCommand(.left)
                return true
            case 124:
                parent.onMoveCommand(.right)
                return true
            case 125:
                parent.onMoveCommand(.down)
                return true
            case 126:
                parent.onMoveCommand(.up)
                return true
            case 53:
                parent.onCancel()
                return true
            default:
                return false
            }
        }

        private func printableSearchText(from event: NSEvent) -> String? {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers.isEmpty || modifiers == [.shift] else { return nil }
            guard let characters = event.characters, !characters.isEmpty else { return nil }
            guard characters.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)) == nil else {
                return nil
            }
            return characters
        }
    }

    final class HubWindowReaderView: NSView {
        var onResolveWindow: (NSWindow?) -> Void = { _ in }
        var onAttachWindow: (HubWindowReaderView, NSWindow?) -> Void = { _, _ in }
        var onKeyDown: (NSEvent) -> Bool = { _ in false }
        var onFlagsChanged: (NSEvent) -> Void = { _ in }

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolveWindow()
        }

        override func flagsChanged(with event: NSEvent) {
            onFlagsChanged(event)
            super.flagsChanged(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if onKeyDown(event) {
                return
            }
            super.keyDown(with: event)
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
