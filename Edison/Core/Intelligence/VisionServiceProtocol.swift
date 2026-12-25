import Foundation

/// What the app and its `VisionService` helper say to each other. Compiled into both.
@objc protocol VisionServiceProtocol {
    /// Replies with a JSON `OnDeviceImageAnalyzer.Result`, or nil when the image couldn't be analysed. The app sends an
    /// open file because the helper's sandbox can't reach the app's.
    func analyze(_ image: FileHandle, reply: @escaping @Sendable (Data?) -> Void)
}
