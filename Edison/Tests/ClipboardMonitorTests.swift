import AppKit
import Foundation
import Testing
@testable import Edison

/// What `ClipboardMonitor` records from a private pasteboard, one test per way a copy used to be lost.
@MainActor
@Suite("Clipboard monitor", .serialized)
struct ClipboardMonitorTests {
    private final class Harness {
        let pasteboard = NSPasteboard.withUniqueName()
        let directory: URL
        let representations: ClipboardRepresentationStore
        let monitor: ClipboardMonitor
        let coordinator: ClipboardCoordinator
        var items: [ClipboardItem] = []

        static func temporaryDirectory() -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent("EdisonMonitorTests-\(UUID().uuidString)", isDirectory: true)
        }

        @MainActor init(directory: URL? = nil, onItemProcessed: ((ClipboardItem) -> Void)? = nil) {
            let root = directory ?? Self.temporaryDirectory()
            self.directory = root
            representations = ClipboardRepresentationStore(
                directoryURL: root.appendingPathComponent("representations", isDirectory: true)
            )
            monitor = ClipboardMonitor(
                pasteboard: pasteboard,
                representationStore: representations,
                sourceApplicationProvider: { nil },
                onItemProcessed: onItemProcessed
            )
            coordinator = ClipboardCoordinator(
                historyStore: HistoryStore(storageDirectory: root.appendingPathComponent("history", isDirectory: true)),
                clipboardMonitor: monitor,
                representationStore: representations,
                pasteboard: pasteboard
            )
            monitor.start { [unowned self] in items.append($0) }
        }

        deinit {
            monitor.stop()
            for case let .image(image) in items.map(\.payload) {
                ImageStore.delete(relativePath: image.imagePath)
                ImageStore.delete(relativePath: image.thumbnailPath)
            }
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }

        @MainActor func waitForItems(_ count: Int, seconds: Double = 60) async {
            let deadline = Date.now.addingTimeInterval(seconds)
            while items.count < count, Date.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        }

        @MainActor func copy(_ text: String) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    private func imageData(_ type: NSBitmapImageRep.FileType, width: Int = 40, height: Int = 20) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: type, properties: [:]))
    }

    @Test("A file copied in Finder is a file, although Finder also writes its name as text")
    func finderFile() async {
        let harness = Harness()
        let item = NSPasteboardItem()
        item.setString(URL(fileURLWithPath: "/etc/hosts").absoluteString, forType: .fileURL)
        item.setString("hosts", forType: .string)
        harness.pasteboard.clearContents()
        harness.pasteboard.writeObjects([item])
        harness.monitor.checkForChanges()
        await harness.waitForItems(1)
        #expect(harness.items.map(\.payload) == [.fileURL(URL(fileURLWithPath: "/etc/hosts"))])
    }

    @Test("Several copied files stay together, paste together and survive a save")
    func severalFiles() async throws {
        let harness = Harness()
        let urls = ["/etc/hosts", "/etc/passwd", "/etc/shells"].map { URL(fileURLWithPath: $0) }
        harness.pasteboard.clearContents()
        harness.pasteboard.writeObjects(urls.map { $0 as NSURL })
        harness.monitor.checkForChanges()
        await harness.waitForItems(1)
        let item = try #require(harness.items.first)
        #expect(item.fileURLs == urls)
        #expect(item.fileTitle == "hosts and 2 more")

        let decoded = try JSONDecoder().decode(ClipboardItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.fileURLs == urls)

        harness.pasteboard.clearContents()
        #expect(harness.coordinator.writeItemToClipboard(item))
        #expect(harness.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] == urls)
    }

    @Test("History saved before several files were kept still loads")
    func olderFileItem() throws {
        let item = ClipboardItem(payload: .fileURL(URL(fileURLWithPath: "/etc/hosts")))
        let json = try JSONEncoder().encode(item)
        #expect(!String(decoding: json, as: UTF8.self).contains("otherFileURLs"))
        #expect(try JSONDecoder().decode(ClipboardItem.self, from: json).fileURLs.count == 1)
    }

    @Test("An image is recorded whichever common format it was copied in", arguments: [
        (NSBitmapImageRep.FileType.png, "public.png"),
        (.jpeg, "public.jpeg"),
        (.gif, "com.compuserve.gif"),
        (.bmp, "com.microsoft.bmp"),
        (.tiff, "public.tiff")
    ])
    func imageFormats(type: NSBitmapImageRep.FileType, identifier: String) async throws {
        let harness = Harness()
        let item = NSPasteboardItem()
        item.setData(try imageData(type), forType: .init(identifier))
        harness.pasteboard.clearContents()
        harness.pasteboard.writeObjects([item])
        harness.monitor.checkForChanges()
        await harness.waitForItems(1)
        guard case .image = harness.items.first?.payload else {
            Issue.record("\(identifier) was not recorded as an image")
            return
        }
    }

    @Test("A file next to its own image, as screenshot tools write, is the image")
    func fileWithImage() async throws {
        let harness = Harness()
        let item = NSPasteboardItem()
        item.setString("file:///tmp/shot.png", forType: .fileURL)
        item.setData(try imageData(.png), forType: .png)
        harness.pasteboard.clearContents()
        harness.pasteboard.writeObjects([item])
        harness.monitor.checkForChanges()
        await harness.waitForItems(1)
        guard case .image = harness.items.first?.payload else {
            Issue.record("Expected an image")
            return
        }
    }

    @Test("A copy written after the clipboard was cleared is still recorded")
    func lateWrite() async {
        let harness = Harness()
        harness.pasteboard.clearContents()
        harness.monitor.checkForChanges()
        try? await Task.sleep(for: .milliseconds(200))
        harness.pasteboard.setString("late", forType: .string)
        await harness.waitForItems(1)
        #expect(harness.items.map(\.payload) == [.text("late")])
    }

    @Test("A private marker added late keeps the copy out of history")
    func lateConcealedMarker() async {
        let harness = Harness()
        harness.pasteboard.clearContents()
        harness.monitor.checkForChanges()
        harness.pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        harness.pasteboard.setString("secret", forType: .string)
        await harness.waitForItems(1, seconds: 1.5)
        #expect(harness.items.isEmpty)
    }

    @Test("Copying again while a large image is processed keeps both, in order")
    func copyDuringSlowImage() async throws {
        let harness = Harness()
        harness.pasteboard.clearContents()
        harness.pasteboard.setData(try imageData(.tiff, width: 5_000, height: 3_000), forType: .tiff)
        harness.monitor.readUnrecordedChange()
        harness.copy("right after")
        harness.monitor.checkForChanges()
        await harness.waitForItems(2, seconds: 30)
        #expect(harness.items.count == 2)
        if case .image = harness.items.first?.payload {} else { Issue.record("The image must come first") }
        #expect(harness.items.last?.payload == .text("right after"))
    }

    @Test("Pasting as plain text right after copying records the original first")
    func plainTextRightAfterCopy() async {
        let harness = Harness()
        harness.copy("fresh copy")
        #expect(harness.coordinator.rewriteClipboardAsPlainText())
        await harness.waitForItems(1)
        #expect(harness.items.map(\.payload) == [.text("fresh copy")])
    }

    @Test("Pasting an older item right after copying records the new copy first")
    func pasteOlderRightAfterCopy() async {
        let harness = Harness()
        harness.copy("newest")
        #expect(harness.coordinator.writeItemToClipboard(ClipboardItem(payload: .text("older"))))
        await harness.waitForItems(1)
        #expect(harness.items.map(\.payload) == [.text("newest")])
        #expect(harness.pasteboard.string(forType: .string) == "older")
    }

    @Test("Edison's own screenshot is copied but not recorded again")
    func ownScreenshot() async throws {
        let harness = Harness()
        let png = try imageData(.png)
        harness.coordinator.writeScreenshotToClipboard(png)
        #expect(harness.pasteboard.data(forType: .png) == png)
        await harness.waitForItems(1, seconds: 1.5)
        #expect(harness.items.isEmpty)
    }

    @Test("Something copied while paused is not recorded on resume")
    func pausedCopy() async {
        let harness = Harness()
        harness.monitor.isPaused = true
        harness.copy("secret")
        harness.monitor.isPaused = false
        await harness.waitForItems(1, seconds: 1.5)
        #expect(harness.items.isEmpty)
        harness.copy("after")
        await harness.waitForItems(1)
        #expect(harness.items.map(\.payload) == [.text("after")])
    }

    private final class ProcessedItemProbe {
        private let ready = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var items: [ClipboardItem] = []

        func record(_ item: ClipboardItem) {
            lock.withLock { items.append(item) }
            ready.signal()
        }

        func next() -> ClipboardItem? {
            guard ready.wait(timeout: .now() + .seconds(30)) == .success else { return nil }
            return lock.withLock { items.removeFirst() }
        }
    }

    @Test("A copy still being processed when the history is paused is dropped with its files", arguments: [true, false])
    func pausedDuringProcessing(resumes: Bool) async throws {
        let directory = Harness.temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let processed = ProcessedItemProbe()
        let harness = Harness(directory: directory, onItemProcessed: processed.record)
        harness.coordinator.startMonitor()

        func runQueuedDelivery() async {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            harness.representations.waitUntilIdle()
        }

        func pauseAndRunQueuedDelivery() async {
            harness.monitor.isPaused = true
            if resumes { harness.monitor.isPaused = false }
            await runQueuedDelivery()
            #expect(harness.coordinator.historyItems.isEmpty)
            // For the non-resuming case, resume only after the stale delivery has run while paused.
            harness.monitor.isPaused = false
        }

        let html = Data("<b>secret</b>".utf8)
        let rich = NSPasteboardItem()
        try #require(rich.setData(html, forType: .html))
        try #require(rich.setData(Data("secret".utf8), forType: .string))
        harness.pasteboard.clearContents()
        try #require(harness.pasteboard.writeObjects([rich]))
        harness.monitor.checkForChanges()
        // This synchronous wait holds main until the worker has saved its files and enqueued delivery.
        let text = try #require(processed.next(), "Rich text worker did not queue delivery")
        let sidecars = try #require(text.textRepresentations?.storedRepresentations)
        let sidecar = try #require(sidecars.first { $0.typeIdentifier == NSPasteboard.PasteboardType.html.rawValue })
        #expect(try harness.representations.load(sidecar) == html)
        await pauseAndRunQueuedDelivery()
        let representationsDirectory = directory.appendingPathComponent("representations", isDirectory: true)
        for sidecar in sidecars {
            #expect(!FileManager.default.fileExists(atPath: representationsDirectory.appendingPathComponent(sidecar.relativePath).path))
        }

        let png = try imageData(.png)
        harness.pasteboard.clearContents()
        try #require(harness.pasteboard.setData(png, forType: .png))
        harness.monitor.checkForChanges()
        let item = try #require(processed.next(), "Image worker did not queue delivery")
        guard case let .image(image) = item.payload else {
            Issue.record("Expected the worker to produce an image")
            return
        }
        defer {
            ImageStore.delete(relativePath: image.imagePath)
            ImageStore.delete(relativePath: image.thumbnailPath)
        }
        // The payload names this capture's files directly. Thumbnail dimensions need not match the original.
        #expect(try ImageStore.load(relativePath: image.imagePath) == png)
        #expect(NSBitmapImageRep(data: try ImageStore.load(relativePath: image.thumbnailPath)) != nil)
        await pauseAndRunQueuedDelivery()
        for path in [image.imagePath, image.thumbnailPath] {
            #expect(!FileManager.default.fileExists(atPath: ImageStore.imagesDirectoryURL.appendingPathComponent(path).path))
        }

        harness.copy("after")
        harness.monitor.checkForChanges()
        _ = try #require(processed.next(), "Post-resume worker did not queue delivery")
        await runQueuedDelivery()
        #expect(harness.coordinator.historyItems.map(\.payload) == [.text("after")])
    }

    @Test("A pause is remembered, and Restore Defaults doesn't end it")
    func pauseIsRemembered() {
        let (suiteName, defaults) = makeTestDefaults(label: "ClipboardMonitor.Pause")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        SettingsStore(defaults: defaults).isHistoryPaused = true
        SettingsStore(defaults: defaults).save(.default)
        #expect(SettingsStore(defaults: defaults).isHistoryPaused)
    }

    @Test("Text is the same only when its bytes are")
    func textIdentity() {
        func same(_ a: String, _ b: String) -> Bool {
            ClipboardItem(payload: .text(a)).hasSameClipboardIdentity(as: ClipboardItem(payload: .text(b)))
        }
        #expect(same("café", "café"))
        #expect(same("", ""))
        #expect(!same("cafe\u{301}", "caf\u{e9}"))
        #expect(!same("abc", "abd"))
        #expect(same("bridged שלום" as NSString as String, "bridged שלום"))
    }

    @Test("Adding a large text to a full history is quick", .timeLimit(.minutes(1)))
    func largeText() async throws {
        let harness = Harness()
        harness.coordinator.setHistoryItems((0..<200).map { ClipboardItem(payload: .text("item \($0)")) })
        harness.copy(String(repeating: "Lorem ipsum שלום 😀 \n", count: 250_000))
        harness.monitor.checkForChanges()
        await harness.waitForItems(1)
        let item = try #require(harness.items.first)
        let elapsed = ContinuousClock().measure { harness.coordinator.addToHistory(item) }
        #expect(elapsed < .milliseconds(200), "took \(elapsed)")
    }

    @Test("Files next to an image: one broken image falls back to its file, and several files stay files")
    func filesWithImages() async throws {
        let hosts = URL(fileURLWithPath: "/etc/hosts"), shells = URL(fileURLWithPath: "/etc/shells")
        for (urls, image) in [([hosts], Data([1, 2])), ([hosts, shells], try imageData(.png))] {
            let harness = Harness()
            let items = urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            }
            items[0].setData(image, forType: .png)
            harness.pasteboard.clearContents()
            harness.pasteboard.writeObjects(items)
            harness.monitor.checkForChanges()
            await harness.waitForItems(1)
            #expect(harness.items.map(\.fileURLs) == [urls])
        }
    }

    @Test("Replacing the clipboard doesn't wait for an app that is slow to hand over its copy")
    func slowOwner() async {
        final class Slow: NSObject, NSPasteboardItemDataProvider {
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
                item.setString("late", forType: type)
            }
        }
        // The provider lives in this process and answers on the main thread, which is the one waiting.
        let harness = Harness(), slow = Slow(), item = NSPasteboardItem()
        item.setDataProvider(slow, forTypes: [.string])
        harness.pasteboard.clearContents()
        harness.pasteboard.writeObjects([item])
        let start = ContinuousClock.now
        harness.monitor.readUnrecordedChange()
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
