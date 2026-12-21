import Foundation
import Testing
@testable import Edison

struct HistorySaveTimingProofTests {
    @MainActor
    @Test("Synthetic history save caller and disk timings")
    func saveCallerAndDiskTimings() throws {
        let clock = ContinuousClock()
        for count in [500, 5_000] {
            let items = (0..<count).map { ClipboardItem(payload: .text("synthetic-\($0) " + String(repeating: "abc ", count: 40))) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = HistoryStore(storageDirectory: directory)
            var caller: [Double] = []
            var endToEnd: [Double] = []
            func ms(_ duration: Duration) -> Double {
                let d = duration.components
                return Double(d.seconds) * 1e3 + Double(d.attoseconds) / 1e15
            }
            for iteration in 0..<6 {
                let start = clock.now
                store.save(items: items, collections: [])
                let returned = clock.now
                store.waitUntilIdle()
                let end = clock.now
                if iteration > 0 { caller.append(ms(start.duration(to: returned))); endToEnd.append(ms(start.duration(to: end))) }
            }
            let bytes = try Data(contentsOf: directory.appendingPathComponent("history.json")).count
            #expect(store.load().0.count == count)
            print("HISTORY_TIMING count=\(count) caller_ms_p50=\(caller.sorted()[2]) caller_to_disk_ms_p50=\(endToEnd.sorted()[2]) file_bytes=\(bytes)")
        }
    }
}
