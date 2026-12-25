import AppKit
import Foundation
import ImageIO
import OSLog

enum ImageProcessing {
    static let thumbnailPixelSize = 200

    /// Saves an image at its original size, plus a small copy for previews.
    nonisolated static func prepareImagePayload(from input: Data, id: UUID = UUID()) -> ClipboardImageData? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(input as CFData, nil),
                  let index = largestImageIndex(in: source),
                  let original = originalPNG(input, source: source, index: index),
                  let thumbnail = scaledImage(source, index: index, maxPixelSize: thumbnailPixelSize),
                  let thumbnailData = pngData(thumbnail) else { return nil }

            do {
                let imagePath = try ImageStore.save(imageData: original, id: id)
                let thumbnailPath = try ImageStore.saveThumbnail(data: thumbnailData, id: id)
                return ClipboardImageData(imagePath: imagePath, thumbnailPath: thumbnailPath)
            } catch {
                Log.store.error("ImageProcessing: failed to save image – \(error.localizedDescription)")
                return nil
            }
        }
    }

    /// PNG data that pastes at `pointSize`; without one, a point is a pixel.
    nonisolated static func pngData(_ image: CGImage, pointSize: CGSize? = nil) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        if let pointSize { rep.size = pointSize }
        return rep.representation(using: .png, properties: [:])
    }

    /// The input itself when it is already a PNG, so it pastes back byte for byte.
    nonisolated private static func originalPNG(_ input: Data, source: CGImageSource, index: Int) -> Data? {
        if CGImageSourceGetType(source) as String? == "public.png" { return input }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return nil }

        // PNG readers ignore a camera's rotation tag, so a rotated photo has to be stored upright.
        let isRotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let image = isRotated
            ? scaledImage(source, index: index, maxPixelSize: Int(max(pixelSize(properties).width, pixelSize(properties).height)))
            : CGImageSourceCreateImageAtIndex(source, index, nil)
        guard let image else { return nil }
        let pointsPerPixel = (properties[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 0 ? 72 / $0 : nil } ?? 1
        return pngData(image, pointSize: CGSize(
            width: Double(image.width) * pointsPerPixel,
            height: Double(image.height) * pointsPerPixel
        ))
    }

    /// A TIFF can hold the same picture at 1× and 2×.
    nonisolated private static func largestImageIndex(in source: CGImageSource) -> Int? {
        let areas = (0..<CGImageSourceGetCount(source)).map { index -> CGFloat in
            let size = pixelSize(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:])
            return size.width * size.height
        }
        guard let largest = areas.max(), largest > 0 else { return nil }
        return areas.firstIndex(of: largest)
    }

    nonisolated private static func pixelSize(_ properties: [CFString: Any]) -> CGSize {
        CGSize(
            width: properties[kCGImagePropertyPixelWidth] as? Int ?? 0,
            height: properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        )
    }

    /// Never larger than the original.
    nonisolated private static func scaledImage(_ source: CGImageSource, index: Int, maxPixelSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary)
    }
}
