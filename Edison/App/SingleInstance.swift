import AppKit

/// Two running copies would each save their whole history over the other's.
@MainActor
enum SingleInstance {
    private static let relaunchKey = "edison.relaunch.date"

    /// Call before starting a new copy on purpose, so it waits for this one to finish saving.
    static func willRelaunch(defaults: UserDefaults = .standard) {
        defaults.set(Date.now, forKey: relaunchKey)
    }

    /// Call at launch, before history is opened. Doesn't return if another copy should keep running.
    static func ensure(defaults: UserDefaults = .standard) {
        let isRelaunch = isRecent(defaults.object(forKey: relaunchKey) as? Date)
        defaults.removeObject(forKey: relaunchKey)
        if isRelaunch {
            let deadline = Date.now.addingTimeInterval(15)
            while olderCopy() != nil, Date.now < deadline {
                RunLoop.current.run(until: .now.addingTimeInterval(0.1))
            }
        }
        guard let older = olderCopy() else { return }

        guard let url = older.bundleURL else { exit(0) }
        // Opening a running app makes it show its Hub.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in exit(0) }
        RunLoop.current.run(until: .now.addingTimeInterval(5))
        exit(0)
    }

    private static func olderCopy() -> NSRunningApplication? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let own = NSRunningApplication.current
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            $0.processIdentifier != own.processIdentifier && !$0.isTerminated
                && startedFirst(
                    ($0.launchDate, $0.processIdentifier),
                    before: (own.launchDate ?? .now, own.processIdentifier)
                )
        }
    }

    /// Only one of two copies opened together may give way, so equal dates are decided by process ID.
    nonisolated static func startedFirst(
        _ other: (date: Date?, pid: pid_t),
        before own: (date: Date, pid: pid_t)
    ) -> Bool {
        guard let date = other.date, date != own.date else { return other.pid < own.pid }
        return date < own.date
    }

    nonisolated static func isRecent(_ date: Date?, now: Date = .now) -> Bool {
        date.map { (0..<30).contains(now.timeIntervalSince($0)) } ?? false
    }
}
