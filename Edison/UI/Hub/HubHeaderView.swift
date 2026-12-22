import AppKit
import SwiftUI

struct HubHeaderView: View {
    @Environment(\.appearanceChrome) private var chrome
    @EnvironmentObject private var appState: AppState
    @Binding var filter: HubFilter
    @Binding var layoutMode: HubLayoutMode
    @Binding var showNewCollectionAlert: Bool
    @FocusState.Binding var focusedField: HubFocusTarget?
    let resultCount: Int
    let fileImports: HubFileImportSession
    let onConfirm: (ClipboardWriteMode) -> Void
    let onMove: (MoveCommandDirection) -> Void
    let onCancel: () -> Void
    @State private var newCollectionName = ""
    @State private var collectionPendingDeletion: ItemCollection?
    @State private var targetedCollectionID: UUID?

    private var visibleCollections: [ItemCollection] {
        HubCollectionBarLayout.visibleCollections(
            from: appState.collections,
            selectedID: appState.selectedCollectionID
        )
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: HubTheme.Space.x3) {
                searchPill
                    .frame(minWidth: 220, idealWidth: 300, maxWidth: 360)
                    .layoutPriority(1)

                pausedPill

                Spacer(minLength: 0)

                trailingControls
            }

            VStack(alignment: .leading, spacing: HubTheme.Space.x2) {
                HStack(alignment: .center, spacing: HubTheme.Space.x3) {
                    searchPill
                    pausedPill
                    Spacer(minLength: 0)
                    filterControls
                }

                HStack(alignment: .center, spacing: HubTheme.Space.x2) {
                    collectionControls
                    plainTextPasteButton
                    fileDropPill
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("New Collection", isPresented: $showNewCollectionAlert) {
            TextField("Collection name", text: $newCollectionName)
            Button("Create") {
                appState.createCollection(named: newCollectionName)
                newCollectionName = ""
            }
            .disabled(newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                newCollectionName = ""
            }
        } message: {
            Text("Organize clipboard items into a named collection.")
        }
        .alert(
            "Delete “\(collectionPendingDeletion?.name ?? "")”?",
            isPresented: Binding(
                get: { collectionPendingDeletion != nil },
                set: { if !$0 { collectionPendingDeletion = nil } }
            ),
            presenting: collectionPendingDeletion
        ) { collection in
            Button("Delete Collection", role: .destructive) {
                appState.deleteCollection(id: collection.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its items stay in your history. You can't undo this.")
        }
    }

    private var filterControls: some View {
        HStack(alignment: .center, spacing: HubTheme.Space.x2) {
            filterPicker
                .frame(width: 112)
            typePicker
                .frame(width: 288)
            layoutPicker
                .frame(width: 150)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var collectionControls: some View {
        HStack(alignment: .center, spacing: HubTheme.Space.x2) {
            topicMenu
            ForEach(visibleCollections) { collection in
                collectionPill(for: collection)
            }
            collectionsOverflowMenu
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var trailingControls: some View {
        HStack(alignment: .center, spacing: HubTheme.Space.x2) {
            filterControls
            collectionControls
            plainTextPasteButton
            fileDropPill
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Makes ⇧Return findable: pastes the selected item without its formatting.
    private var plainTextPasteButton: some View {
        Button {
            onConfirm(.plainText)
        } label: {
            Label("Plain text", systemImage: "textformat")
                .lineLimit(1)
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.textSecondary)
                .padding(.horizontal, HubTheme.Space.x3)
                .frame(height: HubTheme.searchPillHeight)
                .background(Capsule(style: .continuous).fill(HubTheme.cardFillMuted))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Paste the selected item as plain text (⇧Return)")
        .accessibilityLabel("Paste as Plain Text")
    }

    private var fileDropPill: some View {
        HubFileDropPill(session: fileImports, target: .header, add: appState.addFileReferenceToHistory)
    }

    private var searchPill: some View {
        HStack(spacing: HubTheme.Space.x2) {
            Image(systemName: "magnifyingglass")
                .font(HubTheme.TypeRamp.size14Medium)
                .foregroundStyle(HubTheme.textSecondary)
            TextField("Search words or meaning — try app:Safari", text: $appState.activeQuery)
                .textFieldStyle(.plain)
                .foregroundStyle(chrome.color(.text, or: .primary))
                .font(HubTheme.TypeRamp.size13Regular)
                .focused($focusedField, equals: .search)
                .onKeyPress(keys: [.return, .upArrow, .downArrow, .escape], action: handleSearchFieldKey)
            if !appState.activeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(resultCount == 1 ? "1 result" : "\(resultCount) results")
                    .font(HubTheme.TypeRamp.size12Medium)
                    .foregroundStyle(HubTheme.textSecondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, HubTheme.Space.x4)
        .frame(height: HubTheme.searchPillHeight)
        .background(
            Capsule(style: .continuous)
                .fill(chrome.color(.main, or: HubTheme.cardFillMuted))
        )
        .overlay {
            if focusedField == .search {
                Capsule().strokeBorder(HubTheme.keyboardFocusInk, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if let outline = chrome.color(.outline) {
                Capsule().strokeBorder(outline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Return pastes (⇧Return as plain text), ↑/↓ move the selection and Esc clears or closes, as
    /// they do when the search field isn't focused. ←/→ and typing stay with the text.
    private func handleSearchFieldKey(_ press: KeyPress) -> KeyPress.Result {
        guard HubKeyInterception.shouldInterceptSearchFieldKey(
            hasMarkedText: HubKeyInterception.hasActiveMarkedText(in: NSApp.keyWindow)
        ) else {
            return .ignored
        }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        switch press.key {
        case .return where modifiers.isEmpty:
            onConfirm(.sourceFormatting)
        case .return where modifiers == .shift:
            onConfirm(.plainText)
        case .upArrow where modifiers.isEmpty:
            onMove(.up)
        case .downArrow where modifiers.isEmpty:
            onMove(.down)
        case .escape where modifiers.isEmpty:
            onCancel()
        default:
            return .ignored
        }
        return .handled
    }

    @ViewBuilder
    private var pausedPill: some View {
        if appState.isHistoryPaused {
            Button {
                appState.setHistoryPaused(false)
            } label: {
                Label("History paused — Resume", systemImage: "pause.circle.fill")
                    .font(HubTheme.TypeRamp.size12Semibold)
                    .foregroundStyle(HubTheme.accentBrand)
                    .padding(.horizontal, HubTheme.Space.x3)
                    .frame(height: HubTheme.searchPillHeight)
                    .background(Capsule(style: .continuous).fill(HubTheme.accentBrand.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Edison is not recording new clipboard items")
        }
    }

    private var filterPicker: some View {
        Picker("Filter", selection: $filter) {
            ForEach(HubFilter.allCases) { option in
                Text(option.rawValue).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    private var typePicker: some View {
        Picker("Type", selection: $appState.selectedTypeFilter) {
            ForEach(HistoryItemTypeFilter.allCases) { option in
                Image(systemName: option.symbolName)
                    .help(option.rawValue)
                    .accessibilityLabel(option.rawValue)
                    .tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    private var layoutPicker: some View {
        Picker("Layout", selection: $layoutMode) {
            ForEach(HubLayoutMode.allCases) { mode in
                Label(mode.rawValue, systemImage: layoutSymbol(for: mode))
                    .tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    /// The most common topic tags; choosing one adds its `topic:` token to the search, where it
    /// shows and can be removed like any other token.
    @ViewBuilder
    private var topicMenu: some View {
        let topics = HubTopicSummary.topTopics(in: appState.historyItems)
        if !topics.isEmpty {
            Menu {
                ForEach(topics, id: \.topic) { entry in
                    Button("\(entry.topic) (\(entry.count))") {
                        appState.addSearchToken(HistorySearchQuery.token(forTopic: entry.topic))
                    }
                }
            } label: {
                Label("Topics", systemImage: "tag")
                    .font(HubTheme.TypeRamp.size12Semibold)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, HubTheme.Space.x3)
            .frame(height: HubTheme.searchPillHeight)
            .background(
                Capsule(style: .continuous)
                    .fill(HubTheme.cardFillMuted)
            )
            .help("Show items with a topic")
        }
    }

    private func collectionPill(for collection: ItemCollection) -> some View {
        let isSelected = appState.selectedCollectionID == collection.id
        let isTargeted = targetedCollectionID == collection.id
        let shape = Capsule(style: .continuous)

        return Button {
            appState.selectedCollectionID = isSelected ? nil : collection.id
        } label: {
            HStack(spacing: HubTheme.Space.x1) {
                Text(collection.name)
                    .font(HubTheme.TypeRamp.size12Semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !collection.itemIDs.isEmpty {
                    Text("\(collection.itemIDs.count)")
                        .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                        .foregroundStyle(isSelected || isTargeted ? chrome.color(.accent, or: HubTheme.accentBrand) : chrome.color(.muted, or: HubTheme.textSecondary))
                }
            }
            .foregroundStyle(isSelected || isTargeted ? chrome.color(.accent, or: HubTheme.accentBrand) : chrome.color(.text, or: HubTheme.textPrimary))
            .padding(.horizontal, HubTheme.Space.x3)
            .frame(height: HubTheme.searchPillHeight)
            .frame(maxWidth: 132)
            .background(
                shape.fill(
                    isTargeted
                        ? chrome.color(.main, or: HubTheme.accentBrand.opacity(0.24))
                        : (isSelected ? chrome.color(.main, or: HubTheme.accentBrand.opacity(0.16)) : chrome.color(.surface, or: HubTheme.cardFillMuted))
                )
            )
            .overlay(
                shape.strokeBorder(
                    isTargeted
                        ? chrome.color(.accent, or: HubTheme.accentBrand)
                        : (isSelected ? chrome.color(.accent, or: HubTheme.accentBrand.opacity(0.55)) : Color.clear),
                    lineWidth: isTargeted ? 2 : 1
                )
            )
            .scaleEffect(isTargeted && !HubTheme.Anim.reduceMotion ? 1.04 : 1.0)
            .animation(HubTheme.Anim.motion(HubTheme.Anim.fastSpring), value: isTargeted)
        }
        .buttonStyle(.plain)
        .onDrop(
            of: [ClipboardItemDrag.contentType],
            isTargeted: Binding(
                get: { targetedCollectionID == collection.id },
                set: { targeted in
                    if targeted {
                        if targetedCollectionID != collection.id {
                            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                        }
                        targetedCollectionID = collection.id
                    } else if targetedCollectionID == collection.id {
                        targetedCollectionID = nil
                    }
                }
            ),
            perform: { providers in
                handleDrop(providers, into: collection.id)
            }
        )
        .contextMenu {
            Button("Delete Collection…", role: .destructive) {
                collectionPendingDeletion = collection
            }
        }
        .help("Filter by \(collection.name) or drop an item here to add it")
        .accessibilityLabel(collection.name)
        .accessibilityValue(collection.itemIDs.count == 1 ? "1 item" : "\(collection.itemIDs.count) items")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func handleDrop(_ providers: [NSItemProvider], into collectionID: UUID) -> Bool {
        let appState = self.appState
        return ClipboardItemDrag.loadItemID(from: providers) { itemID in
            guard let itemID else { return }
            Task { @MainActor in
                appState.addItem(itemID, toCollection: collectionID)
            }
        }
    }

    private var collectionsOverflowMenu: some View {
        let selectedCollection = appState.selectedCollectionID.flatMap { selectedID in
            appState.collections.first(where: { $0.id == selectedID })
        }

        return Menu {
            if !appState.collections.isEmpty {
                Button {
                    appState.selectedCollectionID = nil
                } label: {
                    if appState.selectedCollectionID == nil {
                        Label("All Items", systemImage: "checkmark")
                    } else {
                        Text("All Items")
                    }
                }

                Divider()

                ForEach(appState.collections) { collection in
                    Button {
                        appState.selectedCollectionID = collection.id
                    } label: {
                        if appState.selectedCollectionID == collection.id {
                            Label(collection.name, systemImage: "checkmark")
                        } else {
                            Text(collection.name)
                        }
                    }
                }

                Divider()
            }

            Button {
                newCollectionName = ""
                showNewCollectionAlert = true
            } label: {
                Label("New Collection…", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            if let selectedCollection {
                Divider()
                Button(role: .destructive) {
                    collectionPendingDeletion = selectedCollection
                } label: {
                    Label("Delete “\(selectedCollection.name)”…", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: appState.collections.isEmpty ? "plus" : "square.stack.3d.up")
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.accentBrand)
                .frame(width: HubTheme.searchPillHeight, height: HubTheme.searchPillHeight)
                .background(
                    Circle()
                        .fill(HubTheme.cardFillMuted)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Collections")
        .accessibilityLabel("Collections")
    }

    private func layoutSymbol(for mode: HubLayoutMode) -> String {
        switch mode {
        case .rail:
            return "square.stack.3d.down.right"
        case .list:
            return "list.bullet"
        case .grid:
            return "square.grid.2x2"
        }
    }
}

enum HubTopicSummary {
    /// Topics by how many items carry them, most first, then alphabetically.
    static func topTopics(in items: [ClipboardItem], limit: Int = 12) -> [(topic: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in items {
            for topic in item.topics { counts[topic, default: 0] += 1 }
        }
        return counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { (topic: $0.key, count: $0.value) }
    }
}
