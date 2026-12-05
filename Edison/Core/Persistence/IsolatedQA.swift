import AppKit
import Foundation

/// Only compiled into purpose-built QA binaries. Never infer isolation from a production launch argument.
enum IsolatedQA {
    #if EDISON_QA_ISOLATION
    static let isEnabled = true

    /// Accept only an existing, private, uniquely created temporary directory. A malformed request
    /// must fail closed rather than touching the current user's real history.
    static let container: URL? = {
        let fm = FileManager.default
        let temporaryRoot = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard let path = ProcessInfo.processInfo.environment["EDISON_QA_DATA_CONTAINER"],
              path.hasPrefix("/") else {
            fatalError("EDISON_QA_DATA_CONTAINER is required for the isolated Edison build")
        }
        let target = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let canonical = target.resolvingSymlinksInPath()
        guard target.lastPathComponent.hasPrefix("Edison-IsolatedQA."),
              canonical.deletingLastPathComponent().path == temporaryRoot.path,
              canonical.lastPathComponent == target.lastPathComponent,
              let values = try? canonical.resourceValues(forKeys: [.isDirectoryKey]),
              values.isDirectory == true,
              let attributes = try? fm.attributesOfItem(atPath: canonical.path),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (try? fm.contentsOfDirectory(atPath: canonical.path).isEmpty) == true else {
            fatalError("The isolated Edison build requires an empty, private mktemp directory")
        }
        return canonical
    }()

    static let defaults: UserDefaults = {
        precondition(container != nil)
        // Never read or write the installed app's preference domain.
        return UserDefaults(suiteName: "com.chenkahana.Edison.IsolatedQA." + UUID().uuidString)!
    }()

    static let pasteboard: NSPasteboard = {
        precondition(container != nil)
        return NSPasteboard.withUniqueName()
    }()
    #else
    static let isEnabled = false
    static let container: URL? = nil
    static var defaults: UserDefaults { .standard }
    static var pasteboard: NSPasteboard { .general }
    #endif
}
