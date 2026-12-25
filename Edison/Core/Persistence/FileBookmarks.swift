import Foundation
import os

/// The sandbox lets Edison read a copied or dropped file only until it quits. A bookmark saved with the item keeps
/// that access, and still finds the file after it is moved.
enum FileBookmarks {
    /// Files already opened through a bookmark, so access is started once for each.
    private static let opened = OSAllocatedUnfairLock(initialState: [Data: URL]())

    /// One per file, in order; empty data where the file can't be bookmarked.
    static func make(for urls: [URL]) -> [Data] {
        urls.map { url in
            (try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])) ?? Data()
        }
    }

    /// The item's files where they can be read now. Access started here lasts until Edison quits, because the app
    /// that receives a pasted or shared file may read it at any later time.
    static func readableURLs(for item: ClipboardItem) -> [URL] {
        item.fileURLs.enumerated().map { index, url in
            guard !FileManager.default.isReadableFile(atPath: url.path),
                  let bookmarks = item.fileBookmarks, bookmarks.indices.contains(index), !bookmarks[index].isEmpty else {
                return url
            }
            if let known = opened.withLock({ $0[bookmarks[index]] }),
               FileManager.default.isReadableFile(atPath: known.path) { return known }
            var isStale = false
            guard let resolved = try? URL(
                resolvingBookmarkData: bookmarks[index],
                options: [.withSecurityScope, .withoutUI, .withoutMounting],
                bookmarkDataIsStale: &isStale
            ) else { return url }
            _ = resolved.startAccessingSecurityScopedResource()
            opened.withLock { $0[bookmarks[index]] = resolved }
            return resolved
        }
    }
}
