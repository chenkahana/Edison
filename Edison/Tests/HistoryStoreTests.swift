import Foundation

#if canImport(Testing)
import Testing
@testable import Edison

/// history.json is the user's whole clipboard history, so loading must never lose it silently:
/// older formats stay readable and an unreadable file is not overwritten.
struct HistoryStoreTests {
    private let stamp = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EdisonHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test("A folder with no history loads as empty")
    func emptyLoad() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let (items, collections) = HistoryStore(storageDirectory: directory).load()
        #expect(items.isEmpty)
        #expect(collections.isEmpty)
    }

    @Test("Items and collections survive a save and load, in order")
    func roundTrip() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = ClipboardItem(createdAt: stamp, isFavorite: true, payload: .text("first"))
        let second = ClipboardItem(createdAt: stamp, payload: .text("  second, with spaces\n"))
        let collection = ItemCollection(name: "Work", accentHex: "#FF9400", itemIDs: [first.id], createdAt: stamp)

        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [first, second], collections: [collection])
        store.waitUntilIdle()

        let (items, collections) = HistoryStore(storageDirectory: directory).load()
        #expect(items.map(\.id) == [first.id, second.id])
        #expect(items.first?.isFavorite == true)
        #expect(items.last?.payload == .text("  second, with spaces\n"))
        #expect(collections == [collection])
    }

    @Test("The latest save replaces the previous one")
    func latestSaveWins() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [makeTextItem("old")], collections: [])
        store.save(items: [makeTextItem("new")], collections: [])
        store.waitUntilIdle()

        let (items, _) = store.load()
        #expect(items.count == 1)
        #expect(items.first?.payload == .text("new"))
    }

    @Test("A history file from before collections, a bare array of items, still loads")
    func legacyArray() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let item = ClipboardItem(createdAt: stamp, payload: .text("legacy"))
        try JSONEncoder().encode([item]).write(to: directory.appendingPathComponent("history.json"))

        let (items, collections) = HistoryStore(storageDirectory: directory).load()
        #expect(items.map(\.id) == [item.id])
        #expect(collections.isEmpty)
    }

    @Test("Malformed history stays in place even when a save was requested before loading")
    func malformedFileIsPreserved() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("history.json")
        let garbage = Data("this is not json".utf8)
        try garbage.write(to: original)
        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [makeTextItem("new copy")], collections: [])
        store.flush()

        let loaded = store.loadWithHealth()
        #expect(loaded.health == .unreadable)
        #expect(loaded.items.isEmpty)
        #expect(try Data(contentsOf: original) == garbage)
    }

    @Test("A single unknown payload does not empty history or discard the original snapshot")
    func unknownPayloadKeepsOtherItems() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let first = makeTextItem("before")
        let bad = makeTextItem("unknown")
        let last = makeTextItem("after")
        let collection = ItemCollection(name: "Kept", accentHex: "#FF9400", itemIDs: [first.id, bad.id, last.id])
        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [first, bad, last], collections: [collection])
        store.flush()

        let bytes = try Data(contentsOf: url)
        let root = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var patched = root
        var items = try #require(root["items"] as? [[String: Any]])
        items[1]["payload"] = ["futureKind": [:] as [String: String]]
        patched["items"] = items
        let partlyUnreadable = try JSONSerialization.data(withJSONObject: patched)
        try partlyUnreadable.write(to: url)

        let restarted = HistoryStore(storageDirectory: directory)
        let recovered = restarted.loadWithHealth()
        #expect(recovered.health == .partial)
        #expect(recovered.items.map(\.id) == [first.id, last.id])
        #expect(recovered.collections == [collection])
        restarted.save(items: recovered.items, collections: recovered.collections)
        restarted.flush()
        #expect(try Data(contentsOf: url) == partlyUnreadable)
    }

    @Test("An unreadable history path is not overwritten by the next save")
    func unreadableFileIsPreserved() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let missing = directory.appendingPathComponent("unavailable-volume.json")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: missing)

        let store = HistoryStore(storageDirectory: directory)
        #expect(store.loadWithHealth().health == .unreadable)
        store.save(items: [makeTextItem("new copy")], collections: [])
        store.flush()
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == missing.path)
    }

    @Test("Async load delivers the saved history")
    func asyncLoad() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let item = ClipboardItem(createdAt: stamp, payload: .text("async"))
        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [item], collections: [])
        store.waitUntilIdle()

        let loaded: [ClipboardItem] = await withCheckedContinuation { continuation in
            store.loadAsync { items, _ in continuation.resume(returning: items) }
        }
        #expect(loaded.map(\.id) == [item.id])
    }

    // MARK: - Saving off the main thread (#149)

    /// Thread-safe recorder for the store's test seams, which run on its I/O queue.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var encodedOnMain: [Bool] = []
        private var writes = 0
        let written = DispatchSemaphore(value: 0)

        func encoded(onMain: Bool) { lock.withLock { encodedOnMain.append(onMain) } }
        func wrote() {
            lock.withLock { writes += 1 }
            written.signal()
        }
        var encodes: [Bool] { lock.withLock { encodedOnMain } }
        var writeCount: Int { lock.withLock { writes } }
    }

    private func attach(_ recorder: Recorder, to store: HistoryStore) {
        store.onEncode = { recorder.encoded(onMain: $0) }
        store.onWrite = { recorder.wrote() }
    }

    @Test("Saving from the main thread encodes on the I/O queue, not on main")
    @MainActor
    func saveEncodesOffMain() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(storageDirectory: directory, saveDelay: 0.01)
        let recorder = Recorder()
        attach(recorder, to: store)

        #expect(Thread.isMainThread)
        store.save(items: [makeTextItem("from main")], collections: [])
        #expect(recorder.written.wait(timeout: .now() + 5) == .success)

        #expect(recorder.encodes == [false])
        #expect(store.load().0.first?.payload == .text("from main"))
    }

    @Test("A burst of saves writes once, with the latest snapshot")
    func burstOfSavesWritesOnce() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(storageDirectory: directory, saveDelay: 0.2)
        let recorder = Recorder()
        attach(recorder, to: store)

        for index in 0..<20 {
            store.save(items: [makeTextItem("item \(index)")], collections: [])
        }
        #expect(recorder.written.wait(timeout: .now() + 5) == .success)
        // Give any (wrong) second write time to land.
        Thread.sleep(forTimeInterval: 0.4)

        #expect(recorder.writeCount == 1)
        let (items, _) = store.load()
        #expect(items.map(\.payload) == [.text("item 19")])
    }

    @Test("flush() writes a pending save at once, and the delayed write then does nothing")
    func flushWritesPendingSave() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(storageDirectory: directory, saveDelay: 0.2)
        let recorder = Recorder()
        attach(recorder, to: store)

        store.save(items: [makeTextItem("before quit")], collections: [])
        store.flush()

        #expect(recorder.writeCount == 1)
        #expect(HistoryStore(storageDirectory: directory).load().0.map(\.payload) == [.text("before quit")])

        Thread.sleep(forTimeInterval: 0.4)
        #expect(recorder.writeCount == 1)
    }

    @Test("history.json is written compact, not pretty-printed")
    func fileIsCompact() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(storageDirectory: directory)
        store.save(items: [makeTextItem("compact")], collections: [])
        store.flush()

        let data = try Data(contentsOf: directory.appendingPathComponent("history.json"))
        #expect(!data.contains(UInt8(ascii: "\n")))
    }
}
#endif
