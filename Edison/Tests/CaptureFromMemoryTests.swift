import AppKit
import Testing
@testable import Edison

/// A capture is shown from the pixels in memory; its PNG, history item and clipboard copy follow.
@MainActor
@Suite("Capture shown from memory", .serialized)
struct CaptureFromMemoryTests {
    private final class Recorder {
        var items: [ClipboardItem] = []
        var copied: [Data] = []
        var errors: [String] = []
        var closes = 0
    }

    private func makeCoordinator(_ recorder: Recorder) -> CaptureCoordinator {
        let coordinator = CaptureCoordinator(
            captureEngine: CaptureEngine(),
            windowRouter: nil,
            addToHistory: { recorder.items.insert($0, at: 0) },
            writeToClipboard: { recorder.copied.append($0) },
            historyItems: { recorder.items },
            setHistoryItems: { recorder.items = $0 },
            currentSettings: {
                var settings = AppSettings.default
                settings.capture.openEditorAfterCapture = false
                settings.capture.defaultResult = .copyAndOpenEditor
                settings.editor.closeAfterCopySave = true
                return settings
            },
            closeEditor: { recorder.closes += 1 },
            presentError: { recorder.errors.append($1) }
        )
        coordinator.reduceMotion = { true }
        return coordinator
    }

    private func gradient(width: Int = 60, height: Int = 40) throws -> CGImage {
        let context = try makeContext(width: width, height: height)
        for x in 0..<width {
            context.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(width), green: 0.4, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: height / 2 + x % 7))
        }
        return try #require(context.makeImage())
    }

    private func makeContext(width: Int, height: Int) throws -> CGContext {
        try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    private func cleanUp(_ recorder: Recorder) {
        for case let .image(image) in recorder.items.map(\.payload) {
            ImageStore.delete(relativePath: image.imagePath)
            ImageStore.delete(relativePath: image.thumbnailPath)
        }
    }

    /// A capture whose PNG isn't encoded until `thumbnailShown` is signalled. A failed first encode is repaired
    /// without an error, so running out of time has to be recorded here. Other suites can hold the main thread for
    /// half a minute.
    private func heldCapture(until thumbnailShown: DispatchSemaphore) throws -> CapturedImage {
        CapturedImage(try gradient(), pointSize: CGSize(width: 30, height: 20)) { input in
            guard thumbnailShown.wait(timeout: .now() + 120) == .success else {
                Issue.record("The capture waited for its PNG before it was shown or opened")
                throw CocoaError(.fileWriteUnknown)
            }
            return try input.encode()
        }
    }

    @Test("The thumbnail doesn't wait for the PNG, and the capture is saved and copied once")
    func thumbnailFirst() async throws {
        let recorder = Recorder()
        defer { cleanUp(recorder) }
        let coordinator = makeCoordinator(recorder)
        let thumbnailShown = DispatchSemaphore(value: 0)
        var savedWhenShown: Int?
        var sizeWhenShown: CGSize?
        coordinator.showThumbnail = { session, _, _ in
            savedWhenShown = recorder.items.count
            sizeWhenShown = session.decodedImage?.size
            thumbnailShown.signal()
        }

        await coordinator.handleCaptureResult(
            .captured(try heldCapture(until: thumbnailShown), displayID: nil, rect: nil)
        )

        #expect(savedWhenShown == 0)
        #expect(sizeWhenShown == CGSize(width: 30, height: 20))
        #expect(recorder.items.count == 1)
        #expect(recorder.copied.count == 1)
        #expect(recorder.errors.isEmpty)
        #expect(recorder.closes == 1)
        let session = try #require(coordinator.activeScreenshotSession)
        #expect(session.committedItemID == recorder.items.first?.id)
        #expect(!session.hasUnsavedChanges)
        #expect(recorder.copied.first == session.draft.baseImageData)
    }

    @Test("An editor opened from the thumbnail before the save ends stays open and belongs to the saved item")
    func openedBeforeSaved() async throws {
        let recorder = Recorder()
        defer { cleanUp(recorder) }
        let coordinator = makeCoordinator(recorder)
        let thumbnailShown = DispatchSemaphore(value: 0)
        coordinator.showThumbnail = { session, _, _ in
            coordinator.openEditor(for: session.duplicateForEditing(), from: .thumbnail)
            thumbnailShown.signal()
        }

        await coordinator.handleCaptureResult(
            .captured(try heldCapture(until: thumbnailShown), displayID: nil, rect: nil)
        )

        #expect(recorder.items.count == 1)
        #expect(recorder.closes == 0)
        let open = try #require(coordinator.activeScreenshotSession)
        #expect(open.committedItemID == recorder.items.first?.id)
        #expect(!open.hasUnsavedChanges)
    }

    @Test("A capture whose first PNG fails is encoded again and still saved")
    func encoderFailure() async throws {
        let recorder = Recorder()
        defer { cleanUp(recorder) }
        let coordinator = makeCoordinator(recorder)
        let capture = CapturedImage(try gradient(), pointSize: CGSize(width: 30, height: 20)) { _ in
            throw CocoaError(.fileWriteUnknown)
        }

        await coordinator.handleCaptureResult(.captured(capture, displayID: nil, rect: nil))

        #expect(recorder.items.count == 1)
        #expect(recorder.errors.isEmpty)
        let png = try #require(recorder.copied.first)
        let copied = try #require(NSImage(data: png))
        // PNG stores the size as a whole number of pixels per metre.
        #expect(copied.size.width.rounded() == 30)
        #expect(copied.size.height.rounded() == 20)
    }

    @Test("The copy of a cropped area has the same pixels")
    func detachedCopy() throws {
        let area = try #require(try gradient().cropping(to: CGRect(x: 11, y: 7, width: 23, height: 17)))
        let copy = ImageProcessing.detachedCopy(of: area)
        #expect(copy.width == 23)
        #expect(copy.height == 17)
        #expect(try pixels(copy) == pixels(area))
    }

    @Test("The copy for showing is in the display's colours and looks the same")
    func copyForShowing() throws {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let source = try gradient()
        let copy = ImageProcessing.detachedCopy(of: source, displaySpace: p3)
        #expect(copy.colorSpace?.name == p3.name)
        #expect(copy.width == source.width && copy.height == source.height)
        // Checked as stored. Converting back to sRGB to compare would magnify the rounding of dark colours.
        let before = [UInt8](try pixels(source))
        let stored = [UInt8](try #require(copy.dataProvider?.data) as Data)
        var checked = 0, furthest = 0.0
        for pixel in 0..<copy.width * copy.height where before[pixel * 4 + 3] == 255 {
            let rgb = before[pixel * 4..<pixel * 4 + 3].map { CGFloat($0) / 255 }
            let exact = try #require(CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
                .converted(to: p3, intent: .defaultIntent, options: nil)?.components)
            let offset = pixel / copy.width * copy.bytesPerRow + pixel % copy.width * 4 // blue, green, red, alpha
            for channel in 0..<3 {
                furthest = max(furthest, abs(Double(exact[channel]) * 255 - Double(stored[offset + 2 - channel])))
            }
            checked += 1
        }
        #expect(checked >= copy.width * copy.height / 2)
        #expect(furthest <= 1)
    }

    @Test("The thumbnail gets a picture of its own, and the session keeps the captured pixels")
    func shownImage() async throws {
        let recorder = Recorder()
        defer { cleanUp(recorder) }
        let coordinator = makeCoordinator(recorder)
        let source = try gradient()
        var shownSize: CGSize?
        var keepsCapture = false
        coordinator.showThumbnail = { session, _, _ in
            shownSize = session.shownImage?.size
            let decoded = session.decodedImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            keepsCapture = decoded?.colorSpace == source.colorSpace && decoded?.width == source.width
        }

        await coordinator.handleCaptureResult(
            .captured(CapturedImage(source, pointSize: CGSize(width: 30, height: 20)), displayID: nil, rect: nil)
        )

        #expect(shownSize == CGSize(width: 30, height: 20))
        #expect(keepsCapture)
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try makeContext(width: image.width, height: image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
    }
}
