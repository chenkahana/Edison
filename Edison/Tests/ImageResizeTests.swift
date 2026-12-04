import AppKit
import XCTest
@testable import Edison

final class ImageResizeTests: XCTestCase {
    /// A solid image with an explicit pixel size, drawn without a screen's backing scale.
    private func makeImage(pixelsWide: Int, pixelsHigh: Int, pointSize: NSSize? = nil) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let size = pointSize ?? NSSize(width: pixelsWide, height: pixelsHigh)
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    func testLargeCaptureShrinksToTheLimitInPixels() {
        let resized = makeImage(pixelsWide: 2880, pixelsHigh: 1800).resized(maxDimension: 2200)
        XCTAssertEqual(resized.pixelSize.width, 2200)
        XCTAssertEqual(resized.pixelSize.height, 1375)
    }

    func testRetinaCaptureMeasuredInPointsStillShrinksInPixels() {
        // 2880x1800 pixels shown as 1440x900 points, as a Retina screenshot reports itself.
        let image = makeImage(pixelsWide: 2880, pixelsHigh: 1800, pointSize: NSSize(width: 1440, height: 900))
        let resized = image.resized(maxDimension: 2200)
        XCTAssertEqual(resized.pixelSize.width, 2200)
        XCTAssertEqual(resized.pixelSize.height, 1375)
    }

    func testSmallImageIsLeftAlone() {
        let resized = makeImage(pixelsWide: 800, pixelsHigh: 600).resized(maxDimension: 2200)
        XCTAssertEqual(resized.pixelSize.width, 800)
        XCTAssertEqual(resized.pixelSize.height, 600)
    }

    func testThumbnailIs200PixelsOnTheLongSide() {
        let resized = makeImage(pixelsWide: 2200, pixelsHigh: 1375).resized(maxDimension: 200)
        XCTAssertEqual(resized.pixelSize.width, 200)
        XCTAssertEqual(resized.pixelSize.height, 125)
    }
}
