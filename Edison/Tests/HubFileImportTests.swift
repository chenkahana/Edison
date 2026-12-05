import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Edison

@MainActor
struct HubFileImportTests {
    @Test func acceptsLocalReferenceWithoutReadingFile() {
        let fakePath = "/tmp/nonexistent-edi48-fixture.txt"
        let url = URL(fileURLWithPath: fakePath)
        #expect(HubFileImportOutcome.localReference(url)?.path == fakePath)
        #expect(HubFileImportOutcome.localReference(URL(string: "https://example.invalid/test")!) == nil)
        #expect(HubFileImportOutcome.localReference(URL(string: "file://example.invalid/test")!) == nil)
    }

    @Test func progressCountsAddsDuplicatesAndFailures() {
        var progress = HubFileImportProgress(total: 3)
        #expect(progress.fraction == 0)
        progress.record(.added)
        #expect(progress.fraction == 1.0 / 3)
        progress.record(.duplicate)
        progress.record(.rejected)
        progress.record(.added)
        #expect(progress.processed == 3 && progress.fraction == 1)
        #expect(progress.added == 1 && progress.duplicates == 1 && progress.rejected == 1)
    }

    @Test func pickerBatchSharesOneActiveTargetAndReportsTrueOutcomes() async throws {
        let session = HubFileImportSession()
        var saved: [URL] = []
        let file = URL(fileURLWithPath: "/tmp/edi48-example.pdf")
        session.receive([file, file, URL(string: "https://example.invalid")!], at: .header) { url in
            if saved.contains(url) { return .duplicate }
            saved.append(url)
            return .added
        }
        session.receive([URL(fileURLWithPath: "/tmp/another.pdf")], at: .shelf) { _ in
            Issue.record("Overlapping import should be refused")
            return .added
        }
        for _ in 0..<100 where session.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.busy)
        #expect(session.target == .header)
        #expect(session.succeeded)
        #expect(session.progress?.added == 1 && session.progress?.duplicates == 1 && session.progress?.rejected == 1)
        #expect(session.fileName == nil)
    }

    @Test func cancellationStopsQueuedWrites() async {
        let session = HubFileImportSession()
        session.receive([URL(fileURLWithPath: "/tmp/edi48-cancel.pdf")], at: .shelf) { _ in
            Issue.record("A cancelled drop wrote history")
            return .added
        }
        session.cancel()
        await Task.yield()
        #expect(!session.busy)
        #expect(session.title == "Cancelled")
        #expect(session.progress?.added == 0)
    }

    @Test func oversizedBatchDoesNotWrite() {
        let session = HubFileImportSession()
        let files = Array(repeating: URL(fileURLWithPath: "/tmp/edi48-limit.pdf"), count: HubFileImportSession.maxBatch + 1)
        session.receive(files, at: .header) { _ in
            Issue.record("An oversized drop wrote history")
            return .added
        }
        #expect(!session.busy)
        #expect(session.progress == nil)
        #expect(session.title.contains(String(HubFileImportSession.maxBatch)))
    }

    @Test func finderStyleFileURLProviderUsesTheShelfRoute() async throws {
        let session = HubFileImportSession()
        let provider = NSItemProvider()
        let url = URL(fileURLWithPath: "/tmp/edi48-finder-fixture.pdf")
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            completion(url.dataRepresentation, nil)
            return nil
        }
        var added: [URL] = []
        #expect(session.receive([provider], at: .shelf) { received in
            added.append(received)
            return .added
        })
        for _ in 0..<150 where session.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.target == .shelf)
        #expect(added == [url])
        #expect(session.succeeded)
    }

    @Test func internalCardDragDoesNotEnterFinderPath() {
        let session = HubFileImportSession()
        let provider = NSItemProvider()
        ClipboardItemDrag.attach(itemID: UUID(), to: provider)
        #expect(!session.receive([provider], at: .header) { _ in
            Issue.record("An internal card drag wrote a file reference")
            return .added
        })
    }
}
