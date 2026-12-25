import Foundation
import OSLog

private struct HistorySnapshot: Codable {
    let items: [ClipboardItem]
    let collections: [ItemCollection]
}

/// Decodes to nil instead of throwing, so one entry can't take the others down with it.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) { value = try? Value(from: decoder) }
}

private struct LenientHistorySnapshot: Decodable {
    let items: [Lenient<ClipboardItem>]
    let collections: [Lenient<ItemCollection>]?
}

/// What was wrong with `history.json` at launch.
struct HistoryLoadProblem: Equatable {
    /// Whether the readable entries were kept.
    let keptSome: Bool
    /// The original file, kept as it was. Nil when it couldn't be backed up, which turns saving off.
    let backupURL: URL?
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
    /// Off when the file couldn't be read or backed up: writing would destroy it.
    private var canSave = true

    /// Set before `load` returns or `loadAsync` calls back.
    private(set) var loadProblem: HistoryLoadProblem?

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
            let snapshot = self.loadOnQueue()
            DispatchQueue.main.async {
                signposter.endInterval("History Load", state)
                completion(snapshot.items, snapshot.collections)
            }
        }
    }

    func load() -> ([ClipboardItem], [ItemCollection]) {
        let snapshot = ioQueue.sync { loadOnQueue() }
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
        guard canSave else { return }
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

    /// On `ioQueue` only.
    private func loadOnQueue() -> HistorySnapshot {
        let empty = HistorySnapshot(items: [], collections: [])
        deleteOldBackups()
        guard let data = try? Data(contentsOf: fileURL) else {
            // Unreadable is not the same as missing: the next save must not replace it.
            if FileManager.default.fileExists(atPath: fileURL.path) { backUp(keptSome: false) }
            return empty
        }

        if let snapshot = try? decoder.decode(HistorySnapshot.self, from: data) { return snapshot }
        // Older versions stored only clipboard items.
        if let items = try? decoder.decode([ClipboardItem].self, from: data) {
            return HistorySnapshot(items: items, collections: [])
        }

        let readable: HistorySnapshot
        if let snapshot = try? decoder.decode(LenientHistorySnapshot.self, from: data) {
            readable = HistorySnapshot(
                items: snapshot.items.compactMap(\.value),
                collections: snapshot.collections?.compactMap(\.value) ?? []
            )
        } else if let items = try? decoder.decode([Lenient<ClipboardItem>].self, from: data) {
            readable = HistorySnapshot(items: items.compactMap(\.value), collections: [])
        } else {
            backUp(keptSome: false)
            return empty
        }

        backUp(keptSome: true)
        // Written now, so the next launch doesn't find the same problem and back it up again.
        pendingSnapshot = readable
        writePending()
        return readable
    }

    // MARK: - Backups of a history that couldn't be fully read

    private static let backupPrefix = "history.corrupt"
    /// They hold copies the user may since have deleted, so they don't stay forever.
    static let backupLifetime: TimeInterval = 30 * 86_400

    /// A history that couldn't be loaded was set aside. It still refers to image and rich text files.
    var hasQuarantinedHistory: Bool { !backups().isEmpty }

    func deleteBackups() {
        ioQueue.async { [self] in
            backups().forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }

    private func backups() -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: fileURL.deletingLastPathComponent(), includingPropertiesForKeys: [.contentModificationDateKey]
        )
        return (files ?? []).filter { $0.lastPathComponent.hasPrefix(Self.backupPrefix) }
    }

    /// Backups from before 2.7 have no date in their name, and nobody was told about them: those stay.
    private func deleteOldBackups() {
        for url in backups() where url.lastPathComponent.hasPrefix(Self.backupPrefix + "-") {
            guard let made = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  made.timeIntervalSinceNow < -Self.backupLifetime else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Moves the file aside, so even one that can't be read is kept.
    private func backUp(keptSome: Bool) {
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        let name = "\(Self.backupPrefix)-\(stamp)-\(UUID().uuidString.prefix(8)).json"
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
            // Its age counts from now, not from the last save.
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: backup.path)
            loadProblem = HistoryLoadProblem(keptSome: keptSome, backupURL: backup)
        } catch {
            Log.store.error("HistoryStore: couldn't back up the history – \(error.localizedDescription)")
            canSave = false
            loadProblem = HistoryLoadProblem(keptSome: keptSome, backupURL: nil)
        }
    }
}
