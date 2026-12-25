import AppKit
import ImageIO
import Testing
@testable import Edison

/// History keeps the picture that was copied: every pixel, upright, at the size it had on screen.
@Suite("Stored images", .serialized)
struct ImageProcessingTests {
    private func makeImage(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return try #require(context.makeImage())
    }

    private func encode(_ images: [(CGImage, [CFString: Any])], as type: String) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, images.count, nil))
        images.forEach { CGImageDestinationAddImage(destination, $0.0, $0.1 as CFDictionary) }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func store<T>(_ data: Data, _ check: (_ stored: Data, _ thumbnail: NSBitmapImageRep) throws -> T) throws -> T {
        let image = try #require(ImageProcessing.prepareImagePayload(from: data))
        defer {
            ImageStore.delete(relativePath: image.imagePath)
            ImageStore.delete(relativePath: image.thumbnailPath)
        }
        return try check(
            try ImageStore.load(relativePath: image.imagePath),
            try #require(NSBitmapImageRep(data: try ImageStore.load(relativePath: image.thumbnailPath)))
        )
    }

    @Test("A 5K PNG is kept byte for byte, with a small preview")
    func largePNG() throws {
        let data = try #require(ImageProcessing.pngData(try makeImage(5120, 2880)))
        try store(data) { stored, thumbnail in
            #expect(stored == data)
            #expect(thumbnail.pixelsWide == 200)
            #expect(abs(thumbnail.pixelsHigh - 113) <= 1)
        }
    }

    @Test("Other formats keep all their pixels", arguments: ["public.jpeg", "public.tiff", "public.heic"])
    func otherFormats(type: String) throws {
        let data = try encode([(try makeImage(3000, 1000), [:])], as: type)
        try store(data) { stored, _ in
            let rep = try #require(NSBitmapImageRep(data: stored))
            #expect(rep.pixelsWide == 3000)
            #expect(rep.pixelsHigh == 1000)
        }
    }

    @Test("A TIFF holding 1× and 2× versions keeps the 2× one at its size in points")
    func retinaTIFF() throws {
        let data = try encode([
            (try makeImage(100, 50), [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72]),
            (try makeImage(200, 100), [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144])
        ], as: "public.tiff")
        try store(data) { stored, _ in
            let rep = try #require(NSBitmapImageRep(data: stored))
            #expect(rep.pixelsWide == 200)
            #expect(abs(rep.size.width - 100) < 0.1)
        }
    }

    @Test("A photo with a rotation tag is stored upright")
    func rotatedPhoto() throws {
        let data = try encode([(try makeImage(300, 100), [kCGImagePropertyOrientation: 6])], as: "public.jpeg")
        try store(data) { stored, thumbnail in
            let rep = try #require(NSBitmapImageRep(data: stored))
            #expect(rep.pixelsWide == 100)
            #expect(rep.pixelsHigh == 300)
            #expect(thumbnail.pixelsHigh > thumbnail.pixelsWide)
        }
    }

    @Test("Small images are never enlarged")
    func smallImage() throws {
        let data = try #require(ImageProcessing.pngData(try makeImage(40, 20)))
        try store(data) { _, thumbnail in #expect(thumbnail.pixelsWide == 40) }
    }

    @Test("Data that isn't an image is refused")
    func notAnImage() {
        #expect(ImageProcessing.prepareImagePayload(from: Data("hello".utf8)) == nil)
    }

    @Test("Decoding ahead of time keeps every pixel, and nothing is left to decode")
    func decodedAhead() throws {
        let data = try #require(ImageProcessing.pngData(try makeImage(300, 200)))
        let direct = try #require(NSBitmapImageRep(data: data)?.cgImage)
        let decoded = try #require(ImageProcessing.decodedImage(from: data))
        #expect(decoded.width == 300 && decoded.height == 200)
        #expect(decoded.bitsPerComponent == direct.bitsPerComponent)
        #expect(decoded.colorSpace == direct.colorSpace)
        #expect(ImageProcessing.pngData(decoded) == ImageProcessing.pngData(direct))
        #expect(ImageProcessing.decodedImage(from: Data("hello".utf8)) == nil)
    }

    @MainActor
    @Test("A Retina capture keeps its size in points, and isn't encoded again without edits")
    func retinaCapture() throws {
        let data = try #require(ImageProcessing.pngData(try makeImage(800, 600), pointSize: CGSize(width: 400, height: 300)))
        let session = ScreenshotSession(draft: ScreenshotDraft(baseImageData: data, fileNameHint: "Test"))
        #expect(abs(session.canvasSize.width - 400) < 0.1)
        #expect(try session.renderedPNGData() == data)

        let mark = ScreenshotAnnotation.text("note", origin: CGPoint(x: 10, y: 10), style: .default)
        session.commit(snapshot: ScreenshotDocumentSnapshot(cropRect: nil, annotations: [mark]))
        let edited = try #require(NSBitmapImageRep(data: try session.renderedPNGData()))
        #expect(edited.pixelsWide == 800)
        #expect(edited.pixelsHigh == 600)
        #expect(abs(edited.size.width - 400) < 0.1)
    }
}
