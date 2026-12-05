#if EDISON_QA_ISOLATION
import AppKit
import ImageIO
import XCTest
@testable import Edison

@MainActor
final class IsolatedAcceptanceTests: XCTestCase {
    func testEDI46EditorCommitAndHistoryCopy() throws {
        let root = try XCTUnwrap(IsolatedQA.container)
        let pasteboard = IsolatedQA.pasteboard
        defer {
            pasteboard.clearContents()
            pasteboard.releaseGlobally()
        }
        let store = HistoryStore()
        let model = AppState(enableRuntimeServices: false, historyStore: store)
        XCTAssertTrue(model.historyItems.isEmpty)
        let output = try XCTUnwrap(makeFixture())
        let sentinel = "Edison synthetic sentinel"
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(sentinel, forType: .string))

        // Add to History alone must leave the clipboard unchanged.
        model.qaOpenSyntheticImage(output)
        let initial = try XCTUnwrap(model.activeScreenshotSession)
        annotate(initial)
        let beforeKeep = pasteboard.changeCount
        model.keepActiveScreenshot()
        XCTAssertEqual(pasteboard.changeCount, beforeKeep)
        XCTAssertEqual(pasteboard.string(forType: .string), sentinel)
        XCTAssertEqual(model.historyItems.count, 1)
        store.waitUntilIdle()
        // New model/editor: exercise Copy as the first commit, not as an update to the first case.
        let copyModel = AppState(enableRuntimeServices: false, historyStore: store)
        copyModel.qaOpenSyntheticImage(output)
        annotate(try XCTUnwrap(copyModel.activeScreenshotSession))
        XCTAssertTrue(copyModel.historyItems.isEmpty)

        // Do Copy and then Add to History in one session; neither commits a duplicate.
        copyModel.copyActiveScreenshot()
        let entry = try XCTUnwrap(copyModel.historyItems.first)
        let clipboardPNG = try XCTUnwrap(pasteboard.data(forType: .png))
        let beforeSecondKeep = pasteboard.changeCount
        copyModel.keepActiveScreenshot()
        XCTAssertEqual(pasteboard.changeCount, beforeSecondKeep)
        XCTAssertEqual(copyModel.historyItems.map(\.id), [entry.id])
        store.waitUntilIdle()

        // Restart storage read and reopen the saved history entry with the real editor action.
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("history.json").path))
        XCTAssertEqual(HistoryStore().load().0.map(\.id), [entry.id])
        copyModel.editImageItem(itemID: entry.id)
        let reopened = try XCTUnwrap(copyModel.activeScreenshotSession?.draft.baseImageData)
        copyModel.copyToClipboard(itemID: entry.id)
        let replayed = try XCTUnwrap(pasteboard.data(forType: .png))

        for data in [clipboardPNG, reopened, replayed] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(pixels.width, 1536)
            XCTAssertEqual(pixels.height, 1024)
            XCTAssertNotEqual(data, output)
            XCTAssertEqual(try pixelBytes(pixels), try decodePixels(clipboardPNG))
            XCTAssertNotEqual(try pixelBytes(pixels), try decodePixels(output))
        }
        print("EDI46 PASS: Add to History preserved private pasteboard; Copy then Add kept one persisted item; reopened and replayed annotated PNG matched at 1536x1024.")
    }

    func testEDI47OverlayFirstKeyRoutes() {
        let overlay = CaptureOverlayWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        XCTAssertTrue(overlay.canBecomeKey)
        XCTAssertTrue(overlay.canBecomeMain)
        XCTAssertTrue(probeIsolatedCaptureFirstKey(53, characters: "\u{1B}"), "first Esc must cancel")
        XCTAssertTrue(probeIsolatedCaptureFirstKey(49, characters: " "), "first Space must toggle to window selection")
        print("EDI47 PASS (component): overlay permits key focus and consumes one synthetic Esc or Space. Cross-app activation not exercised.")
    }

    private func annotate(_ session: ScreenshotSession) {
        let marker = ScreenshotAnnotation.rectangle(
            CGRect(x: 72, y: 84, width: 450, height: 220), style: .default
        )
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [marker]))
    }

    private func decodePixels(_ data: Data) throws -> Data {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try pixelBytes(XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    private func pixelBytes(_ image: CGImage) throws -> Data {
        let normalized = try XCTUnwrap(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        normalized.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(normalized.data), count: image.width * image.height * 4)
    }

    private func makeFixture() -> Data? {
        guard let context = CGContext(
            data: nil, width: 1536, height: 1024, bitsPerComponent: 8, bytesPerRow: 6144,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(red: 0.15, green: 0.45, blue: 0.75, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1536, height: 1024))
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
#endif
