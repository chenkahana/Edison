import Darwin
import Foundation

/// Safe replacement of a user-selected export destination. Never unlink a destination before copying.
enum FileExport {
    static func copyReplacingItem(at destination: URL, from source: URL) throws {
        let manager = FileManager.default
        let identityKeys: Set<URLResourceKey> = [.fileResourceIdentifierKey, .volumeIdentifierKey]
        let sourceValues = try source.resourceValues(forKeys: identityKeys)
        let destinationValues = try? destination.resourceValues(forKeys: identityKeys)
        // NOOP for the original, including paths that reach it through a symlink or a hard link.
        if source.resolvingSymlinksInPath().standardizedFileURL == destination.resolvingSymlinksInPath().standardizedFileURL
            || (sourceValues.fileResourceIdentifier != nil
                && sourceValues.fileResourceIdentifier?.isEqual(destinationValues?.fileResourceIdentifier) == true
                && sourceValues.volumeIdentifier?.isEqual(destinationValues?.volumeIdentifier) == true) {
            return
        }

        // Foundation provides a temporary directory on the destination's volume, including in sandboxed builds.
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: staging) }
        let copy = staging.appendingPathComponent(destination.lastPathComponent)
        try manager.copyItem(at: source, to: copy)

        // rename(2) publishes the complete copy atomically. On failure the old destination stays in place.
        try copy.withUnsafeFileSystemRepresentation { from in
            try destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { throw CocoaError(.fileWriteInvalidFileName) }
                guard Darwin.rename(from, to) == 0 else {
                    let code = errno
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSURLErrorKey: destination])
                }
            }
        }
    }
}
