import Foundation

/// Edison's helper for reading images with Vision. It quits after a short idle time, which is what frees the memory.
final class VisionService: NSObject, NSXPCListenerDelegate, VisionServiceProtocol, @unchecked Sendable {
    private static let idleTime: TimeInterval = 10
    /// One image at a time. Also guards `requests`.
    private let queue = DispatchQueue(label: "edison.vision", qos: .utility)
    private var requests = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: VisionServiceProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func analyze(_ image: FileHandle, reply: @escaping @Sendable (Data?) -> Void) {
        queue.async { [self] in
            requests += 1
            let request = requests
            let result = (try? image.readToEnd()).flatMap { OnDeviceImageAnalyzer.analyze(imageData: $0) }
            reply(result.flatMap { try? JSONEncoder().encode($0) })
            queue.asyncAfter(deadline: .now() + Self.idleTime) { [self] in
                if request == requests { exit(0) }
            }
        }
    }
}

let service = VisionService()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
