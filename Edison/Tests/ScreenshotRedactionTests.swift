import AppKit
import Testing
@testable import Edison

@MainActor
struct ScreenshotRedactionTests {
    @Test func exportedPNGReplacesOriginalAlphaInsideRedaction() throws {
        let side = 64
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for x in stride(from: 1, to: side, by: 7) {
            context.fill(CGRect(x: CGFloat(x), y: 0, width: 1, height: CGFloat(side)))
        }
        let image = try #require(context.makeImage())
        let fixture = NSBitmapImageRep(cgImage: image)
        let png = try #require(fixture.representation(using: .png, properties: [:]))

        let session = ScreenshotSession(draft: ScreenshotDraft(baseImageData: png, fileNameHint: "Clear stripes"))
        let size = session.canvasSize
        let rect = CGRect(x: size.width / 4, y: 0, width: size.width / 2, height: size.height)
        let blockSize = 12.0
        let pixelated = try #require(session.pixelatedBaseImage(blockSize: blockSize))
        let pixelatedRep = NSBitmapImageRep(cgImage: pixelated)
        session.commit(snapshot: .init(cropRect: nil, annotations: [
            ScreenshotAnnotation(kind: .redact, rect: rect, blurRadius: blockSize)
        ]))

        let output = try #require(NSBitmapImageRep(data: session.renderedPNGData()))
        var replacedVisiblePixels = 0
        for x in 0..<side {
            let expectedPixel = x >= side / 4 && x < side * 3 / 4 ? pixelatedRep : fixture
            let expected = try #require(expectedPixel.colorAt(x: x, y: side / 2)).alphaComponent
            let actual = try #require(output.colorAt(x: x, y: side / 2)).alphaComponent
            #expect(abs(actual - expected) <= 1.0 / 255.0)
            if expectedPixel === pixelatedRep,
               let original = fixture.colorAt(x: x, y: side / 2),
               original.alphaComponent > 0.99 && expected < 0.95 {
                replacedVisiblePixels += 1
            }
        }
        #expect(replacedVisiblePixels > 0, "The fixture must exercise the transparent-over-opaque case")
    }
}
