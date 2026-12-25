import Foundation
import Testing
@testable import Edison

@Suite("Single instance and file access")
struct AppLifecycleTests {
    @Test("Of two copies, exactly one gives way")
    func oneCopyStays() {
        let early = Date(timeIntervalSince1970: 100), late = Date(timeIntervalSince1970: 200)
        #expect(SingleInstance.startedFirst((early, 20), before: (late, 10)))
        #expect(!SingleInstance.startedFirst((late, 10), before: (early, 20)))
        #expect(SingleInstance.startedFirst((early, 10), before: (early, 20)))
        #expect(!SingleInstance.startedFirst((early, 20), before: (early, 10)))
    }

    @Test("Only a recent relaunch note counts")
    func relaunchNote() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(SingleInstance.isRecent(now.addingTimeInterval(-5), now: now))
        #expect(!SingleInstance.isRecent(now.addingTimeInterval(-60), now: now))
        #expect(!SingleInstance.isRecent(now.addingTimeInterval(60), now: now))
        #expect(!SingleInstance.isRecent(nil, now: now))
    }

    @Test("A moved file is found through its bookmark, which survives saving")
    func movedFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appending(path: "before.txt"), moved = folder.appending(path: "after.txt")
        try Data("x".utf8).write(to: original)

        let item = ClipboardItem(payload: .fileURL(original), fileBookmarks: FileBookmarks.make(for: [original]))
        #expect(FileBookmarks.readableURLs(for: item) == [original])
        try FileManager.default.moveItem(at: original, to: moved)

        let saved = try JSONDecoder().decode(ClipboardItem.self, from: JSONEncoder().encode(item))
        #expect(FileBookmarks.readableURLs(for: saved).map(\.lastPathComponent) == ["after.txt"])
    }

    @Test("Without a usable bookmark the stored location is kept")
    func missingBookmark() {
        let missing = URL(filePath: "/nonexistent/file.txt")
        #expect(FileBookmarks.make(for: [missing]) == [Data()])
        for bookmarks in [nil, [], [Data()]] as [[Data]?] {
            let item = ClipboardItem(payload: .fileURL(missing), fileBookmarks: bookmarks)
            #expect(FileBookmarks.readableURLs(for: item) == [missing])
        }
    }
}
