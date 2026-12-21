import AppKit
import Foundation
import Testing
@testable import Edison

struct HistorySaveNativeProofTests {
    @MainActor
    @Test("AppState history and collection mutations survive the AppDelegate termination callback")
    func pendingRealMutationsSurviveQuit() throws {
        func requireSendable<T: Sendable>(_: T.Type) {}
        requireSendable(ClipboardItem.self)
        requireSendable(ItemCollection.self)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(storageDirectory: folder, saveDelay: 60)
        let app = AppState(enableRuntimeServices: false, historyStore: store)
        let delegate = AppDelegate()
        delegate.appState = app
        let fixture = folder.appendingPathComponent("synthetic-fixture.txt")
        try Data("fixture".utf8).write(to: fixture)
        _ = app.addFileReferenceToHistory(fixture)
        let item = try #require(app.historyItems.first)
        app.createCollection(named: "Fixture collection")
        let collection = try #require(app.collections.first)
        app.addItem(item.id, toCollection: collection.id)
        let disk = folder.appendingPathComponent("history.json")
        #expect(!FileManager.default.fileExists(atPath: disk.path))
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let (items, collections) = HistoryStore(storageDirectory: folder).load()
        #expect(items.map(\.id) == [item.id])
        #expect(items.map(\.payload) == [.fileURL(fixture)])
        #expect(collections.map(\.id) == [collection.id])
        #expect(collections.map(\.itemIDs) == [[item.id]])
        print("HISTORY_PROOF delegate_flush_pending_item_and_collection=pass")
    }
}
