import Foundation
import Testing
@testable import Edison

/// Favorites, collections, limits and files stay right as items are copied again, deleted, restored and aged out.
@MainActor
@Suite("History integrity", .serialized)
struct HistoryIntegrityTests {
    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("EdisonIntegrity-\(UUID().uuidString)")
    }

    private func makeApp() -> AppState {
        AppState(enableRuntimeServices: false, historyStore: HistoryStore(storageDirectory: makeDirectory()))
    }

    private func makeCoordinator() -> ClipboardCoordinator {
        ClipboardCoordinator(
            historyStore: HistoryStore(storageDirectory: makeDirectory()),
            clipboardMonitor: ClipboardMonitor(sourceApplicationProvider: { nil })
        )
    }

    @Test("Copying something again keeps its favorite and its place in every collection")
    func copyAgain() {
        let app = makeApp()
        let add = app.captureCoordinator.addToHistory
        let first = makeTextItem("first"), kept = makeTextItem("kept"), last = makeTextItem("last")
        [first, kept, last].forEach(add)
        app.toggleFavorite(itemID: kept.id)
        app.createCollection(named: "Work")
        app.createCollection(named: "Home")
        let work = app.collections[1].id, home = app.collections[0].id
        [last, kept, first].forEach { app.addItem($0.id, toCollection: work) }
        app.addItem(kept.id, toCollection: home)

        let again = makeTextItem("kept")
        add(again)

        #expect(app.historyItems.count == 3)
        #expect(app.historyItems.first?.id == again.id)
        #expect(app.historyItems.first?.isFavorite == true)
        #expect(app.collections[1].itemIDs == [first.id, again.id, last.id])
        #expect(app.collections[0].itemIDs == [again.id])
    }

    @Test("Undoing a delete puts the item back where it was in its collection")
    func undoRestoresCollections() {
        let app = makeApp()
        let items = [makeTextItem("a"), makeTextItem("b"), makeTextItem("c")]
        items.forEach(app.captureCoordinator.addToHistory)
        app.createCollection(named: "Work")
        items.reversed().forEach { app.addItem($0.id, toCollection: app.collections[0].id) }

        app.deleteItem(itemID: items[1].id)
        #expect(app.collections[0].itemIDs == [items[0].id, items[2].id])
        app.undoDelete()
        #expect(app.collections[0].itemIDs == items.map(\.id))
        #expect(app.historyItems.count == 3)
    }

    @Test("Undo works when the collection was deleted meanwhile")
    func undoWithoutCollection() {
        let app = makeApp()
        let item = makeTextItem("a")
        app.captureCoordinator.addToHistory(item)
        app.createCollection(named: "Work")
        app.addItem(item.id, toCollection: app.collections[0].id)
        app.deleteItem(itemID: item.id)
        app.deleteCollection(id: app.collections[0].id)
        app.undoDelete()
        #expect(app.historyItems.map(\.id) == [item.id])
        #expect(app.collections.isEmpty)
    }

    @Test("A new copy removes items past the age limit, but not favorites")
    func ageLimitOnCopy() {
        let coordinator = makeCoordinator()
        coordinator.retentionDays = { 7 }
        var liveIDs = Set<UUID>()
        coordinator.onHistoryChanged = { liveIDs = $0 }
        let old = Date.now.addingTimeInterval(-8 * 86_400)
        let expired = ClipboardItem(createdAt: old, payload: .text("expired"))
        let favorite = ClipboardItem(createdAt: old, isFavorite: true, payload: .text("favorite"))
        coordinator.setHistoryItems([expired, favorite])

        let new = makeTextItem("new")
        coordinator.addToHistory(new)
        #expect(coordinator.historyItems.map(\.id) == [new.id, favorite.id])
        #expect(liveIDs == [new.id, favorite.id])
    }

    @Test("Trimming on its own also reports what is left, so collections drop expired items")
    func trimReportsLiveItems() {
        let coordinator = makeCoordinator()
        coordinator.historyLimit = { 1 }
        var liveIDs = Set<UUID>()
        coordinator.onHistoryChanged = { liveIDs = $0 }
        let items = [makeTextItem("a"), makeTextItem("b")]
        coordinator.setHistoryItems(items)
        coordinator.trimHistoryToSettingsLimit()
        #expect(liveIDs == [items[0].id])
    }

    @Test("Quitting inside the undo window deletes the image's files")
    func quitDuringUndo() throws {
        let app = makeApp()
        let id = UUID()
        let image = ClipboardImageData(
            imagePath: try ImageStore.save(imageData: Data([1]), id: id),
            thumbnailPath: try ImageStore.saveThumbnail(data: Data([2]), id: id)
        )
        let item = ClipboardItem(id: id, payload: .image(image))
        app.captureCoordinator.addToHistory(item)
        app.deleteItem(itemID: id)
        #expect((try? ImageStore.load(relativePath: image.imagePath)) != nil)
        app.flushHistory()
        #expect((try? ImageStore.load(relativePath: image.imagePath)) == nil)
        #expect((try? ImageStore.load(relativePath: image.thumbnailPath)) == nil)
        #expect(app.deletedItemForUndo == nil)
    }

    @Test("Cleanup removes only old image files that no item uses")
    func imageCleanup() throws {
        let directory = makeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = Date.now.addingTimeInterval(-7200)
        for (name, date) in [("used.png", old), ("orphan.png", old), ("new.png", Date.now), ("notes.txt", old)] {
            let url = directory.appendingPathComponent(name)
            try Data([1]).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        ImageStore.removeFiles(notIn: ["used.png"], from: directory, olderThan: .now.addingTimeInterval(-3600))
        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(Set(left) == ["used.png", "new.png", "notes.txt"])
    }

    @Test("Cleanup does nothing for an empty history, which may be one that failed to load")
    func cleanupSkipsEmptyHistory() async throws {
        let directory = makeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("image.png")
        try Data([1]).write(to: url)
        ImageStore.reconcile(items: [], in: directory, now: .now.addingTimeInterval(86_400))
        try await Task.sleep(for: .milliseconds(200))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("A history that couldn't be loaded is set aside, and its files are kept", arguments: [false, true])
    func quarantineKeepsFiles(unreadable: Bool) async throws {
        let directory = makeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        try Data("not a history".utf8).write(to: url)
        if unreadable { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path) }

        let store = HistoryStore(storageDirectory: directory)
        #expect(!store.hasQuarantinedHistory)
        _ = await store.load()
        #expect(store.hasQuarantinedHistory)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // Later launches must still leave the files it refers to alone.
        let representations = ClipboardRepresentationStore(directoryURL: directory.appendingPathComponent("rich", isDirectory: true))
        let saved = representations.save(
            representations: [(typeIdentifier: "public.rtf", data: Data("rtf".utf8))],
            declaredTypeIdentifiers: ["public.rtf"], itemID: UUID()
        )
        let coordinator = ClipboardCoordinator(
            historyStore: HistoryStore(storageDirectory: directory),
            clipboardMonitor: ClipboardMonitor(sourceApplicationProvider: { nil }),
            representationStore: representations
        )
        coordinator.setHistoryItems([makeTextItem("new")])
        coordinator.reconcileStoredFiles()
        try await Task.sleep(for: .milliseconds(300))
        #expect(try representations.load(try #require(saved.storedRepresentations.first)) == Data("rtf".utf8))
    }
}
