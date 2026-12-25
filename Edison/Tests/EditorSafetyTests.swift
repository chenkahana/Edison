import AppKit
import Testing
@testable import Edison

/// Edits are never dropped without asking, and a redaction hides what is under it.
@MainActor
@Suite("Editor safety", .serialized)
struct EditorSafetyTests {
    private final class History { var items: [ClipboardItem] = [] }

    private func makeCoordinator(_ history: History) -> CaptureCoordinator {
        CaptureCoordinator(
            captureEngine: CaptureEngine(),
            windowRouter: nil,
            addToHistory: { history.items.insert($0, at: 0) },
            historyItems: { history.items },
            setHistoryItems: { history.items = $0 }
        )
    }

    private func imageData(size: Int = 40, draw: (CGContext) -> Void = { _ in }) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        draw(context)
        return try #require(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:]))
    }

    private func makeSession(_ data: Data) -> ScreenshotSession {
        ScreenshotSession(draft: ScreenshotDraft(baseImageData: data, fileNameHint: "Test"), committedSnapshot: .empty)
    }

    private func annotated(_ session: ScreenshotSession) -> ScreenshotSession {
        let mark = ScreenshotAnnotation.text("note", origin: CGPoint(x: 2, y: 2), style: .default)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [mark]))
        return session
    }

    private func cleanUp(_ history: History) {
        for case let .image(image) in history.items.map(\.payload) {
            ImageStore.delete(relativePath: image.imagePath)
            ImageStore.delete(relativePath: image.thumbnailPath)
        }
    }

    @Test("Edits that can't be saved stay open, and the user is told")
    func failedSaveKeepsEditor() throws {
        let history = History()
        let coordinator = makeCoordinator(history)
        var messages: [String] = []
        coordinator.presentError = { messages.append($1) }
        let broken = annotated(makeSession(Data([1])))
        coordinator.openEditor(for: broken)
        coordinator.openEditor(for: makeSession(try imageData()))
        #expect(coordinator.activeScreenshotSession === broken)
        #expect(broken.hasUnsavedChanges)
        #expect(messages == ["Couldn't Save Your Edits"])
    }

    @Test("Opening another image saves the open one's edits to history first")
    func replacingKeepsEdits() throws {
        let history = History()
        defer { cleanUp(history) }
        let coordinator = makeCoordinator(history)
        let first = annotated(makeSession(try imageData())), second = makeSession(try imageData())
        coordinator.openEditor(for: first)
        coordinator.openEditor(for: second)
        #expect(history.items.count == 1)
        #expect(first.committedItemID == history.items.first?.id)
        #expect(!first.hasUnsavedChanges)
        #expect(coordinator.activeScreenshotSession === second)
    }

    @Test("Saving edits this way never overwrites the item they started from")
    func originalIsKept() throws {
        let history = History()
        defer { cleanUp(history) }
        let coordinator = makeCoordinator(history)
        let session = makeSession(try imageData())
        coordinator.activeScreenshotSession = session
        coordinator.commitScreenshotSession(session, copyToClipboard: false)
        let original = try #require(history.items.first)
        coordinator.activeScreenshotSession = annotated(session)
        try coordinator.saveUnsavedEdits()
        try coordinator.saveUnsavedEdits()
        #expect(history.items.count == 2)
        #expect(history.items.contains(original))
    }

    @Test("Replacing an image without edits adds nothing to history")
    func nothingToKeep() throws {
        let history = History()
        let coordinator = makeCoordinator(history)
        coordinator.openEditor(for: makeSession(try imageData()))
        coordinator.openEditor(for: makeSession(try imageData()))
        #expect(history.items.isEmpty)
    }

    @Test("Text still being typed is kept")
    func typedTextIsKept() throws {
        let history = History()
        defer { cleanUp(history) }
        let coordinator = makeCoordinator(history)
        let session = makeSession(try imageData())
        coordinator.openEditor(for: session)
        session.textDraft = ScreenshotTextDraft(topLeft: CGPoint(x: 5, y: 30), text: "half typed")
        try coordinator.saveUnsavedEdits()
        #expect(session.currentSnapshot.annotations.map(\.text) == ["half typed"])
        #expect(session.textDraft == nil)
        #expect(history.items.count == 1)
    }

    @Test("Closing the editor asks about text still being typed")
    func closingAsks() throws {
        let app = AppState(enableRuntimeServices: false)
        let session = makeSession(try imageData())
        app.captureCoordinator.activeScreenshotSession = session
        session.textDraft = ScreenshotTextDraft(topLeft: .zero, text: "half typed")
        app.requestEditorClose()
        #expect(app.showEditorDiscardAlert)
        #expect(app.activeScreenshotSession === session)
    }

    @Test("Blank text leaves no edit behind")
    func blankText() throws {
        let session = makeSession(try imageData())
        session.textDraft = ScreenshotTextDraft(topLeft: .zero, text: "  ")
        session.commitTextDraft(style: .default)
        #expect(!session.hasUnsavedChanges)
    }

    @Test("Edit Last Screenshot keeps the edits of the capture that is already open")
    func reopeningKeepsEdits() throws {
        let history = History()
        let coordinator = makeCoordinator(history)
        let session = makeSession(try imageData())
        let copy = session.duplicateForEditing()
        coordinator.openEditor(for: annotated(session))
        coordinator.openEditor(for: copy)
        #expect(coordinator.activeScreenshotSession === session)
        #expect(history.items.isEmpty)
    }

    @Test("A redaction on a transparent image is solid and hides the marks under it")
    func redactionOnTransparency() throws {
        // One-pixel black stripes on a clear background, like thin text.
        let data = try imageData { context in
            context.setFillColor(.black)
            for x in stride(from: 0, to: 40, by: 4) { context.fill(CGRect(x: x, y: 0, width: 1, height: 40)) }
        }
        let session = makeSession(data)
        let redaction = ScreenshotAnnotation.redact(CGRect(x: 8, y: 8, width: 24, height: 24), style: .default)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [redaction]))
        let output = try #require(NSBitmapImageRep(data: try session.renderedPNGData()))
        let scale = output.pixelsWide / 40
        for y in 9..<31 {
            for x in 9..<31 {
                let color = try #require(output.colorAt(x: x * scale, y: y * scale))
                #expect(color.alphaComponent == 1)
                #expect(color.brightnessComponent > 0.1, "original stripe visible at \(x), \(y)")
            }
        }
        #expect(output.colorAt(x: 2, y: 2)?.alphaComponent == 0, "outside the redaction stays transparent")
    }

    @Test("If the pixelated image can't be made, the redaction is a solid block")
    func redactionWithoutPixels() throws {
        let data = try imageData { context in
            let redaction = ScreenshotAnnotation.redact(CGRect(x: 0, y: 0, width: 20, height: 40), style: .default)
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            ScreenshotAnnotationRenderer.draw(
                [redaction], in: context, displayScale: 1, canvasSize: CGSize(width: 40, height: 40), pixelatedSource: { _ in nil }
            )
        }
        let output = try #require(NSBitmapImageRep(data: data))
        #expect(output.colorAt(x: 10, y: 20)?.brightnessComponent == 0)
        #expect(output.colorAt(x: 30, y: 20)?.brightnessComponent == 1)
    }
}
