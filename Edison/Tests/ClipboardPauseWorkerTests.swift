import AppKit
import Foundation
import Testing
@testable import Edison

@MainActor
struct ClipboardPauseWorkerTests {
    private final class WorkerGate: @unchecked Sendable {
        private let lock = NSLock()
        private var heldItem: ClipboardItem?
        let release = DispatchSemaphore(value: 0)

        var item: ClipboardItem? { lock.withLock { heldItem } }

        func hold(_ item: ClipboardItem) {
            guard item.payload == .text("before pause") else { return }
            lock.withLock { heldItem = item }
            _ = release.wait(timeout: .now() + 10)
        }
    }

    @Test("An in-flight clipboard item is discarded when Pause interrupts it", .timeLimit(.minutes(1)),
          arguments: [false, true])
    func workerCannotPublishAfterPause(resumeBeforeWorkerFinishes: Bool) async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let representations = root.appendingPathComponent("representations")
        let store = ClipboardRepresentationStore(directoryURL: representations)
        let gate = WorkerGate()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, representationStore: store,
            sourceApplicationProvider: { nil }, afterMaterializingItem: { gate.hold($0) })
        let coordinator = ClipboardCoordinator(historyStore: HistoryStore(storageDirectory: root),
            clipboardMonitor: monitor, representationStore: store, pasteboard: pasteboard)
        defer {
            coordinator.stopMonitor()
            gate.release.signal()
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        coordinator.startMonitor()

        let rich = NSPasteboardItem()
        try #require(rich.setString("before pause", forType: .string))
        try #require(rich.setString("<b>before pause</b>", forType: .html))
        pasteboard.clearContents()
        try #require(pasteboard.writeObjects([rich]))
        monitor.checkForChanges()

        let clock = ContinuousClock()
        var deadline = clock.now.advanced(by: .seconds(5))
        while gate.item == nil, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let materialized = try #require(gate.item)
        let sidecars = try #require(materialized.textRepresentations?.storedRepresentations)
        try #require(!sidecars.isEmpty)
        for descriptor in sidecars { #expect((try? store.load(descriptor)) != nil) }
        #expect(coordinator.historyItems.isEmpty)

        monitor.isPaused = true
        if resumeBeforeWorkerFinishes { monitor.isPaused = false }
        gate.release.signal()
        deadline = clock.now.advanced(by: .seconds(5))
        while sidecars.contains(where: { (try? store.load($0)) != nil }), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        for descriptor in sidecars { #expect((try? store.load(descriptor)) == nil) }
        #expect(coordinator.historyItems.isEmpty)

        // An ordinary post-resume copy still reaches the same real history coordinator.
        monitor.isPaused = false
        pasteboard.clearContents()
        try #require(pasteboard.setString("after resume", forType: .string))
        monitor.checkForChanges()
        deadline = clock.now.advanced(by: .seconds(5))
        while coordinator.historyItems.isEmpty, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(coordinator.historyItems.map(\.payload) == [.text("after resume")])
    }
}
