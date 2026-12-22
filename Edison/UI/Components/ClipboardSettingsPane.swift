import SwiftUI

struct ClipboardSettingsPane: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Section {
                HistoryUsage(count: appState.historyItems.count, limit: appState.settings.privacy.historyLimit)
            }
            RetentionSection()
            Section {
                SettingsRow(
                    symbol: "lock.fill", color: .green, title: "Stays on this Mac",
                    detail: "Edison doesn't sync or upload your history or screenshots."
                ) {
                    Button("Show in Finder") { appState.revealStorageFolder() }
                }
            }
            ClearHistorySection()
        }
        .formStyle(.grouped)
    }
}

/// How full the history is, and what it takes on disk.
private struct HistoryUsage: View {
    let count: Int
    let limit: Int
    @State private var storage: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x3) {
            HStack(alignment: .firstTextBaseline, spacing: HubTheme.Space.x2) {
                Text(count, format: .number)
                    .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                Text("of \(limit.formatted()) items")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(storage.map { $0.formatted(.byteCount(style: .file)) } ?? "Calculating…")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(min(count, limit)), total: Double(max(limit, 1)))
        }
        .padding(.vertical, HubTheme.Space.x1)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("History")
        .accessibilityValue("\(count) of \(limit) items, \(storage?.formatted(.byteCount(style: .file)) ?? "calculating size")")
        .task(id: count) {
            storage = await Self.directorySize(at: HistoryStore.storageDirectory)
        }
    }

    /// Walks the whole storage folder, so it runs off the main actor.
    private nonisolated static func directorySize(at url: URL) async -> Int64 {
        await Task.detached(priority: .utility) {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
            var total: Int64 = 0
            while let file = files?.nextObject() as? URL {
                guard let values = try? file.resourceValues(forKeys: keys), values.isDirectory != true else { continue }
                total += Int64(values.fileSize ?? 0)
            }
            return total
        }.value
    }
}

struct RetentionSection: View {
    @EnvironmentObject private var appState: AppState
    @State private var pending: PrivacySettings?
    @State private var pendingCount = 0

    var body: some View {
        let privacy = appState.settings.privacy
        Section {
            Picker("Maximum items", selection: Binding(
                get: { privacy.historyLimit },
                set: { change(limit: $0, days: privacy.retentionDays) }
            )) {
                ForEach(Self.options([100, 250, 500, 1000, 2500], including: privacy.historyLimit), id: \.self) {
                    Text($0.formatted()).tag($0)
                }
            }
            Picker("Remove items after", selection: Binding(
                get: { privacy.retentionDays },
                set: { change(limit: privacy.historyLimit, days: $0) }
            )) {
                Text("Never").tag(Int?.none)
                Divider()
                ForEach(Self.options([7, 30, 90, 180], including: privacy.retentionDays), id: \.self) {
                    Text("\($0) days").tag(Int?.some($0))
                }
            }
        } header: {
            Text("Keep History")
        } footer: {
            SettingsFooter(text: "Favorites never expire, but they count toward the maximum.")
        }
        .alert("Delete \(pendingCount) \(pendingCount == 1 ? "Item" : "Items")?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { privacy in
            Button("Delete \(pendingCount) \(pendingCount == 1 ? "Item" : "Items")", role: .destructive) {
                appState.setting(\.privacy).wrappedValue = privacy
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your oldest items don't fit the new setting. You can't undo this.")
        }
    }

    /// The menu's choices plus the saved value, which an older version or a restored file may have set to
    /// something else; without it the menu would show nothing selected.
    static func options(_ standard: [Int], including current: Int?) -> [Int] {
        Set(standard + [current].compactMap { $0 }).sorted()
    }

    /// Asks first whenever the change would delete something.
    private func change(limit: Int, days: Int?) {
        let updated = PrivacySettings(historyLimit: limit, retentionDays: days)
        pendingCount = appState.itemsAtRisk(historyLimit: limit, retentionDays: days)
        if pendingCount > 0 {
            pending = updated
        } else {
            appState.setting(\.privacy).wrappedValue = updated
        }
    }
}

private struct ClearHistorySection: View {
    @EnvironmentObject private var appState: AppState
    @State private var isConfirming = false

    var body: some View {
        let count = appState.historyItems.count
        Section {
            LabeledContent {
                Button("Clear History…", role: .destructive) { isConfirming = true }
                    .disabled(count == 0)
            } label: {
                Text("Everything in history")
                Text("Including favorites and screenshots.")
            }
        }
        .alert("Clear History?", isPresented: $isConfirming) {
            Button("Clear History", role: .destructive) { appState.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all \(count) \(count == 1 ? "item" : "items") in your history, including favorites and screenshots."
                 + (appState.collections.isEmpty ? "" : " Your collections stay, empty.")
                 + " You can't undo this.")
        }
    }
}
