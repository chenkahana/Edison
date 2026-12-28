import AppKit
import Foundation
import ImageIO
import OSLog

enum ImageProcessing {
    static let thumbnailPixelSize = 200
    /// Decoded pixels are used once, so ImageIO shouldn't keep them.
    nonisolated private static var uncached: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    /// Saves an image at its original size, plus a small copy for previews.
    nonisolated static func prepareImagePayload(from input: Data, id: UUID = UUID()) -> ClipboardImageData? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(input as CFData, uncached),
                  let index = largestImageIndex(in: source),
                  let thumbnail = scaledImage(source, index: index, maxPixelSize: thumbnailPixelSize),
                  let thumbnailData = pngData(thumbnail) else { return nil }

            do {
                let imagePath = try ImageStore.save(id: id) { try writeOriginal(input, source: source, index: index, to: $0) }
                let thumbnailPath = try ImageStore.saveThumbnail(data: thumbnailData, id: id)
                return ClipboardImageData(imagePath: imagePath, thumbnailPath: thumbnailPath)
            } catch {
                Log.store.error("ImageProcessing: failed to save image – \(error.localizedDescription)")
                return nil
            }
        }
    }

    /// Decodes now, on the calling thread. An image straight from ImageIO is decoded again whenever it is drawn, on
    /// the main thread, so this one holds the same pixels without ImageIO behind them.
    nonisolated static func decodedImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, uncached),
              let image = CGImageSourceCreateImageAtIndex(source, 0, uncached),
              let colorSpace = image.colorSpace,
              let pixels = image.dataProvider?.data,
              let provider = CGDataProvider(data: pixels) else { return nil }
        return CGImage(
            width: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            space: colorSpace,
            bitmapInfo: image.bitmapInfo,
            provider: provider,
            decode: image.decode,
            shouldInterpolate: image.shouldInterpolate,
            intent: image.renderingIntent
        )
    }

    /// The same pixels in memory of their own. A cropped image keeps the whole image it came from alive, which for a
    /// small area of a 5K display is about 60 MB. Returns the image itself if a copy could change its colours.
    /// With `displaySpace`, the copy is for showing only and is converted to that display's colours.
    nonisolated static func detachedCopy(of image: CGImage, displaySpace: CGColorSpace? = nil) -> CGImage {
        guard let colorSpace = displaySpace ?? (image.bitsPerComponent == 8 ? image.colorSpace : nil),
              colorSpace.model == .rgb,
              let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return image }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    /// PNG data that pastes at `pointSize`; without one, a point is a pixel.
    nonisolated static func pngData(_ image: CGImage, pointSize: CGSize? = nil) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        if let pointSize { rep.size = pointSize }
        return rep.representation(using: .png, properties: [:])
    }

    /// Writes the input itself when it is already a PNG, so it pastes back byte for byte.
    nonisolated private static func writeOriginal(_ input: Data, source: CGImageSource, index: Int, to url: URL) throws {
        if CGImageSourceGetType(source) as String? == "public.png" { return try input.write(to: url) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]

        // Straight to the file: encoding in memory left hundreds of MB behind after a few 5K images.
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1 {
            CGImageDestinationAddImageFromSource(destination, source, index, nil)
        } else {
            // PNG readers ignore a camera's rotation tag, so a rotated photo has to be stored upright.
            let size = pixelSize(properties)
            guard let upright = scaledImage(source, index: index, maxPixelSize: Int(max(size.width, size.height))) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            CGImageDestinationAddImage(destination, upright, nil)
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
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
            kCGImageSourceShouldCache: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary)
    }
}
