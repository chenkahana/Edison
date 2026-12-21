import AppKit

let arguments = CommandLine.arguments
let matches = NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1]).filter { !$0.isTerminated }
guard matches.count <= 1 else { exit(2) }
if arguments[2] == "check" { exit(matches.isEmpty ? 1 : 0) }
guard let app = matches.first, app.terminate() else { exit(3) }
