import AppKit
import SQLite3
import XCTest
@testable import Edison

/// Times the separate steps behind launch, search, saving and capture, next to a SQLite prototype on the same data.
/// Not part of the test suite: the measurement job copies it into Edison/Tests.
final class StageTimings: XCTestCase {
    private var histories: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PERF_HISTORIES"] ?? "/nowhere") }

    /// Prints the median, the fastest and the slowest of `count` runs, in milliseconds.
    @discardableResult
    private func time<T>(_ name: String, _ count: Int = 7, _ body: () throws -> T) rethrows -> T {
        var result: T!, times: [Double] = []
        for _ in 0..<count {
            try autoreleasepool {
                let start = ContinuousClock.now
                result = try body()
                let passed = (ContinuousClock.now - start).components
                times.append(Double(passed.seconds) * 1000 + Double(passed.attoseconds) / 1e15)
            }
        }
        times.sort()
        print("STAGE | \(name) | median \(String(format: "%.2f", times[count / 2])) | min \(String(format: "%.2f", times[0])) | max \(String(format: "%.2f", times[count - 1]))")
        return result
    }

    private static func searchText(_ item: ClipboardItem) -> String {
        switch item.payload {
        case let .text(text): text
        case .fileURL: item.fileURLs.map(\.lastPathComponent).joined(separator: "\n")
        case .image: item.imageSearchText.joined(separator: "\n")
        }
    }

    func testHistory() throws {
        for count in [1000, 10_000] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stages-\(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: histories.appendingPathComponent("\(count)/history.json"), to: folder.appendingPathComponent("history.json"))
            let store = HistoryStore(storageDirectory: folder, saveDelay: 0)
            let items = time("\(count) load history.json") { store.load().0 }
            XCTAssertEqual(items.count, count)
            time("\(count) save history.json") { store.save(items: items, collections: []); store.flush() }

            let engine = HistorySearchEngine()
            time("\(count) filter, empty query") { engine.filter(query: "", in: items).count }
            for query in ["z", "zep", "zephyrquartz", "i", "invoice", "invoice total"] {
                let found = time("\(count) filter '\(query)'") { engine.filter(query: query, in: items).count }
                print("STAGE | \(count) matches for '\(query)' | \(found)")
            }
            let kinds = time("\(count) content kind of every item", 3) { items.map(\.contentKind).count }
            XCTAssertEqual(kinds, count)

            // A day's work: the same scan over text folded once.
            let folded = time("\(count) fold all text once", 3) {
                items.map { Array(Self.searchText($0).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8) }
            }
            for query in ["z", "zephyrquartz", "invoice"] {
                let needle = Array(query.utf8)
                let found = time("\(count) scan folded text '\(query)'") {
                    folded.reduce(0) { total, text in
                        text.withUnsafeBytes { memmem($0.baseAddress ?? UnsafeRawPointer(needle), $0.count, needle, needle.count) } == nil ? total : total + 1
                    }
                }
                print("STAGE | \(count) matches in folded text for '\(query)' | \(found)")
            }

            // The SQLite move: one row an entry, and an index that finds parts of words, as search does today.
            var database: OpaquePointer?
            let path = folder.appendingPathComponent("history.sqlite").path
            func open() { XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK) }
            func run(_ sql: String) { XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(database))) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let encoder = JSONEncoder(), decoder = JSONDecoder()
            func insert(_ item: ClipboardItem, _ rowID: Int) throws {
                let data = try encoder.encode(item), text = Self.searchText(item)
                var statement: OpaquePointer?
                sqlite3_prepare_v2(database, "insert into items(rowid,id,created,body) values(?,?,?,?)", -1, &statement, nil)
                sqlite3_bind_int64(statement, 1, Int64(rowID))
                sqlite3_bind_text(statement, 2, item.id.uuidString, -1, transient)
                sqlite3_bind_double(statement, 3, item.createdAt.timeIntervalSinceReferenceDate)
                _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32($0.count), transient) }
                XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
                sqlite3_finalize(statement)
                sqlite3_prepare_v2(database, "insert into words(rowid,text) values(?,?)", -1, &statement, nil)
                sqlite3_bind_int64(statement, 1, Int64(rowID))
                sqlite3_bind_text(statement, 2, text, -1, transient)
                XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
                sqlite3_finalize(statement)
            }
            func rows(_ sql: String, _ column: (OpaquePointer?) -> Void) -> Int {
                var statement: OpaquePointer?, total = 0
                XCTAssertEqual(sqlite3_prepare_v2(database, sql, -1, &statement, nil), SQLITE_OK, String(cString: sqlite3_errmsg(database)))
                while sqlite3_step(statement) == SQLITE_ROW { column(statement); total += 1 }
                sqlite3_finalize(statement)
                return total
            }
            func body(_ statement: OpaquePointer?) -> ClipboardItem? {
                try? decoder.decode(ClipboardItem.self, from: Data(bytes: sqlite3_column_blob(statement, 0), count: Int(sqlite3_column_bytes(statement, 0))))
            }
            open()
            run("pragma journal_mode=wal; create table items(id text unique, created real, body blob); create index by_date on items(created desc); create virtual table words using fts5(text, content='', tokenize='trigram')")
            try time("\(count) SQLite: import everything", 1) {
                run("begin")
                for (index, item) in items.enumerated() { try insert(item, index + 1) }
                run("commit")
            }
            print("STAGE | \(count) SQLite file bytes | \((try? FileManager.default.attributesOfItem(atPath: path)[.size]) ?? 0)")
            sqlite3_close(database)
            time("\(count) SQLite: open and read the newest 60") {
                open()
                XCTAssertEqual(rows("select body from items order by created desc limit 60") { XCTAssertNotNil(body($0)) }, 60)
                sqlite3_close(database)
            }
            open()
            time("\(count) SQLite: read everything") { rows("select body from items order by created desc") { _ = body($0) } }
            var next = count + 1
            try time("\(count) SQLite: add one entry") {
                run("begin"); try insert(ClipboardItem(payload: .text("One more entry \(next)")), next); run("commit")
                next += 1
            }
            for query in ["zep", "zephyrquartz", "invoice"] {
                let found = time("\(count) SQLite: find '\(query)', newest 60") {
                    rows("select body from items where rowid in (select rowid from words where words match '\"\(query)\"') order by created desc limit 60") { _ = body($0) }
                }
                print("STAGE | \(count) SQLite rows for '\(query)' | \(found)")
            }
            sqlite3_close(database)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func testCapture() throws {
        let source = histories.appendingPathComponent("pictures/0.png")
        let screen = try XCTUnwrap(ImageProcessing.decodedImage(from: Data(contentsOf: source)))
        for (name, width, height) in [("area 1600x1000", 1600, 1000), ("screen 2880x1800", 2880, 1800), ("screen 5120x2880", 5120, 2880)] {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Tiled, so a larger picture has more text rather than larger letters.
            for x in stride(from: 0, to: width, by: 2880) { for y in stride(from: 0, to: height, by: 1800) {
                context.draw(screen, in: CGRect(x: x, y: y, width: 2880, height: 1800))
            } }
            let image = try XCTUnwrap(context.makeImage())
            let data = try XCTUnwrap(time("\(name): encode PNG") { ImageProcessing.pngData(image, pointSize: CGSize(width: width / 2, height: height / 2)) })
            print("STAGE | \(name): PNG bytes | \(data.count)")
            time("\(name): decode it again") { XCTAssertNotNil(ImageProcessing.decodedImage(from: data)) }
            time("\(name): save with its preview") { XCTAssertNotNil(ImageProcessing.prepareImagePayload(from: data)) }
            time("\(name): draw at thumbnail size from memory") {
                let small = CGContext(data: nil, width: 480, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                small.draw(image, in: CGRect(x: 0, y: 0, width: 480, height: 300))
                XCTAssertNotNil(small.makeImage())
            }
            let file = histories.appendingPathComponent("vision.png")
            try data.write(to: file)
            time("\(name): Vision", 3) { XCTAssertNotNil(OnDeviceImageAnalyzer.analyze(imageURL: file)) }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
