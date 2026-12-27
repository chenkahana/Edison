import AppKit

/// One immutable editor raster, encoded once on a worker. A pasteboard request can wait for that
/// same result even if the receiving app asks for it immediately after Copy.
final class ScreenshotPNGJob: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    enum Input: Sendable {
        case originalPNG(Data)
        case raster(CGImage, pointSize: CGSize)

        func encode() throws -> Data {
            switch self {
            case let .originalPNG(data): return data
            case let .raster(image, pointSize):
                guard let data = ImageProcessing.pngData(image, pointSize: pointSize) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                return data
            }
        }
    }

    typealias Encoder = @Sendable (Input) throws -> Data
    /// One per job, so a new capture never waits for an editor export.
    private let queue = DispatchQueue(label: "edison.screenshot.png", qos: .userInitiated)
    private let finished = DispatchGroup()
    private let lock = NSLock()
    private var result: Result<Data, Error>?

    init(input: Input, encode: @escaping Encoder) {
        super.init()
        finished.enter()
        queue.async { [self] in
            let result = autoreleasepool { Result { try encode(input) } }
            lock.withLock { self.result = result }
            finished.leave()
        }
    }

    private func encodedResult() -> Result<Data, Error> {
        lock.withLock { result ?? .failure(CocoaError(.fileWriteUnknown)) }
    }

    func data() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            finished.notify(queue: queue) { [self] in
                continuation.resume(with: encodedResult())
            }
        }
    }

    /// Waits for the encoder if it is still running.
    func waitForData() throws -> Data {
        finished.wait()
        return try encodedResult().get()
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .png else { return }
        // No AppKit UI or main-actor callback is needed to complete the worker; waiting here
        // can't deadlock, even when AppKit asks for the bytes on the main thread.
        if let data = try? waitForData() { item.setData(data, forType: .png) }
    }
}
