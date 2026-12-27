import Foundation

#if canImport(Testing)
import Testing
@testable import Edison

/// history.json is the user's whole clipboard history, so loading must never lose it silently:
/// older formats stay readable and an unreadable file is set aside, not overwritten.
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

    @Test("An unreadable file is set aside as a dated backup and the app starts empty")
    func corruptFileIsQuarantined() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let original = directory.appendingPathComponent("history.json")
        let garbage = Data("this is not json".utf8)
        try garbage.write(to: original)

        let store = HistoryStore(storageDirectory: directory)
        let (items, collections) = store.load()
        #expect(items.isEmpty)
        #expect(collections.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        let problem = try #require(store.loadProblem)
        #expect(!problem.keptSome)
        #expect(try Data(contentsOf: #require(problem.backupURL)) == garbage)
    }

    @Test("One unknown entry is dropped, the rest load, and the original is backed up once")
    func unknownEntryKeepsTheRest() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let items = ["first", "unknown", "last"].map { makeTextItem($0) }
        let collection = ItemCollection(name: "Work", accentHex: "#FF9400", itemIDs: [items[0].id])
        let first = HistoryStore(storageDirectory: directory)
        first.save(items: items, collections: [collection])
        first.flush()

        let url = directory.appendingPathComponent("history.json")
        var root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var entries = try #require(root["items"] as? [[String: Any]])
        entries[1]["payload"] = ["futureKind": [String: String]()]
        root["items"] = entries
        let damaged = try JSONSerialization.data(withJSONObject: root)
        try damaged.write(to: url)

        let store = HistoryStore(storageDirectory: directory)
        let loaded = store.load()
        #expect(loaded.0.map(\.id) == [items[0].id, items[2].id])
        #expect(loaded.1 == [collection])
        let problem = try #require(store.loadProblem)
        #expect(problem.keptSome)
        #expect(try Data(contentsOf: #require(problem.backupURL)) == damaged)

        let next = HistoryStore(storageDirectory: directory)
        #expect(next.load().0.count == 2)
        #expect(next.loadProblem == nil)
        #expect(next.hasQuarantinedHistory)
    }

    @Test("A history that can't be backed up is never overwritten")
    func noBackupMeansNoSaving() throws {
        let directory = try makeDirectory()
        let url = directory.appendingPathComponent("history.json")
        let garbage = Data("this is not json".utf8)
        try garbage.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = HistoryStore(storageDirectory: directory)
        _ = store.load()
        #expect(store.loadProblem == HistoryLoadProblem(keptSome: false, backupURL: nil))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        store.save(items: [makeTextItem("new")], collections: [])
        store.flush()
        #expect(try Data(contentsOf: url) == garbage)
    }

    @Test("Backups go after 30 days, or when the history is cleared")
    func backupsAreTemporary() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = directory.appendingPathComponent("history.corrupt-2026-01-01-ABCDEF12.json")
        let recent = directory.appendingPathComponent("history.corrupt-2026-02-01-ABCDEF12.json")
        for url in [old, recent] { try Data("{}".utf8).write(to: url) }
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-HistoryStore.backupLifetime - 60)], ofItemAtPath: old.path
        )
        let store = HistoryStore(storageDirectory: directory)
        _ = store.load()
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
        store.deleteBackups()
        store.flush()
        #expect(!store.hasQuarantinedHistory)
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
