import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsPane: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Section {
                Toggle("Launch Edison at login", isOn: appState.setting(\.general.launchAtLogin))
                if appState.settings.general.launchAtLogin {
                    LaunchAtLoginIssue(errorMessage: appState.launchAtLoginErrorMessage)
                }
            }
            PermissionsSection()
            SupportSection()
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        // Coming back from System Settings shows the new state without a Refresh button.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        appState.refreshPermissionStatuses()
        appState.refreshAccessibilityTrust()
    }
}

/// Shown only when macOS did not start Edison at login as asked.
private struct LaunchAtLoginIssue: View {
    let errorMessage: String?

    var body: some View {
        let needsApproval = SMAppService.mainApp.status == .requiresApproval
        if needsApproval || errorMessage != nil {
            HStack {
                Label(
                    needsApproval ? "Allow Edison in Login Items to finish." : errorMessage ?? "",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .symbolRenderingMode(.multicolor)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
    }
}

private struct PermissionsSection: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        // macOS applies a Screen Recording grant made while Edison runs only after a relaunch.
        let granted = appState.screenRecordingAccessGranted
        let needsRelaunch = granted && appState.needsRelaunchForScreenRecording
        Section("Permissions") {
            SettingsRow(
                symbol: "record.circle", color: .red, title: "Screen Recording",
                detail: needsRelaunch ? "Allowed. Reopen Edison to start using it." : "Needed to take screenshots."
            ) {
                if needsRelaunch {
                    Button("Quit & Reopen") { appState.quitAndReopen() }
                } else {
                    PermissionStatus(name: "Screen Recording", isAllowed: granted) {
                        appState.requestScreenRecordingAccess()
                    }
                }
            }
            SettingsRow(
                symbol: "accessibility", color: .blue, title: "Accessibility",
                detail: "Lets Edison paste into other apps for you. Without it, choosing an item only copies it."
            ) {
                PermissionStatus(name: "Accessibility", isAllowed: appState.isAccessibilityTrusted) {
                    appState.requestAccessibilityAccess()
                }
            }
        }
    }
}

private struct PermissionStatus: View {
    let name: String
    let isAllowed: Bool
    let open: () -> Void

    var body: some View {
        if isAllowed {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Allowed").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            Button("Allow…", action: open)
                .accessibilityLabel("Allow \(name)")
                .help("Opens System Settings.")
        }
    }
}

private struct SupportSection: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var appearance: AppearanceStore
    @State private var isConfirmingRestore = false

    var body: some View {
        Section("Support") {
            LabeledContent("Diagnostics") {
                Button("Export…") { appState.exportDiagnostics() }
                    .accessibilityLabel("Export diagnostics")
            }
            LabeledContent("Settings and shortcuts") {
                Button("Restore All Defaults…") { isConfirmingRestore = true }
            }
            DisclosureGroup("Technical Details") {
                LabeledContent("Bundle identifier", value: Bundle.main.bundleIdentifier ?? "Unavailable")
                LabeledContent("Last capture failure", value: appState.lastCaptureFailureReason ?? "None")
            }
            .textSelection(.enabled)
        }
        .alert("Restore All Defaults?", isPresented: $isConfirmingRestore) {
            Button("Restore All Defaults", role: .destructive) {
                appState.restoreDefaultSettings()
                appearance.restoreSystem()
                appState.save(shortcuts: .default)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(restoreScope)
        }
    }

    private var restoreScope: String {
        let scope = "Every setting and keyboard shortcut goes back to its default. Edison returns to System appearance and keeps your saved themes."
        let privacy = AppSettings.default.privacy
        let removed = appState.itemsAtRisk(historyLimit: privacy.historyLimit, retentionDays: privacy.retentionDays)
        guard removed > 0 else { return scope }
        return scope + " The history limit goes back to \(privacy.historyLimit), so your \(removed) oldest \(removed == 1 ? "item is" : "items are") deleted."
    }
}
