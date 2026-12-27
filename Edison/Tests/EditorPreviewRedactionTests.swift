import AppKit
import Testing
@testable import Edison

/// The editor preview draws the base image first and then the annotation canvas over it, so the canvas layer
/// itself has to be opaque inside a redaction. If it were clear there, the unredacted pixels underneath would
/// show through, which is the failure issue #164 described.
@MainActor
struct EditorPreviewRedactionTests {
    /// One-pixel black stripes on a clear background, like thin text on a transparent image.
    private func transparentStripes(side: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(.black)
        for x in stride(from: 0, to: side, by: 4) {
            context.fill(CGRect(x: x, y: 0, width: 1, height: side))
        }
        let image = try #require(context.makeImage())
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    /// The annotation canvas layer by itself, drawn the way `EditorWindowView.annotationCanvas` draws it: a clear
    /// context flipped to image coordinates, clipped to the visible rect, with only the annotations drawn into it.
    private func previewCanvasLayer(of session: ScreenshotSession) throws -> NSBitmapImageRep {
        let size = session.canvasSize
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.clip(to: session.visibleImageRect)
        session.drawAnnotations(session.currentSnapshot.annotations, in: context, displayScale: 1)
        let image = try #require(context.makeImage())
        return NSBitmapImageRep(cgImage: image)
    }

    @Test("The preview's annotation canvas is opaque under a redaction and clear everywhere else")
    func previewCanvasHidesWhatIsUnderTheRedaction() throws {
        let side = 40
        let session = ScreenshotSession(
            draft: ScreenshotDraft(baseImageData: try transparentStripes(side: side), fileNameHint: "Clear stripes"),
            committedSnapshot: .empty
        )
        let redaction = ScreenshotAnnotation.redact(CGRect(x: 8, y: 8, width: 24, height: 24), style: .default)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [redaction]))

        let canvas = try previewCanvasLayer(of: session)
        for y in 10..<30 {
            for x in 10..<30 {
                let color = try #require(canvas.colorAt(x: x, y: y))
                #expect(color.alphaComponent == 1, "the preview canvas is see-through at \(x), \(y)")
                #expect(color.brightnessComponent > 0.1, "the original stripe shows at \(x), \(y)")
            }
        }
        for point in [(2, 2), (37, 2), (2, 37), (37, 37)] {
            let color = try #require(canvas.colorAt(x: point.0, y: point.1))
            #expect(color.alphaComponent == 0, "the canvas hides the base image at \(point.0), \(point.1)")
        }
    }
}
