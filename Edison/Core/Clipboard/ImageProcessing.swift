import AppKit
import Foundation
import OSLog

enum ImageProcessing {
    nonisolated static func prepareImagePayload(from input: Data, id: UUID = UUID()) -> ClipboardImageData? {
        guard let image = NSImage(data: input) else { return nil }

        let optimized = image.resized(maxDimension: 2200)
        guard let optimizedData = optimized.pngData() else { return nil }

        let thumbnail = optimized.resized(maxDimension: 200)
        guard let thumbnailData = thumbnail.pngData() else { return nil }

        do {
            let imagePath = try ImageStore.save(imageData: optimizedData, id: id)
            let thumbnailPath = try ImageStore.saveThumbnail(data: thumbnailData, id: id)
            return ClipboardImageData(imagePath: imagePath, thumbnailPath: thumbnailPath)
        } catch {
            Log.store.error("ImageProcessing: failed to save image – \(error.localizedDescription)")
            return nil
        }
    }
}

extension NSImage {
    /// Scales so the longest side is at most `maxDimension` pixels (not points: `lockFocus` draws at the screen's
    /// backing scale, which stored a 2880x1800 capture as 4400x2750 on a Retina Mac).
    nonisolated func resized(maxDimension: CGFloat) -> NSImage {
        let pixels = pixelSize
        let longest = max(pixels.width, pixels.height)
        guard longest > maxDimension, longest > 0 else { return self }

        let ratio = maxDimension / longest
        let width = max(1, Int((pixels.width * ratio).rounded())), height = max(1, Int((pixels.height * ratio).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return self }
        rep.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let output = NSImage(size: rep.size)
        output.addRepresentation(rep)
        return output
    }

    /// The image's size in pixels: its largest representation, or its size in points when it has none.
    nonisolated var pixelSize: NSSize {
        let reps = representations.filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }
        guard let best = reps.max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }) else { return size }
        return NSSize(width: best.pixelsWide, height: best.pixelsHigh)
    }

    nonisolated func pngData() -> Data? {
        guard
            let tiffData = tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiffData)
        else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}
