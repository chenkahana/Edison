import Foundation

#if canImport(Testing)
import Testing

/// Save…, Export… and Export Diagnostics all use `NSSavePanel`. In the sandbox AppKit refuses to show one unless the
/// app may read and write the files the user picks ("Unable to display save panel: your app has the User Selected
/// File Read entitlement but it needs User Selected File Read/Write"), and Save… then does nothing at all.
struct SandboxEntitlementTests {
    @Test("Every build configuration lets the user's chosen files be written, so save panels can open")
    func userSelectedFilesAreReadWrite() throws {
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // Edison
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("Edison.xcodeproj/project.pbxproj")
        let settings = try String(contentsOf: project, encoding: .utf8)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("ENABLE_USER_SELECTED_FILES") }

        #expect(settings.count == 4)
        #expect(settings.allSatisfy { $0 == "ENABLE_USER_SELECTED_FILES = readwrite;" })
    }
}
#endif
