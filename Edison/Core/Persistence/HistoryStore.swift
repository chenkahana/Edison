import Foundation
import OSLog

private struct HistorySnapshot: Codable {
    let items: [ClipboardItem]
    let collections: [ItemCollection]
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
        let signposter = Log.performance
        let state = signposter.beginInterval("History Load")
        ioQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.loadSync()
            DispatchQueue.main.async {
                signposter.endInterval("History Load", state)
                completion(snapshot.items, snapshot.collections)
            }
        }
    }

    func load() -> ([ClipboardItem], [ItemCollection]) {
        let snapshot = loadSync()
        return (snapshot.items, snapshot.collections)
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

    private func loadSync() -> HistorySnapshot {
        guard let data = try? Data(contentsOf: fileURL) else {
            // Unreadable is not the same as missing: the next save must not replace it.
            if FileManager.default.fileExists(atPath: fileURL.path) { quarantineCorruptFile() }
            return HistorySnapshot(items: [], collections: [])
        }

        do {
            return try decoder.decode(HistorySnapshot.self, from: data)
        } catch {
            // Backward compatibility for older versions that stored only clipboard items.
            if let legacyItems = try? decoder.decode([ClipboardItem].self, from: data) {
                return HistorySnapshot(items: legacyItems, collections: [])
            }

            quarantineCorruptFile()
            return HistorySnapshot(items: [], collections: [])
        }
    }

    /// A history that couldn't be loaded was set aside. It still refers to image and rich text files.
    var hasQuarantinedHistory: Bool {
        let files = (try? FileManager.default.contentsOfDirectory(
            atPath: fileURL.deletingLastPathComponent().path
        )) ?? []
        return files.contains { $0.hasPrefix("history.corrupt") }
    }

    private func quarantineCorruptFile() {
        let brokenURL = fileURL.deletingPathExtension().appendingPathExtension("corrupt.json")
        try? FileManager.default.removeItem(at: brokenURL)
        try? FileManager.default.moveItem(at: fileURL, to: brokenURL)
    }
}
