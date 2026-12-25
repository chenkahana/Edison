import Foundation
import Testing
@testable import Edison

struct FileExportTests {
    private func inTemporaryDirectory(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory)
    }

    @Test func exportingOverTheOriginalKeepsTheFileAndItsIdentity() throws {
        try inTemporaryDirectory { directory in
            let original = directory.appendingPathComponent("original.txt")
            let bytes = Data("keep me".utf8)
            try bytes.write(to: original)
            let before = try original.resourceValues(forKeys: [.fileResourceIdentifierKey])
            try FileExport.copyReplacingItem(at: original, from: original)
            let after = try original.resourceValues(forKeys: [.fileResourceIdentifierKey])
            #expect(try Data(contentsOf: original) == bytes)
            #expect(before.fileResourceIdentifier?.isEqual(after.fileResourceIdentifier) == true)
        }
    }

    @Test func exportsToANewDestination() throws {
        try inTemporaryDirectory { directory in
            let source = directory.appendingPathComponent("source.txt")
            let destination = directory.appendingPathComponent("new-copy.txt")
            let bytes = Data("exported copy".utf8)
            try bytes.write(to: source)
            #expect(!FileManager.default.fileExists(atPath: destination.path))
            try FileExport.copyReplacingItem(at: destination, from: source)
            #expect(try Data(contentsOf: destination) == bytes)
            #expect(try Data(contentsOf: source) == bytes)
        }
    }

    @Test func destinationSurvivesFailureAndIsReplacedOnSuccess() throws {
        try inTemporaryDirectory { directory in
            let source = directory.appendingPathComponent("source.txt")
            let destination = directory.appendingPathComponent("destination.txt")
            let oldBytes = Data("existing destination".utf8)
            try oldBytes.write(to: destination)
            #expect(throws: (any Error).self) {
                try FileExport.copyReplacingItem(at: destination, from: source)
            }
            #expect(try Data(contentsOf: destination) == oldBytes)
            let newBytes = Data("new copy".utf8)
            try newBytes.write(to: source)
            try FileExport.copyReplacingItem(at: destination, from: source)
            #expect(try Data(contentsOf: source) == newBytes)
            #expect(try Data(contentsOf: destination) == newBytes)
        }
    }
}
