import SwiftUI

struct IntelligenceSettingsPane: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        IntelligenceSettingsForm(
            intelligence: appState.intelligence,
            isEnabled: appState.setting(\.intelligence.isEnabled)
        )
    }
}

/// Observes the coordinator directly so progress updates as items finish.
private struct IntelligenceSettingsForm: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @Binding var isEnabled: Bool

    var body: some View {
        let hasTopics = intelligence.textModelAvailability == .available
        Form {
            Section {
                Toggle(isOn: $isEnabled) {
                    HStack(spacing: HubTheme.Space.x3) {
                        SettingsIcon(symbol: "sparkles", color: .purple, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Organize history automatically").font(.headline)
                            Text("Runs on this Mac. Nothing you copy is sent anywhere.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, HubTheme.Space.x1)
                }
                .toggleStyle(.switch)
            } footer: {
                if !isEnabled {
                    SettingsFooter(text: "New items aren't processed. Labels and tags you already have stay.")
                }
            }

            Section("What It Does") {
                SettingsRow(symbol: "tag.fill", color: .blue, title: "Labels", detail: "Tells code, links, colors and other kinds of text apart.") {}
                SettingsRow(symbol: "text.viewfinder", color: .teal, title: "Text in images", detail: "Reads text and QR codes so you can search for them.") {}
                SettingsRow(symbol: "square.on.square", color: .orange, title: "Similar screenshots", detail: "Spots near-duplicates.") {}
                SettingsRow(
                    symbol: "number", color: .pink, title: "Topics",
                    detail: hasTopics ? "Adds a few tags with Apple Intelligence." : "Needs Apple Intelligence. Everything else works without it."
                ) {
                    if !hasTopics {
                        Text(availabilityDescription).foregroundStyle(.secondary)
                    }
                }
            }
            .opacity(isEnabled ? 1 : 0.5)

            if intelligence.eligibleCount > 0 {
                ExistingHistorySection(
                    processed: intelligence.processedCount,
                    eligible: intelligence.eligibleCount,
                    isWorking: intelligence.isWorking,
                    isEnabled: isEnabled,
                    process: intelligence.processExistingHistory
                )
            }
        }
        .formStyle(.grouped)
        .onAppear { intelligence.refreshProgress() }
    }

    private var availabilityDescription: String {
        switch intelligence.textModelAvailability {
        case .available: return "On"
        case .appleIntelligenceOff: return "Off in System Settings"
        case .modelNotReady: return "Downloading…"
        case .deviceNotEligible: return "Not supported on this Mac"
        case .needsNewerMacOS: return "Needs macOS 26"
        case .unavailable: return "Unavailable"
        }
    }
}

private struct ExistingHistorySection: View {
    let processed: Int
    let eligible: Int
    let isWorking: Bool
    let isEnabled: Bool
    let process: () -> Void

    var body: some View {
        let isDone = processed >= eligible
        Section("Existing History") {
            HStack(spacing: HubTheme.Space.x4) {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(min(processed, eligible)), total: Double(eligible))
                        .accessibilityLabel("Existing history processed")
                        .accessibilityValue("\(processed) of \(eligible) items")
                    Text(isDone ? "All \(eligible.formatted()) items done" : "\(processed.formatted()) of \(eligible.formatted()) items")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                if !isDone {
                    Button(isWorking ? "Processing…" : "Process Now", action: process)
                        .disabled(!isEnabled || isWorking)
                        .help("Works through older items now instead of a few at a time in the background.")
                }
            }
        }
    }
}
