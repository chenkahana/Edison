import AppKit
import CoreGraphics
import Quartz
import SwiftUI

enum HubFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "Favorites"

    var id: String { rawValue }
}

enum HubLayoutMode: String, CaseIterable, Identifiable {
    case rail = "Shelf"
    case list = "List"
    case grid = "Grid"

    var id: String { rawValue }
}

enum HubFocusTarget: Hashable {
    case search
    case card(UUID)

    static func syncedSelection(for focus: HubFocusTarget?, currentSelection: UUID?) -> UUID? {
        if case let .card(itemID) = focus {
            return itemID
        }
        return currentSelection
    }

    static func syncedFocus(afterMovingSelectionTo nextID: UUID?, currentFocus: HubFocusTarget?) -> HubFocusTarget? {
        guard case .card = currentFocus else { return currentFocus }
        return nextID.map { .card($0) }
    }

    /// The item that moved into a removed item's place, or the last one.
    static func indexAfterRemoval(at index: Int, remainingCount: Int) -> Int {
        max(0, min(index, remainingCount - 1))
    }
}

enum HubItemIcon {
    case system(String)
    case app(NSImage)
}

struct HubView: View {
    @EnvironmentObject private var appState: AppState
    @FocusState private var focusedField: HubFocusTarget?
    // Durable across relaunches, unlike the query/type-filter/collection fields the
    // .edisonHubWillOpen handler below resets on every open: this is a standing view
    // preference (Shelf vs. List vs. Grid, All vs. Favorites), not per-session search state.
    @AppStorage("hub.filter") private var filter: HubFilter = .all
    @AppStorage("hub.layoutMode") private var layoutMode: HubLayoutMode = .rail
    @StateObject private var fileImports = HubFileImportSession()
    @State private var selectedItemID: UUID?
    /// Where the selected item was, so deleting it selects its neighbour.
    @State private var selectedIndex = 0
    @State private var showNewCollectionAlert = false
    @State private var contentWidth: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var showQuickLook = false
    @State private var quickLookFileURL: URL?
    @State private var hubOpenSequence = 0
    /// Dismissing the banner hides it until Accessibility has been granted and lost again.
    @AppStorage("hub.accessibilityBannerDismissed") private var accessibilityBannerDismissed = false
    @State private var showsQuickPasteBadges = false

    private var items: [ClipboardItem] {
        switch filter {
        case .all: return appState.filteredItems
        case .favorites: return appState.favoriteItems
        }
    }

    /// Free-text search terms only (not the `app:`/`type:` tokens, which don't appear in card
    /// text), for cards to highlight via `hubSearchTerms`.
    private var searchTerms: [String] {
        HistorySearchQuery(appState.activeQuery).terms
    }

    private var selectedItem: ClipboardItem? {
        if let selectedItemID,
           let selected = items.first(where: { $0.id == selectedItemID }) {
            return selected
        }
        return items.first
    }

    /// Title and message for the empty Hub, naming what is actually empty.
    private var emptyStateCopy: (title: String, message: String) {
        let isSearching = !appState.activeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || appState.selectedTypeFilter != .all
        if isSearching {
            return ("No Matching Items", "Try a different search or type filter.")
        }
        if let collection = appState.collections.first(where: { $0.id == appState.selectedCollectionID }) {
            return (
                "“\(collection.name)” Is Empty",
                "Drag an item onto a collection, press ⌥⌘1–9, or right-click and choose Collections."
            )
        }
        if filter == .favorites {
            return ("No Favorites Yet", "Right-click an item and choose Add Favorite to keep it here.")
        }
        return ("No History Yet", "Copy text, images, or files — or capture a screenshot — to fill the Hub.")
    }

    private var gridColumnCount: Int {
        let minimumCardWidth = HubTheme.cardSide(for: contentHeight)
        let spacing = HubTheme.Space.x4
        let usableWidth = max(contentWidth, minimumCardWidth)
        return max(1, Int((usableWidth + spacing) / (minimumCardWidth + spacing)))
    }

    var body: some View {
        ZStack {
            HubGlassBackground(outlinesOpaqueShell: true)

            mainContent
            undoToastOverlay
        }
        .background(
            Group {
                if showQuickLook, quickLookFileURL != nil,
                   let selectedItem, let index = items.firstIndex(where: { $0.id == selectedItem.id }) {
                    QuickLookBridge(
                        items: items,
                        selectedIndex: index,
                        urlProvider: { quickLookURL(for: $0) },
                        isPresented: $showQuickLook,
                        onIndexChange: { newIndex in
                            guard items.indices.contains(newIndex) else { return }
                            selectedItemID = items[newIndex].id
                        }
                    )
                    .frame(width: 0, height: 0)
                }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            HubWindowAccessor(
                focusedField: focusedField,
                onResolveWindow: { window in
                    guard let window else { return }
                    HubShelfWindowStyle.apply(to: window)
                    appState.windowRouter?.registerHubWindow(window)
                },
                onMoveCommand: handleMoveCommand,
                onConfirmSelection: {
                    pasteSelectedItem()
                },
                onConfirmPlainTextSelection: {
                    pasteSelectedItem(mode: .plainText)
                },
                onDismiss: {
                    focusedField = nil
                    appState.dismissHub()
                },
                onCancel: cancelOrClose,
                onFocusSearch: {
                    focusedField = .search
                },
                onTypeSearch: { text in
                    appendToSearch(text)
                },
                onBeginSearchComposition: {
                    focusedField = .search
                },
                onDeleteSearchCharacter: {
                    deleteSearchCharacter()
                },
                onDeleteItem: {
                    guard let selectedItem else { return }
                    appState.deleteItem(itemID: selectedItem.id)
                },
                onQuickLook: {
                    // Write the preview copy once, not on every render while the panel is open.
                    quickLookFileURL = selectedItem.flatMap(quickLookURL(for:))
                    showQuickLook = quickLookFileURL != nil
                },
                onQuickPaste: { idx in
                    guard idx < items.count else { return }
                    showsQuickPasteBadges = false
                    appState.pasteItem(itemID: items[idx].id)
                },
                onToggleCollectionAtIndex: { idx in
                    guard let selectedItem,
                          appState.toggleItem(selectedItem.id, inCollectionAt: idx) else {
                        NSSound.beep()
                        return
                    }
                },
                onCycleCollection: { delta in
                    appState.cycleSelectedCollection(delta: delta)
                },
                onNewCollection: {
                    showNewCollectionAlert = true
                },
                onEditItem: {
                    guard let selectedItem, case .image = selectedItem.payload else { return }
                    appState.editImageItem(itemID: selectedItem.id)
                },
                onOpenItem: {
                    guard let selectedItem else { return }
                    appState.openItem(itemID: selectedItem.id)
                },
                onUndo: {
                    if appState.deletedItemForUndo != nil {
                        appState.undoDelete()
                    } else {
                        NSSound.beep()
                    }
                },
                onCommandHeldChanged: { isHeld in
                    guard showsQuickPasteBadges != isHeld else { return }
                    showsQuickPasteBadges = isHeld
                }
            )
        )
        .ignoresSafeArea()
        .onAppear {
            focusedField = nil
            appState.refreshAccessibilityTrust()
            syncSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .edisonHubWillOpen)) { _ in
            // The Hub opens fresh: no leftover search or collection. Layout and the type
            // filter are preferences, not transient state, so they carry over like the
            // shelf/list/grid choice does.
            appState.activeQuery = ""
            appState.selectedCollectionID = nil
            appState.refreshAccessibilityTrust()
            if appState.isAccessibilityTrusted {
                accessibilityBannerDismissed = false
            }
            focusedField = nil
            showQuickLook = false
            showNewCollectionAlert = false
            showsQuickPasteBadges = false
            resetSelectionToLatest()
            hubOpenSequence += 1
        }
        .onChange(of: showQuickLook) { _, isShowing in
            // Preview copies hold clipboard content; don't keep them once the panel closes.
            if !isShowing {
                quickLookFileURL = nil
                TemporaryFiles.purge(.quickLook)
            }
        }
        .onChange(of: focusedField) { _, newValue in
            let synced = HubFocusTarget.syncedSelection(for: newValue, currentSelection: selectedItemID)
            if synced != selectedItemID {
                selectedItemID = synced
            }
        }
        .onChange(of: selectedItemID) { _, _ in
            if let index = items.firstIndex(where: { $0.id == selectedItemID }) { selectedIndex = index }
            // The preview follows the selection while it is open.
            guard showQuickLook else { return }
            quickLookFileURL = selectedItem.flatMap(quickLookURL(for:))
        }
        .onChange(of: filter) { _, _ in
            syncSelection(afterFiltering: true)
        }
        .onChange(of: appState.activeQuery) { _, _ in
            syncSelection(afterFiltering: true)
        }
        .onChange(of: appState.selectedTypeFilter) { _, _ in
            syncSelection(afterFiltering: true)
        }
        .onChange(of: appState.selectedCollectionID) { _, _ in
            syncSelection(afterFiltering: true)
        }
        .onChange(of: items.map(\.id)) { _, _ in
            syncSelection()
        }
        .onMoveCommand(perform: handleMoveCommand)
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x4) {
            HubHeaderView(
                filter: $filter,
                layoutMode: $layoutMode,
                showNewCollectionAlert: $showNewCollectionAlert,
                focusedField: $focusedField,
                resultCount: items.count,
                fileImports: fileImports,
                onConfirm: { pasteSelectedItem(mode: $0) },
                onMove: handleMoveCommand,
                onCancel: cancelOrClose
            )

            if let problem = appState.historyLoadProblem {
                HubHistoryProblemBanner(problem: problem, onDismiss: { appState.historyLoadProblem = nil })
            }

            if !appState.isAccessibilityTrusted && !accessibilityBannerDismissed {
                HubAccessibilityBanner(
                    onOpenSettings: { appState.requestAccessibilityAccess() },
                    onDismiss: { accessibilityBannerDismissed = true }
                )
            }

            if items.isEmpty {
                if layoutMode == .rail {
                    HStack(alignment: .top, spacing: HubTheme.Space.x2) {
                        HubFileDropPill(session: fileImports, target: .shelf, add: appState.addFileReferenceToHistory)
                        emptyState
                    }
                } else {
                    emptyState
                }
            } else {
                contentColumn
                    .environment(\.hubSearchTerms, searchTerms)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(HubTheme.Space.x5)
    }

    @ViewBuilder
    private var undoToastOverlay: some View {
        if appState.showDeleteUndoToast {
            VStack {
                Spacer()
                HubToastView(
                    title: "Item deleted",
                    buttonTitle: "Undo",
                    action: appState.undoDelete
                )
                .padding(.bottom, HubTheme.Space.x5)
                .compositingGroup()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            .animation(HubTheme.Anim.motion(HubTheme.Anim.toast), value: appState.showDeleteUndoToast)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x3) {
            Label(emptyStateCopy.title, systemImage: "doc.on.clipboard")
            .font(HubTheme.TypeRamp.size18Semibold)
            .foregroundStyle(HubTheme.textPrimary)

            Text(emptyStateCopy.message)
            .font(HubTheme.TypeRamp.size13Regular)
            .foregroundStyle(HubTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(HubTheme.Space.x6)
    }

    private var contentColumn: some View {
        GeometryReader { proxy in
            let cardSide = HubTheme.cardSide(for: proxy.size.height)

            Group {
                switch layoutMode {
                case .rail:
                    HubShelfView(
                        fileImports: fileImports,
                        addFile: appState.addFileReferenceToHistory,
                        items: items,
                        selectedItem: selectedItem,
                        focusedField: $focusedField,
                        sideLength: HubTheme.shelfCardSide(for: proxy.size.height),
                        hubOpenSequence: hubOpenSequence,
                        showsQuickPasteBadges: showsQuickPasteBadges,
                        collections: appState.collections,
                        isInCollection: { itemID, collectionID in
                            appState.collectionContains(itemID, collectionID: collectionID)
                        },
                        onSelect: { selectedItemID = $0 },
                        onActivate: { pasteSelectedItem(selecting: $0) },
                        onPasteAsPlainText: { pasteSelectedItem(selecting: $0, mode: .plainText) },
                        onCopy: { appState.copyToClipboard(itemID: $0) },
                        onToggleFavorite: { appState.toggleFavorite(itemID: $0) },
                        onToggleCollectionMembership: { itemID, collectionID in
                            appState.toggleItem(itemID, inCollection: collectionID)
                        },
                        onExport: { appState.exportItem(itemID: $0) },
                        onShare: { appState.shareItem(itemID: $0) },
                        onDelete: { appState.deleteItem(itemID: $0) },
                        onEditImage: { appState.editImageItem(itemID: $0) },
                        onOpen: { appState.openItem(itemID: $0) },
                        makeDragItemProvider: { appState.dragItemProvider(for: $0) },
                        scrollToSelection: { proxy, itemID, opening in
                            scrollSelection(with: proxy, to: itemID, in: .rail, opening: opening)
                        }
                    )
                case .list:
                    HubListView(
                        items: items,
                        selectedItem: selectedItem,
                        focusedField: $focusedField,
                        hubOpenSequence: hubOpenSequence,
                        showsQuickPasteBadges: showsQuickPasteBadges,
                        collections: appState.collections,
                        isInCollection: { itemID, collectionID in
                            appState.collectionContains(itemID, collectionID: collectionID)
                        },
                        onSelect: { selectedItemID = $0 },
                        onActivate: { pasteSelectedItem(selecting: $0) },
                        onPasteAsPlainText: { pasteSelectedItem(selecting: $0, mode: .plainText) },
                        onCopy: { appState.copyToClipboard(itemID: $0) },
                        onToggleFavorite: { appState.toggleFavorite(itemID: $0) },
                        onToggleCollectionMembership: { itemID, collectionID in
                            appState.toggleItem(itemID, inCollection: collectionID)
                        },
                        onExport: { appState.exportItem(itemID: $0) },
                        onShare: { appState.shareItem(itemID: $0) },
                        onDelete: { appState.deleteItem(itemID: $0) },
                        onEditImage: { appState.editImageItem(itemID: $0) },
                        onOpen: { appState.openItem(itemID: $0) },
                        makeDragItemProvider: { appState.dragItemProvider(for: $0) },
                        scrollToSelection: { proxy, itemID, opening in
                            scrollSelection(with: proxy, to: itemID, in: .list, opening: opening)
                        }
                    )
                case .grid:
                    ScrollViewReader { listProxy in
                        ScrollView {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: cardSide), spacing: HubTheme.Space.x4)],
                                spacing: HubTheme.Space.x4
                            ) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    HubShelfCardView(
                                        item: item,
                                        focusedField: $focusedField,
                                        sideLength: cardSide,
                                        collections: appState.collections,
                                        isSelected: item.id == selectedItem?.id,
                                        isKeyboardFocused: focusedField == .card(item.id),
                                        quickPasteNumber: showsQuickPasteBadges && index < 9 ? index + 1 : nil,
                                        isInCollection: { collectionID in
                                            appState.collectionContains(item.id, collectionID: collectionID)
                                        },
                                        onSelect: { selectedItemID = item.id },
                                        onActivate: { pasteSelectedItem(selecting: item.id) },
                                        onPasteAsPlainText: {
                                            pasteSelectedItem(selecting: item.id, mode: .plainText)
                                        },
                                        onCopy: { appState.copyToClipboard(itemID: item.id) },
                                        onToggleFavorite: { appState.toggleFavorite(itemID: item.id) },
                                        onToggleCollectionMembership: { collectionID in
                                            appState.toggleItem(item.id, inCollection: collectionID)
                                        },
                                        onExport: { appState.exportItem(itemID: item.id) },
                                        onShare: { appState.shareItem(itemID: item.id) },
                                        onDelete: { appState.deleteItem(itemID: item.id) },
                                        onEditImage: { appState.editImageItem(itemID: item.id) },
                                        onOpen: { appState.openItem(itemID: item.id) },
                                        makeDragItemProvider: { appState.dragItemProvider(for: item) }
                                    )
                                    .id(item.id)
                                }
                            }
                            .padding(.horizontal, HubTheme.Space.x1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                        .onChange(of: selectedItemID) { _, newValue in
                            scrollSelection(with: listProxy, to: newValue, in: .grid)
                        }
                        .onChange(of: hubOpenSequence) { _, _ in
                            scrollSelection(with: listProxy, to: selectedItemID, in: .grid, opening: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .background(ContentSizeReader(width: $contentWidth, height: $contentHeight))
        }
    }

    private func syncSelection(afterFiltering: Bool = false) {
        guard !items.isEmpty else {
            selectedItemID = nil
            focusedField = HubFocusTarget.syncedFocus(afterMovingSelectionTo: nil, currentFocus: focusedField)
            return
        }

        if let index = items.firstIndex(where: { $0.id == selectedItemID }) {
            selectedIndex = index
            return
        }

        selectedIndex = afterFiltering ? 0 : HubFocusTarget.indexAfterRemoval(at: selectedIndex, remainingCount: items.count)
        selectedItemID = items[selectedIndex].id
        focusedField = HubFocusTarget.syncedFocus(afterMovingSelectionTo: selectedItemID, currentFocus: focusedField)
    }

    private func resetSelectionToLatest() {
        selectedItemID = items.first?.id
    }

    private func handleMoveCommand(_ direction: MoveCommandDirection) {
        guard !items.isEmpty else { return }
        let currentIndex = items.firstIndex { $0.id == selectedItem?.id } ?? 0

        let step: Int
        switch layoutMode {
        case .rail:
            switch direction {
            case .left, .up:
                step = -1
            case .right, .down:
                step = 1
            @unknown default:
                step = 0
            }
        case .list:
            switch direction {
            case .left, .up:
                step = -1
            case .right, .down:
                step = 1
            @unknown default:
                step = 0
            }
        case .grid:
            switch direction {
            case .left:
                step = -1
            case .right:
                step = 1
            case .up:
                step = -gridColumnCount
            case .down:
                step = gridColumnCount
            @unknown default:
                step = 0
            }
        }

        let nextIndex = max(0, min(items.count - 1, currentIndex + step))
        guard nextIndex != currentIndex else { return }
        let nextID = items[nextIndex].id
        selectedItemID = nextID
        focusedField = HubFocusTarget.syncedFocus(afterMovingSelectionTo: nextID, currentFocus: focusedField)
    }

    /// Esc clears the search first, then closes.
    private func cancelOrClose() {
        if appState.activeQuery.isEmpty {
            focusedField = nil
            appState.dismissHub()
        } else {
            appState.activeQuery = ""
        }
    }

    private func pasteSelectedItem(
        selecting itemID: UUID? = nil,
        mode: ClipboardWriteMode = .sourceFormatting
    ) {
        if let itemID {
            selectedItemID = itemID
        }

        let resolvedItemID = itemID ?? selectedItemID
        if mode == .plainText,
           let resolvedItemID,
           let item = items.first(where: { $0.id == resolvedItemID }),
           case .text = item.payload {
            appState.pasteSelection(from: items, selectedItemID: resolvedItemID, mode: mode)
            return
        }
        guard mode == .sourceFormatting else {
            // Only text has a plain-text form; say so instead of doing nothing.
            NSSound.beep()
            return
        }
        appState.pasteSelection(from: items, selectedItemID: resolvedItemID, mode: mode)
    }

    private func scrollSelection(
        with proxy: ScrollViewProxy,
        to itemID: UUID?,
        in layoutMode: HubLayoutMode,
        opening: Bool = false
    ) {
        guard let itemID else { return }

        let isLeadingItem = itemID == items.first?.id
        let anchor: UnitPoint
        switch layoutMode {
        case .rail:
            anchor = (opening || isLeadingItem) ? .leading : .center
        case .list:
            anchor = (opening || isLeadingItem) ? .top : .center
        case .grid:
            anchor = (opening || isLeadingItem) ? .topLeading : .center
        }

        if opening {
            proxy.scrollTo(itemID, anchor: anchor)
        } else {
            withAnimation(HubTheme.Anim.motion(.easeInOut(duration: HubTheme.Anim.scrollToSelection))) {
                proxy.scrollTo(itemID, anchor: anchor)
            }
        }
    }

    private func appendToSearch(_ text: String) {
        guard !text.isEmpty else { return }
        appState.activeQuery.append(text)
        if focusedField != .search {
            focusedField = .search
        }
    }

    private func deleteSearchCharacter() {
        guard !appState.activeQuery.isEmpty else { return }
        appState.activeQuery.removeLast()
    }

    private func quickLookURL(for item: ClipboardItem) -> URL? {
        switch item.payload {
        case let .text(text):
            guard let url = try? TemporaryFiles.url(in: .quickLook, fileName: "\(item.id).txt"),
                  (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else {
                return nil
            }
            return url
        case let .image(imageData):
            guard let url = try? TemporaryFiles.url(in: .quickLook, fileName: "\(item.id).png"),
                  let data = try? ImageStore.load(relativePath: imageData.imagePath),
                  (try? data.write(to: url, options: .atomic)) != nil else {
                return nil
            }
            return url
        case .fileURL:
            return FileBookmarks.readableURLs(for: item).first
        }
    }
}

// MARK: - Text Formatting Utilities

enum HubStructuredTextFormatter {
    /// Cards show text as it will paste: pretty-printing JSON re-sorts its keys and reformats its
    /// values, and rendering Markdown joins single line breaks and hides `**`/`` ` ``/`- ` — neither
    /// is what's actually on the pasteboard, so a card that did either was showing you something
    /// other than what ⌘V or drag-out would produce.
    static func content(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Text item" : trimmed
    }

    static func prettyPrintedJSON(from text: String) -> String? {
        guard let firstCharacter = text.first,
              firstCharacter == "{" || firstCharacter == "[" else {
            return nil
        }

        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(object),
              let prettyData = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys]
              ),
              let prettyText = String(data: prettyData, encoding: .utf8) else {
            return nil
        }

        return prettyText
    }

}

enum HubRelativeTimeFormatter {
    static func string(for date: Date, relativeTo reference: Date = .now) -> String {
        let calendar = Calendar.autoupdatingCurrent
        let components = calendar.dateComponents([.day, .hour, .minute], from: date, to: reference)

        // After a week a count of days stops meaning much; show the date.
        if let day = components.day, day >= 7 {
            let format = calendar.isDate(date, equalTo: reference, toGranularity: .year)
                ? Date.FormatStyle.dateTime.month(.abbreviated).day()
                : Date.FormatStyle.dateTime.year().month(.abbreviated).day()
            return date.formatted(format)
        }
        if let day = components.day, day >= 1 {
            return "\(day)d"
        }
        if let hour = components.hour, hour >= 1 {
            return "\(hour)h"
        }
        if let minute = components.minute, minute >= 1 {
            return "\(minute)m"
        }
        return "now"
    }
}

// MARK: - ClipboardItem Extensions

extension ClipboardItem {
    var historyTitle: String {
        switch payload {
        case let .text(text):
            let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return compact.isEmpty ? "Text item" : compact
        case .image:
            return "Image"
        case let .fileURL(url):
            return fileTitle ?? url.lastPathComponent
        }
    }

    var primaryContentText: String? {
        switch payload {
        case let .text(text):
            let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return compact.isEmpty ? "Text item" : compact
        case .image:
            return nil
        case .fileURL:
            return fileURLs.map(\.path).joined(separator: "\n")
        }
    }

    var isFilePayload: Bool {
        if case .fileURL = payload {
            return true
        }
        return false
    }

    var fallbackPreviewSymbol: String {
        switch payload {
        case .text:
            return "text.alignleft"
        case .image:
            return "photo"
        case .fileURL:
            return "doc"
        }
    }

    var sourceApplicationIcon: NSImage? {
        ClipboardSourceApplicationIconProvider.icon(for: sourceApplication)
    }

    var compactRelativeTimestamp: String {
        HubRelativeTimeFormatter.string(for: createdAt)
    }

    var accessibilityTitle: String {
        switch payload {
        case let .text(text):
            let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return compact.isEmpty ? "Text" : compact
        case .image:
            if let caption = intelligence?.caption { return caption }
            if let text = intelligence?.recognizedText {
                return "Image with text: \(text.prefix(120).replacingOccurrences(of: "\n", with: " "))"
            }
            return "Image"
        case let .fileURL(url):
            return fileTitle ?? url.lastPathComponent
        }
    }

    /// Spoken-friendly value for the card's accessibility value: "5m" reads as "5 meters" to
    /// VoiceOver, and the compact label doesn't say which app it came from.
    var accessibilityTimestampAndSource: String {
        let relative = RelativeDateTimeFormatter().localizedString(for: createdAt, relativeTo: .now)
        var parts = [relative]
        if let appName = sourceApplication?.localizedName { parts.append("from \(appName)") }
        if !topics.isEmpty { parts.append("topics: \(topics.joined(separator: ", "))") }
        if barcodeURL != nil { parts.append("contains a QR code link") }
        if intelligence?.nearDuplicateOf != nil { parts.append("looks like an earlier image") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Color Hex String Extension

private extension Color {
    init(hexString: String) {
        let h = hexString.hasPrefix("#") ? String(hexString.dropFirst()) : hexString
        let expanded = h.count == 3 ? h.flatMap { [$0, $0] } : Array(h)
        let str = String(expanded)
        let val = UInt32(str, radix: 16) ?? 0
        self.init(
            .sRGB,
            red: Double((val >> 16) & 0xFF) / 255,
            green: Double((val >> 8) & 0xFF) / 255,
            blue: Double(val & 0xFF) / 255,
            opacity: 1
        )
    }

    init?(hexString: String?) {
        guard let hexString else { return nil }
        self.init(hexString: hexString)
    }

    /// Returns white or black depending on which has better contrast against this color.
    var accessibleForeground: Color {
        .primary
    }
}
