import Foundation
import OSLog

/// Runs `OnDeviceImageAnalyzer` in the `VisionService` helper, which quits when idle and gives its memory back.
final class VisionServiceClient: @unchecked Sendable {
    static let shared = VisionServiceClient()

    /// Nil where the helper isn't bundled (`swift run`, `swift test`); Vision then runs here.
    private let connection: NSXPCConnection?

    private init() {
        let service = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/VisionService.xpc")
        guard let name = Bundle(url: service)?.bundleIdentifier else {
            connection = nil
            return
        }
        // Stays valid when the helper quits: the next call starts it again.
        let connection = NSXPCConnection(serviceName: name)
        connection.remoteObjectInterface = NSXPCInterface(with: VisionServiceProtocol.self)
        connection.resume()
        self.connection = connection
    }

    func analyze(imageURL: URL) async -> OnDeviceImageAnalyzer.Result? {
        guard let connection else { return OnDeviceImageAnalyzer.analyze(imageURL: imageURL) }
        // The first call can meet the helper as it quits.
        for _ in 1...2 {
            guard let image = try? FileHandle(forReadingFrom: imageURL) else { return nil }
            do {
                let reply = try await send(image, over: connection)
                return reply.flatMap { try? JSONDecoder().decode(OnDeviceImageAnalyzer.Result.self, from: $0) }
            } catch {
                Log.intelligence.error("Vision helper failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return nil
    }

    private func send(_ image: FileHandle, over connection: NSXPCConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            // XPC calls exactly one of the two handlers.
            let service = connection.remoteObjectProxyWithErrorHandler { continuation.resume(throwing: $0) }
            guard let service = service as? VisionServiceProtocol else {
                return continuation.resume(throwing: CocoaError(.featureUnsupported))
            }
            service.analyze(image) { continuation.resume(returning: $0) }
        }
    }
}
