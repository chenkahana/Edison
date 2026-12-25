import AppKit
import Testing
@testable import Edison

@MainActor
struct EditedScreenshotExportTests {
    private final class EncodeProbe: @unchecked Sendable {
        let closed = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var observations: [(offMain: Bool, editorWasResponsive: Bool)] = []

        func encode(_ input: ScreenshotPNGJob.Input) throws -> Data {
            // The export must return and let the main actor run before the encoder finishes. This
            // also catches a pasteboard write that accidentally asks for the promised PNG eagerly.
            let responsive = closed.wait(timeout: .now() + 5) == .success
            lock.withLock { observations.append((!Thread.isMainThread, responsive)) }
            return try input.encode()
        }

        var allOffMainAndResponsive: Bool {
            lock.withLock { observations.allSatisfy { $0.offMain && $0.editorWasResponsive } }
        }
        var count: Int { lock.withLock { observations.count } }
    }

    @Test("Edited 5120×2880 Copy serves an immediate paste; Save reuses one off-main encoding", .timeLimit(.minutes(1)))
    func edited5KCopyAndSave() async throws {
        let width = 5120, height = 2880
        let fixture = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        fixture.setFillColor(CGColor(gray: 1, alpha: 1))
        fixture.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let base = try #require(fixture.makeImage())
        let inputPNG = try #require(ImageProcessing.pngData(base))
        let session = ScreenshotSession(draft: ScreenshotDraft(baseImageData: inputPNG, fileNameHint: "5K edited fixture"))
        let text = ScreenshotAnnotation(kind: .text, rect: CGRect(x: 300, y: 1430, width: 800, height: 160),
                                        text: "5K note", fontSize: 112)
        session.commit(snapshot: .init(cropRect: nil, annotations: [text]))

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("previous clipboard", forType: .string)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clipboard = ClipboardCoordinator(historyStore: HistoryStore(storageDirectory: directory),
            clipboardMonitor: ClipboardMonitor(pasteboard: pasteboard, sourceApplicationProvider: { nil }),
            pasteboard: pasteboard)
        var errors: [String] = []
        var items: [ClipboardItem] = []
        var savedImages: [ClipboardImageData] = []
        var closes = 0
        defer {
            for image in savedImages {
                ImageStore.delete(relativePath: image.imagePath)
                ImageStore.delete(relativePath: image.thumbnailPath)
            }
        }
        let coordinator = CaptureCoordinator(captureEngine: CaptureEngine(), windowRouter: nil,
            addToHistory: { items.insert($0, at: 0) }, historyItems: { items }, setHistoryItems: { items = $0 },
            currentSettings: {
                var settings = AppSettings.default
                settings.editor.closeAfterCopySave = false
                return settings
            }, closeEditor: { closes += 1 }, presentError: { _, title in errors.append(title) })
        coordinator.activeScreenshotSession = session
        coordinator.publishEditorCopy = { clipboard.writeScreenshotToClipboard($0) }
        let probe = EncodeProbe()
        coordinator.encodeEditorPNG = { try probe.encode($0) }

        let copy = try #require(coordinator.exportEditorScreenshot(session, copy: true, closeAfterwards: true))
        #expect(coordinator.editorExportInProgress)
        #expect(pasteboard.types?.contains(.png) == true)
        #expect(pasteboard.types?.contains(.string) == false)
        // Make a newer edit before the first export finishes. It must not be marked saved or closed.
        var newer = session.currentSnapshot
        newer.annotations.append(.init(kind: .rectangle, rect: CGRect(x: 500, y: 100, width: 60, height: 80)))
        session.commit(snapshot: newer)
        probe.closed.signal()
        let pastedPNG = try #require(pasteboard.data(forType: .png))
        await copy.value
        #expect(session.hasUnsavedChanges)
        #expect(closes == 0)
        #expect(items.count == 1)
        let originalID = try #require(items.first?.id)
        if case let .image(image)? = items.first?.payload {
            savedImages.append(image)
            #expect(try ImageStore.load(relativePath: image.imagePath) == pastedPNG)
            #expect(ImageStore.pixelSize(relativePath: image.thumbnailPath)?.width == 200)
        } else {
            Issue.record("Copy did not produce an image history item")
        }
        let pasted = try #require(NSBitmapImageRep(data: pastedPNG))
        #expect(pasted.pixelsWide == width && pasted.pixelsHigh == height)
        let hasAnnotationInk = stride(from: 300, to: 800, by: 4).contains { x in
            stride(from: 1200, to: 1650, by: 4).contains { y in
                guard let color = pasted.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return color.greenComponent < 0.85 || color.blueComponent < 0.85
            }
        }
        #expect(hasAnnotationInk)

        let destination = directory.appendingPathComponent("edited.png")
        let save = try #require(coordinator.exportEditorScreenshot(session, destination: destination))
        #expect(coordinator.editorExportInProgress)
        probe.closed.signal()
        await save.value
        let onDisk = try Data(contentsOf: destination)
        let saved = try #require(NSBitmapImageRep(data: onDisk))
        #expect(saved.pixelsWide == width && saved.pixelsHigh == height)
        #expect(!session.hasUnsavedChanges)
        #expect(items.map(\.id) == [originalID])
        if case let .image(image)? = items.first?.payload {
            savedImages.append(image)
            #expect(try ImageStore.load(relativePath: image.imagePath) == onDisk)
        } else {
            Issue.record("Save did not update the image history item")
        }
        #expect(pasteboard.data(forType: .png) == pastedPNG)
        #expect(errors.isEmpty)
        #expect(probe.count == 2)
        #expect(probe.allOffMainAndResponsive)
        #expect(!coordinator.editorExportInProgress)
    }
}
