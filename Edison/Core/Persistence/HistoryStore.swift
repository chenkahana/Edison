import Foundation
import OSLog

private struct HistorySnapshot: Codable {
    let items: [ClipboardItem]
    let collections: [ItemCollection]
}

struct HistoryLoadResult {
    enum Health: Equatable {
        case complete
        case partial
        case unreadable
    }

    let items: [ClipboardItem]
    let collections: [ItemCollection]
    let health: Health
}

private struct RecoverableEntry<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) {
        value = try? Value(from: decoder)
    }
}

private struct RecoverableHistorySnapshot: Decodable {
    private enum CodingKeys: CodingKey { case items, collections }

    let items: [ClipboardItem]
    let collections: [ItemCollection]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let recoveredItems = try? container.decode([RecoverableEntry<ClipboardItem>].self, forKey: .items)
        let recoveredCollections = try? container.decode([RecoverableEntry<ItemCollection>].self, forKey: .collections)
        guard recoveredItems != nil || recoveredCollections != nil else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No history arrays"))
        }
        items = recoveredItems?.compactMap(\.value) ?? []
        collections = recoveredCollections?.compactMap(\.value) ?? []
    }
}

/// Saves are cheap for the caller: `save` only hands the value snapshot to `ioQueue`. Encoding and the atomic write
/// happen there, after `saveDelay`, and a burst of saves inside that window writes once, with the latest snapshot.
/// `flush()` (and `waitUntilIdle()`) writes any pending snapshot right away; the app calls it when it quits.
final class HistoryStore {
    static let storageDirectory: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = appSupport.appendingPathComponent("Edison", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// How long a save waits for more saves before writing.
    static let defaultSaveDelay: TimeInterval = 0.25

    private let fileURL: URL
    private let saveDelay: TimeInterval
    /// Used only on `ioQueue`.
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let ioQueue = DispatchQueue(label: "edison.history.store", qos: .utility)

    // State below is read and written only on `ioQueue`.
    private var pendingSnapshot: HistorySnapshot?
    private var pendingGeneration = 0
    private var loadHealth: HistoryLoadResult.Health?

    /// Test seams, called on `ioQueue`: `onEncode` gets whether encoding ran on the main thread, `onWrite` follows
    /// each write to disk.
    var onEncode: ((_ isMainThread: Bool) -> Void)?
    var onWrite: (() -> Void)?

    init(
        storageDirectory: URL? = nil,
        fileManager: FileManager = .default,
        saveDelay: TimeInterval = HistoryStore.defaultSaveDelay
    ) {
        let directory = storageDirectory ?? Self.storageDirectory
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("history.json")
        self.saveDelay = saveDelay
    }

    func loadAsync(_ completion: @escaping ([ClipboardItem], [ItemCollection]) -> Void) {
        loadAsync { result in completion(result.items, result.collections) }
    }

    func loadAsync(_ completion: @escaping (HistoryLoadResult) -> Void) {
        let signposter = Log.performance
        let state = signposter.beginInterval("History Load")
        ioQueue.async { [weak self] in
            guard let self else { return }
            let result = self.readHistory()
            self.loadHealth = result.health
            DispatchQueue.main.async {
                signposter.endInterval("History Load", state)
                completion(result)
            }
        }
    }

    func load() -> ([ClipboardItem], [ItemCollection]) {
        let result = loadWithHealth()
        return (result.items, result.collections)
    }

    func loadWithHealth() -> HistoryLoadResult {
        ioQueue.sync {
            let result = readHistory()
            loadHealth = result.health
            return result
        }
    }

    /// Queues `items` and `collections` to be written. The arrays are copy-on-write values, so this costs the caller
    /// no encoding and no copying.
    func save(items: [ClipboardItem], collections: [ItemCollection]) {
        let snapshot = HistorySnapshot(items: items, collections: collections)
        ioQueue.async { [self] in
            pendingSnapshot = snapshot
            pendingGeneration &+= 1
            let generation = pendingGeneration
            ioQueue.asyncAfter(deadline: .now() + saveDelay) { [self] in
                // A later save rescheduled the write, or a flush already wrote it.
                guard generation == pendingGeneration else { return }
                writePending()
            }
        }
    }

    /// Writes any pending snapshot now and returns once it's on disk.
    func flush() {
        ioQueue.sync { writePending() }
    }

    func waitUntilIdle() {
        flush()
    }

    /// On `ioQueue` only.
    private func writePending() {
        guard let snapshot = pendingSnapshot else { return }
        pendingSnapshot = nil
        // Never rewrite a file that wasn't fully read, even when the first caller only saves.
        if loadHealth == nil { loadHealth = readHistory().health }
        guard loadHealth == .complete else { return }
        let signposter = Log.performance
        let state = signposter.beginInterval("History Save")
        defer { signposter.endInterval("History Save", state) }

        onEncode?(Thread.isMainThread)
        let data: Data
        do {
            data = try encoder.encode(snapshot)
        } catch {
            Log.store.error("HistoryStore: failed to encode snapshot – \(error.localizedDescription)")
            return
        }
        do {
            try data.write(to: fileURL, options: [.atomic])
            onWrite?()
        } catch {
            Log.store.error("HistoryStore: save failed – \(error.localizedDescription)")
        }
    }

    /// On ioQueue only. Failed reads and partial decodes leave the exact original bytes in place.
    private func readHistory() -> HistoryLoadResult {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A broken symlink is an existing entry, not permission to start a fresh history.
            let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path)) != nil
            return .init(items: [], collections: [], health: isLink ? .unreadable : .complete)
        } catch {
            Log.store.error("HistoryStore: cannot read history; saving disabled")
            return .init(items: [], collections: [], health: .unreadable)
        }

        if let snapshot = try? decoder.decode(HistorySnapshot.self, from: data) {
            return .init(items: snapshot.items, collections: snapshot.collections, health: .complete)
        }
        if let legacyItems = try? decoder.decode([ClipboardItem].self, from: data) {
            return .init(items: legacyItems, collections: [], health: .complete)
        }
        if let snapshot = try? decoder.decode(RecoverableHistorySnapshot.self, from: data) {
            return .init(items: snapshot.items, collections: snapshot.collections, health: .partial)
        }
        if let legacyItems = try? decoder.decode([RecoverableEntry<ClipboardItem>].self, from: data) {
            return .init(items: legacyItems.compactMap(\.value), collections: [], health: .partial)
        }
        Log.store.error("HistoryStore: cannot decode history; saving disabled")
        return .init(items: [], collections: [], health: .unreadable)
    }
}
