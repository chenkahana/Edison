import AppKit
import Combine
import Foundation
import OSLog
import UniformTypeIdentifiers

enum ClipboardWriteMode: Equatable {
    case sourceFormatting
    case plainText
}

// MARK: - ClipboardCoordinator
//
// Owns history mutation and clipboard writes.
// Created and owned by AppState. AppState preserves its public API by
// delegating to this coordinator.

@MainActor
final class ClipboardCoordinator: ObservableObject {

    // MARK: - Published state

    @Published private(set) var historyItems: [ClipboardItem] = []
    @Published private(set) var deletedItemForUndo: ClipboardItem?
    @Published private(set) var showDeleteUndoToast = false

    // MARK: - Dependencies

    private let historyStore: HistoryStore
    private let clipboardMonitor: ClipboardMonitor
    private let representationStore: ClipboardRepresentationStore
    private let vectorStore: IntelligenceVectorStore
    private let pasteboard: NSPasteboard

    // Collections are owned by AppState (they are a view-model concern that
    // combines history + user organisation). The coordinator receives a closure
    // so it can clean up orphaned itemIDs when history changes.
    var onHistoryChanged: ((_ liveItemIDs: Set<UUID>) -> Void)?

    // Provides the current history limit from AppSettings.
    var historyLimit: () -> Int = { 500 }

    // Provides the current age-based retention from AppSettings; nil keeps items forever.
    var retentionDays: () -> Int? = { nil }

    // MARK: - Private state

    private var undoTimer: Timer?

    // MARK: - Init

    init(
        historyStore: HistoryStore,
        clipboardMonitor: ClipboardMonitor,
        representationStore: ClipboardRepresentationStore? = nil,
        vectorStore: IntelligenceVectorStore? = nil,
        pasteboard: NSPasteboard? = nil
    ) {
        self.historyStore = historyStore
        self.clipboardMonitor = clipboardMonitor
        self.representationStore = representationStore ?? .shared
        self.vectorStore = vectorStore ?? .shared
        self.pasteboard = pasteboard ?? .general
    }

    // MARK: - Clipboard monitor lifecycle

    // W5.2 retain-cycle audit: the onChange closure captures [weak self], so
    // ClipboardMonitor does not hold a strong reference back to this coordinator.
    // No cycle possible.
    func startMonitor() {
        clipboardMonitor.start { [weak self] newItem in
            // Not a new task: the history could be paused before it runs.
            MainActor.assumeIsolated { self?.addToHistory(newItem) }
        }
    }

    func stopMonitor() {
        clipboardMonitor.stop()
    }

    // MARK: - History mutation

    func addToHistory(_ item: ClipboardItem) {
        var item = item
        let replacedItems = historyItems.filter { $0.hasSameClipboardIdentity(as: item) }
        // Copying the same thing again keeps what was already worked out about it.
        if item.intelligence == nil, let earlier = replacedItems.first(where: { $0.intelligence != nil }) {
            item.intelligence = earlier.intelligence
            vectorStore.copy(from: earlier.id, to: item.id)
        }
        if !replacedItems.isEmpty {
            item.isFavorite = item.isFavorite || replacedItems.contains(where: \.isFavorite)
            onItemsReplaced?(Set(replacedItems.map(\.id)), item.id)
        }
        historyItems.removeAll { $0.hasSameClipboardIdentity(as: item) }
        replacedItems.filter { $0.id != item.id }.forEach(deleteAssets)
        historyItems.insert(item, at: 0)

        removeItemsPastLimits()
        persistHistory()
        onItemAdded?(item)
    }

    /// Called when a new copy takes the place of identical items, so collections can follow it.
    var onItemsReplaced: ((_ replacedIDs: Set<UUID>, _ newID: UUID) -> Void)?

    /// Called after an item lands in history, for on-device analysis to pick it up.
    var onItemAdded: ((ClipboardItem) -> Void)?

    /// Writes derived metadata onto an item. Only `intelligence` changes — never the payload — and
    /// the save is coalesced, since a backfill updates items about once a second.
    func updateIntelligence(itemID: UUID, _ update: (inout ClipboardIntelligence) -> Void) {
        guard let index = historyItems.firstIndex(where: { $0.id == itemID }) else { return }
        var intelligence = historyItems[index].intelligence ?? ClipboardIntelligence()
        update(&intelligence)
        guard intelligence != historyItems[index].intelligence else { return }
        historyItems[index].intelligence = intelligence
        intelligencePersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.persistHistory()
        }
        intelligencePersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: workItem)
    }

    private var intelligencePersistWorkItem: DispatchWorkItem?

    func persistHistory() {
        // Collections are passed in by AppState via the save closure.
        onPersistRequested?()
    }

    /// Called by AppState to actually write to disk; set during init by AppState.
    var onPersistRequested: (() -> Void)?

    func trimHistoryToSettingsLimit() {
        if removeItemsPastLimits() { persistHistory() }
    }

    @discardableResult
    private func removeItemsPastLimits() -> Bool {
        let expired = itemsToRemove(historyLimit: historyLimit(), retentionDays: retentionDays())
        if !expired.isEmpty {
            let expiredIDs = Set(expired.map(\.id))
            expired.forEach(deleteAssets)
            historyItems.removeAll { expiredIDs.contains($0.id) }
        }
        onHistoryChanged?(Set(historyItems.map(\.id)))
        return !expired.isEmpty
    }

    /// How many items the given history limit and retention would remove right now, without removing
    /// them — so Settings can ask before a change silently deletes a pile of history.
    func itemsAtRisk(historyLimit: Int, retentionDays: Int?) -> Int {
        itemsToRemove(historyLimit: historyLimit, retentionDays: retentionDays).count
    }

    /// Age-based retention drops non-favorite items past the cutoff first (favorites are exempt, the
    /// same way Clear History keeps collections); the count limit then drops the oldest of what remains.
    private func itemsToRemove(historyLimit: Int, retentionDays: Int?) -> [ClipboardItem] {
        var remaining = historyItems
        var expired: [ClipboardItem] = []
        if let retentionDays, retentionDays > 0 {
            let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86400)
            let aged = remaining.filter { !$0.isFavorite && $0.createdAt < cutoff }
            expired.append(contentsOf: aged)
            let agedIDs = Set(aged.map(\.id))
            remaining.removeAll { agedIDs.contains($0.id) }
        }
        if remaining.count > historyLimit {
            expired.append(contentsOf: remaining.suffix(remaining.count - historyLimit))
        }
        return expired
    }

    // MARK: - Clipboard write

    @discardableResult
    func writeItemToClipboard(
        _ item: ClipboardItem,
        mode: ClipboardWriteMode = .sourceFormatting
    ) -> Bool {
        clipboardMonitor.readUnrecordedChange()
        defer { clipboardMonitor.markCurrentChangeObserved() }
        pasteboard.clearContents()
        let wroteToPasteboard: Bool

        switch item.payload {
        case let .text(value):
            switch mode {
            case .sourceFormatting:
                wroteToPasteboard = writeSourceFormattedText(item, value: value, to: pasteboard)
            case .plainText:
                wroteToPasteboard = pasteboard.setData(Data(value.utf8), forType: .string)
            }
        case let .image(image):
            if let data = try? ImageStore.load(relativePath: image.imagePath) {
                wroteToPasteboard = pasteboard.setData(data, forType: .png)
            } else {
                wroteToPasteboard = false
            }
        case .fileURL:
            wroteToPasteboard = pasteboard.writeObjects(FileBookmarks.readableURLs(for: item).map { $0 as NSURL })
        }

        if wroteToPasteboard {
            promoteItemToFront(itemID: item.id)
        }

        return wroteToPasteboard
    }

    /// Replaces what's on the clipboard with just its text, so the next ⌘V pastes without formatting. Returns false
    /// when the clipboard has no text. The rewrite isn't added to history: the formatted original is recorded first.
    @discardableResult
    func rewriteClipboardAsPlainText() -> Bool {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return false }
        clipboardMonitor.readUnrecordedChange()
        defer { clipboardMonitor.markCurrentChangeObserved() }
        pasteboard.clearContents()
        return pasteboard.setData(Data(text.utf8), forType: .string)
    }

    private func writeSourceFormattedText(
        _ item: ClipboardItem,
        value: String,
        to pasteboard: NSPasteboard
    ) -> Bool {
        guard item.textRepresentations != nil else {
            return pasteboard.setString(value, forType: .string)
        }

        let pasteboardItem = NSPasteboardItem()
        var wroteString = false
        for (type, data) in sourceFormattedRepresentations(of: item, value: value) {
            if pasteboardItem.setData(data, forType: type) {
                wroteString = wroteString || type == .string
            } else {
                Log.store.error(
                    "ClipboardCoordinator: pasteboard rejected representation \(type.rawValue, privacy: .public)"
                )
            }
        }
        guard wroteString else { return false }
        return pasteboard.writeObjects([pasteboardItem])
    }

    /// The types and bytes a normal paste writes for a text item, in pasteboard order: the stored plain text and
    /// rich representations in the order the source app declared them, plain text last if its bytes don't match.
    private func sourceFormattedRepresentations(
        of item: ClipboardItem,
        value: String
    ) -> [(NSPasteboard.PasteboardType, Data)] {
        let plainText = Data(value.utf8)
        guard let textRepresentations = item.textRepresentations else {
            return [(.string, plainText)]
        }

        let richTypeIdentifiers = Set([
            NSPasteboard.PasteboardType.rtf.rawValue,
            NSPasteboard.PasteboardType.rtfd.rawValue,
            NSPasteboard.PasteboardType.html.rawValue
        ])
        let descriptorsByType = Dictionary(
            textRepresentations.storedRepresentations.map { ($0.typeIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var representations: [(NSPasteboard.PasteboardType, Data)] = []
        var hasString = false

        for typeIdentifier in textRepresentations.declaredTypeIdentifiers {
            if typeIdentifier == NSPasteboard.PasteboardType.string.rawValue {
                if let descriptor = descriptorsByType[typeIdentifier],
                   let data = try? representationStore.load(descriptor),
                   data == plainText {
                    representations.append((.string, data))
                    hasString = true
                }
                continue
            }

            guard richTypeIdentifiers.contains(typeIdentifier),
                  let descriptor = descriptorsByType[typeIdentifier] else { continue }
            do {
                let data = try representationStore.load(descriptor)
                representations.append((NSPasteboard.PasteboardType(typeIdentifier), data))
            } catch {
                Log.store.error(
                    "ClipboardCoordinator: skipped unavailable representation \(typeIdentifier, privacy: .public)"
                )
            }
        }

        if !hasString {
            representations.append((.string, plainText))
        }
        return representations
    }

    /// The item's text as the source app formatted it, for Share; nil when it was copied as plain text.
    func attributedText(of item: ClipboardItem) -> NSAttributedString? {
        guard case let .text(value) = item.payload else { return nil }
        for (type, data) in sourceFormattedRepresentations(of: item, value: value) {
            let text: NSAttributedString?
            switch type {
            case .rtf: text = NSAttributedString(rtf: data, documentAttributes: nil)
            case .rtfd: text = NSAttributedString(rtfd: data, documentAttributes: nil)
            case .html: text = NSAttributedString(html: data, documentAttributes: nil)
            default: text = nil
            }
            if let text { return text }
        }
        return nil
    }

    /// What a card offers when it is dragged out of the Hub: the same representations a normal paste writes.
    func dragItemProvider(for item: ClipboardItem) -> NSItemProvider {
        let provider: NSItemProvider
        switch item.payload {
        case let .text(value):
            provider = NSItemProvider()
            for (type, data) in sourceFormattedRepresentations(of: item, value: value) {
                provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .all) { completion in
                    completion(data, nil)
                    return nil
                }
            }
        case let .image(image):
            provider = NSItemProvider()
            let imagePath = image.imagePath
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
                do {
                    completion(try ImageStore.load(relativePath: imagePath), nil)
                } catch {
                    completion(nil, error)
                }
                return nil
            }
        case .fileURL:
            provider = NSItemProvider(object: FileBookmarks.readableURLs(for: item)[0] as NSURL)
        }
        ClipboardItemDrag.attach(itemID: item.id, to: provider)
        return provider
    }

    /// Copies a screenshot that is already in history.
    func writeScreenshotToClipboard(_ pngData: Data) {
        clipboardMonitor.readUnrecordedChange()
        defer { clipboardMonitor.markCurrentChangeObserved() }
        pasteboard.clearContents()
        _ = pasteboard.setData(pngData, forType: .png)
    }

    /// Publish the edited copy's PNG type immediately, without waiting for its encoder.
    func writeScreenshotToClipboard(_ pngJob: ScreenshotPNGJob) -> Bool {
        let item = NSPasteboardItem()
        guard item.setDataProvider(pngJob, forTypes: [.png]) else { return false }
        clipboardMonitor.readUnrecordedChange()
        defer { clipboardMonitor.markCurrentChangeObserved() }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    // MARK: - Item operations

    func deleteItem(itemID: UUID) {
        guard let index = historyItems.firstIndex(where: { $0.id == itemID }) else { return }
        let item = historyItems[index]

        if let previousDeletedItem = deletedItemForUndo {
            deleteAssets(for: previousDeletedItem)
        }
        historyItems.remove(at: index)
        onItemDeleted?(itemID)
        persistHistory()

        deletedItemForUndo = item
        showDeleteUndoToast = true
        undoTimer?.invalidate()
        undoTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.deleteAssets(for: item)
                self?.showDeleteUndoToast = false
                self?.deletedItemForUndo = nil
            }
        }
    }

    /// Called by AppState so it can remove the deleted item from collections.
    var onItemDeleted: ((UUID) -> Void)?

    /// Called by AppState so it can put a restored item back in its collections.
    var onDeleteUndone: ((UUID) -> Void)?

    /// Ends the undo window now, so quitting inside it doesn't leave the deleted item's files behind.
    func finishPendingDelete() {
        guard let item = deletedItemForUndo else { return }
        undoTimer?.invalidate()
        undoTimer = nil
        deleteAssets(for: item)
        representationStore.waitUntilIdle()
        deletedItemForUndo = nil
        showDeleteUndoToast = false
    }

    func undoDelete() {
        guard let item = deletedItemForUndo else { return }
        undoTimer?.invalidate()
        undoTimer = nil
        historyItems.insert(item, at: 0)
        onDeleteUndone?(item.id)
        persistHistory()
        deletedItemForUndo = nil
        showDeleteUndoToast = false
    }

    func toggleFavorite(itemID: UUID) {
        guard let index = historyItems.firstIndex(where: { $0.id == itemID }) else { return }
        historyItems[index].isFavorite.toggle()
        persistHistory()
    }

    func promoteItemToFront(itemID: UUID) {
        guard let index = historyItems.firstIndex(where: { $0.id == itemID }) else { return }
        var item = historyItems.remove(at: index)
        item.createdAt = .now
        historyItems.insert(item, at: 0)
        persistHistory()
    }

    func clearHistory() {
        undoTimer?.invalidate()
        undoTimer = nil
        if let deletedItemForUndo {
            deleteAssets(for: deletedItemForUndo)
        }
        historyItems.forEach(deleteAssets)
        historyItems.removeAll()
        deletedItemForUndo = nil
        showDeleteUndoToast = false
        historyStore.deleteBackups()
        persistHistory()
    }

    // MARK: - Direct history write (used by AppState for loaded/screenshot items)

    func setHistoryItems(_ items: [ClipboardItem]) {
        historyItems = items
    }

    func reconcileStoredFiles() {
        guard !historyStore.hasQuarantinedHistory else { return }
        representationStore.reconcile(items: historyItems)
        ImageStore.reconcile(items: historyItems)
    }

    private func deleteAssets(for item: ClipboardItem) {
        if case let .image(imageData) = item.payload {
            ImageStore.delete(relativePath: imageData.imagePath)
            ImageStore.delete(relativePath: imageData.thumbnailPath)
        }
        representationStore.delete(item.textRepresentations)
        vectorStore.delete(itemID: item.id)
    }

    func reconcileIntelligenceVectors() {
        guard !historyStore.hasQuarantinedHistory else { return }
        vectorStore.reconcile(liveItemIDs: Set(historyItems.map(\.id)))
    }
}
