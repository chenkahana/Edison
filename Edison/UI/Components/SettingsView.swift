import AppKit
import SwiftUI

private enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case appearance
    case shortcuts
    case capture
    case editor
    case privacy
    case intelligence
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .shortcuts: return "Keyboard Shortcuts"
        case .capture: return "Capture"
        case .editor: return "Editor"
        case .privacy: return "Storage & Privacy"
        case .intelligence: return "Intelligence"
        case .permissions: return "Permissions & Support"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gear"
        case .appearance: return "circle.lefthalf.filled"
        case .shortcuts: return "keyboard"
        case .capture: return "camera.viewfinder"
        case .editor: return "slider.horizontal.3"
        case .privacy: return "externaldrive"
        case .intelligence: return "sparkles"
        case .permissions: return "hand.raised"
        }
    }

    var keywords: [String] {
        switch self {
        case .general: return ["launch", "login", "startup"]
        case .appearance: return ["color", "theme", "accent", "dark", "light", "contrast"]
        case .shortcuts: return ["keyboard", "hotkey", "shortcut"]
        case .capture: return ["screenshot", "save folder", "filename"]
        case .editor: return ["annotation", "blur", "style", "window size"]
        case .privacy: return ["history", "storage", "clear", "local"]
        case .intelligence: return ["apple intelligence", "ai", "labels", "topics", "tags", "on-device"]
        case .permissions: return ["screen recording", "accessibility", "diagnostics", "support"]
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var appearance: AppearanceStore
    @Environment(\.appearanceChrome) private var chrome

    @State private var selectedPane: SettingsPane?
    @AppStorage("edison.settings.lastPane") private var lastPaneRaw = SettingsPane.general.rawValue
    @State private var searchQuery = ""
    @State private var editableSettings = AppSettings.default
    @State private var editableShortcuts = ShortcutSet.default
    @State private var isBootstrapping = true
    @State private var storageUsageDescription = "Calculating…"
    @State private var isConfirmingClearHistory = false
    @State private var isConfirmingRestoreAllDefaults = false
    @State private var isConfirmingPrivacyChange = false
    @State private var pendingHistoryLimit = AppSettings.default.privacy.historyLimit
    @State private var pendingRetentionDays: Int?
    @State private var pendingRemovedCount = 0

    private var filteredPanes: [SettingsPane] {
        let normalized = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return SettingsPane.allCases }
        return SettingsPane.allCases.filter { pane in
            pane.title.lowercased().contains(normalized) || pane.keywords.contains(where: { $0.contains(normalized) })
        }
    }

    /// The pane the detail shows: the selection when it survives the search filter, otherwise the first
    /// match, so searching never leaves the detail on a pane the sidebar no longer lists.
    private var effectiveSelectedPane: SettingsPane {
        if let selectedPane, filteredPanes.contains(selectedPane) { return selectedPane }
        return filteredPanes.first ?? .general
    }

    private var shortcutIssues: [ShortcutAction: [ShortcutValidationIssue]] {
        ShortcutValidator.validationIssues(for: editableShortcuts)
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: HubTheme.Space.x3) {
                TextField("Search Settings", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        // Return jumps to the top match, as Spotlight does.
                        if let first = filteredPanes.first {
                            selectedPane = first
                        }
                    }

                List(filteredPanes, selection: $selectedPane) { pane in
                    sidebarLabel(for: pane)
                        .tag(Optional(pane))
                }
                .listStyle(.sidebar)
                .scrollContentBackground(chrome.palette == nil ? .automatic : .hidden)

                HStack {
                    Button("Restore All Defaults…") {
                        isConfirmingRestoreAllDefaults = true
                    }
                    Spacer()
                }
            }
            .alert("Restore All Defaults?", isPresented: $isConfirmingRestoreAllDefaults) {
                Button("Restore All Defaults", role: .destructive) {
                    editableSettings = .default
                    editableShortcuts = .default
                    appState.restoreDefaultSettings()
                    appearance.restoreSystem()
                    appState.save(shortcuts: .default)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(restoreAllDefaultsScope)
            }
            .padding(HubTheme.Space.x4)
            .frame(minWidth: 240)
            .background(chrome.color(.main) ?? Color.clear)
        } detail: {
            ScrollView {
                detailView(for: effectiveSelectedPane)
                    .padding(HubTheme.Space.x5)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // Settings is a tool, not a showcase: opaque for readability (hig-extras).
            // Glass stays in the Hub and editor, where it is Edison's brand.
            .background(chrome.color(.background, or: Color(nsColor: .windowBackgroundColor)))
        }
        .frame(width: 960, height: 720)
        .onAppear {
            if selectedPane == nil {
                selectedPane = SettingsPane(rawValue: lastPaneRaw) ?? .general
            }
            editableSettings = appState.settings
            editableShortcuts = appState.shortcutStore.current
            appState.refreshPermissionStatuses()
            refreshStorageUsage()
            isBootstrapping = false
        }
        .onChange(of: selectedPane) { _, newValue in
            guard let newValue else { return }
            lastPaneRaw = newValue.rawValue
        }
        .onChange(of: searchQuery) { _, _ in
            // Keep the sidebar selection on a pane the filter still shows, and re-select the top
            // match when results return after the selection was cleared by an empty filter.
            if let selectedPane, filteredPanes.contains(selectedPane) { return }
            self.selectedPane = filteredPanes.first
        }
        .onChange(of: editableSettings) { _, newValue in
            guard !isBootstrapping else { return }
            appState.save(settings: newValue)
            refreshStorageUsage()
        }
        .onChange(of: editableShortcuts) { _, newValue in
            guard !isBootstrapping else { return }
            if shortcutIssues.isEmpty {
                appState.save(shortcuts: newValue)
            }
        }
    }

    @ViewBuilder
    private func sidebarLabel(for pane: SettingsPane) -> some View {
        if let text = chrome.color(.text), let icon = chrome.color(.muted) {
            let selected = effectiveSelectedPane == pane
            Label {
                Text(pane.title).fontWeight(selected ? .semibold : .regular).foregroundStyle(text)
            } icon: {
                Image(systemName: pane.icon).foregroundStyle(selected ? chrome.color(.accent, or: icon) : icon)
            }
        } else {
            Label(pane.title, systemImage: pane.icon)
        }
    }

    private var restoreAllDefaultsScope: String {
        let scope = "Every setting and keyboard shortcut goes back to its default. Edison returns to System appearance and keeps your saved themes."
        let limit = AppSettings.default.privacy.historyLimit
        let excess = appState.historyItems.count - limit
        guard excess > 0 else { return scope }
        return scope + " The history limit goes back to \(limit), so your \(excess) oldest \(excess == 1 ? "item is" : "items are") deleted."
    }

    @ViewBuilder
    private func detailView(for pane: SettingsPane) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x4) {
            HStack {
                Label(pane.title, systemImage: pane.icon)
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Restore Defaults") {
                    restoreDefaults(for: pane)
                }
            }

            switch pane {
            case .general:
                generalPane
            case .appearance:
                AppearanceSettingsPane()
            case .shortcuts:
                shortcutsPane
            case .capture:
                capturePane
            case .editor:
                editorPane
            case .privacy:
                privacyPane
            case .intelligence:
                IntelligenceSettingsPane(
                    intelligence: appState.intelligence,
                    isEnabled: Binding(
                        get: { editableSettings.intelligence.isEnabled },
                        set: { editableSettings.intelligence.isEnabled = $0 }
                    )
                )
            case .permissions:
                permissionsPane
            }
        }
    }

    private var generalPane: some View {
        Form {
            Toggle("Launch at Login", isOn: Binding(
                get: { editableSettings.general.launchAtLogin },
                set: { editableSettings.general.launchAtLogin = $0 }
            ))

            LabeledContent("Launch at Login Status", value: appState.launchAtLoginStatusDescription)

            if let error = appState.launchAtLoginErrorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
    }

    private var shortcutsPane: some View {
        Form {
            Section("Shortcut Bindings") {
                ForEach(ShortcutAction.allCases) { action in
                    ShortcutEditorRow(
                        action: action,
                        shortcut: shortcutBinding(for: action),
                        validationIssues: shortcutIssues[action] ?? [],
                        failedRegistration: appState.failedShortcutActions.contains(action),
                        restoreDefault: {
                            editableShortcuts[action] = ShortcutSet.defaultShortcut(for: action)
                        }
                    )
                }
            }

            if !shortcutIssues.isEmpty {
                Section {
                    Text("Shortcut changes apply automatically once Edison's conflicts and reserved shortcuts are resolved.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var capturePane: some View {
        Form {
            Toggle(isOn: Binding(
                get: { editableSettings.capture.openEditorAfterCapture },
                set: { editableSettings.capture.openEditorAfterCapture = $0 }
            )) {
                Text("Go Straight to the Editor")
                Text("Off: a thumbnail appears in the corner for 5 seconds. Click it to annotate, drag it into any app, or swipe it away.")
            }
            Toggle("Remember Last Area", isOn: Binding(
                get: { editableSettings.capture.rememberLastArea },
                set: { editableSettings.capture.rememberLastArea = $0 }
            ))
            Toggle("Show Magnifier and Dimensions", isOn: Binding(
                get: { editableSettings.capture.showMagnifierAndDimensions },
                set: { editableSettings.capture.showMagnifierAndDimensions = $0 }
            ))

            Picker("After Capture", selection: Binding(
                get: { editableSettings.capture.defaultResult == .copyAndOpenEditor ? .copyAndOpenEditor : .keepInHistory },
                set: { editableSettings.capture.defaultResult = $0 }
            )) {
                ForEach([CaptureDefaultResult.copyAndOpenEditor, .keepInHistory]) { option in
                    Text(option.title).tag(option)
                }
            }

            LabeledContent("Default Save Folder") {
                HStack {
                    Text(editableSettings.capture.defaultSaveFolderPath ?? "Ask Every Time")
                        .foregroundStyle(.secondary)
                    Button("Choose…", action: chooseDefaultSaveFolder)
                    if editableSettings.capture.defaultSaveFolderPath != nil {
                        Button("Clear") {
                            editableSettings.capture.defaultSaveFolderPath = nil
                        }
                    }
                }
            }

            TextField("Filename Template", text: Binding(
                get: { editableSettings.capture.filenameTemplate },
                set: { editableSettings.capture.filenameTemplate = $0 }
            ))
            .textFieldStyle(.roundedBorder)

            Text("Use `{date}` and `{time}` in the filename template.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var editorPane: some View {
        Form {
            Toggle("Close After Copy or Save", isOn: Binding(
                get: { editableSettings.editor.closeAfterCopySave },
                set: { editableSettings.editor.closeAfterCopySave = $0 }
            ))
            Toggle("Remember Window Size", isOn: Binding(
                get: { editableSettings.editor.rememberWindowSize },
                set: { editableSettings.editor.rememberWindowSize = $0 }
            ))

            Section("Default Annotation Style") {
                editorStyleStepper("Stroke Width", value: editableSettings.editor.defaultStyle.lineWidth, range: 1...24) {
                    editableSettings.editor.defaultStyle.lineWidth = $0
                }
                editorStyleStepper("Font Size", value: editableSettings.editor.defaultStyle.fontSize, range: 14...96) {
                    editableSettings.editor.defaultStyle.fontSize = $0
                }
                editorStyleStepper("Pixelation Size", value: editableSettings.editor.defaultStyle.blurRadius, range: 4...40) {
                    editableSettings.editor.defaultStyle.blurRadius = $0
                }
            }
        }
        .formStyle(.grouped)
    }

    private static let historyLimitOptions = [100, 250, 500, 1000, 2500]
    private static let retentionDayOptions = [7, 30, 90, 180]

    private var privacyPane: some View {
        Form {
            Picker("History Limit", selection: historyLimitBinding) {
                ForEach(Self.historyLimitOptions, id: \.self) { value in
                    Text("\(value) Items").tag(value)
                }
            }

            Picker("Keep History", selection: retentionDaysBinding) {
                Text("Forever").tag(Int?.none)
                ForEach(Self.retentionDayOptions, id: \.self) { days in
                    Text("\(days) Days").tag(Int?.some(days))
                }
            }
            Text("Favorites are kept regardless of age.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            LabeledContent("Storage Usage", value: storageUsageDescription)

            HStack {
                Button("Reveal Storage Folder") {
                    appState.revealStorageFolder()
                }
                Button("Clear History…", role: .destructive) {
                    isConfirmingClearHistory = true
                }
            }
            .alert("Clear History?", isPresented: $isConfirmingClearHistory) {
                Button("Clear History", role: .destructive) {
                    appState.clearHistory()
                    refreshStorageUsage()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(clearHistoryScope)
            }

            Text("Edison stores clipboard history and screenshots locally on this Mac. No cloud sync or upload service is enabled in this release.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .alert("Lower History Retention?", isPresented: $isConfirmingPrivacyChange) {
            Button("Delete \(pendingRemovedCount) \(pendingRemovedCount == 1 ? "Item" : "Items")", role: .destructive) {
                editableSettings.privacy.historyLimit = pendingHistoryLimit
                editableSettings.privacy.retentionDays = pendingRetentionDays
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your \(pendingRemovedCount) oldest \(pendingRemovedCount == 1 ? "item" : "items") (favorites are kept). You can't undo this.")
        }
    }

    private var historyLimitBinding: Binding<Int> {
        Binding(
            get: { editableSettings.privacy.historyLimit },
            set: { applyPrivacyChange(historyLimit: $0, retentionDays: editableSettings.privacy.retentionDays) }
        )
    }

    private var retentionDaysBinding: Binding<Int?> {
        Binding(
            get: { editableSettings.privacy.retentionDays },
            set: { applyPrivacyChange(historyLimit: editableSettings.privacy.historyLimit, retentionDays: $0) }
        )
    }

    /// A lower limit or shorter retention can silently delete hundreds of items in one click (unlike
    /// the old 25-step stepper, which took dozens of clicks to reach); ask first whenever it would.
    private func applyPrivacyChange(historyLimit: Int, retentionDays: Int?) {
        let removed = appState.itemsAtRisk(historyLimit: historyLimit, retentionDays: retentionDays)
        guard removed > 0 else {
            editableSettings.privacy.historyLimit = historyLimit
            editableSettings.privacy.retentionDays = retentionDays
            return
        }
        pendingHistoryLimit = historyLimit
        pendingRetentionDays = retentionDays
        pendingRemovedCount = removed
        isConfirmingPrivacyChange = true
    }

    private var clearHistoryScope: String {
        let items = appState.historyItems.count
        var scope = "This deletes all \(items) \(items == 1 ? "item" : "items") in your history, including favorites and screenshots."
        if !appState.collections.isEmpty {
            scope += " Your collections stay, empty."
        }
        return scope + " You can't undo this."
    }

    /// macOS only applies a Screen Recording grant made after launch once Edison relaunches, so once
    /// this session has seen it denied, a later grant still needs Quit & Reopen, not a re-prompt.
    private var needsScreenRecordingRelaunch: Bool {
        appState.needsRelaunchForScreenRecording && appState.screenRecordingAccessGranted
    }

    private var permissionsPane: some View {
        Form {
            statusCard(
                title: "Screen Recording",
                isGranted: appState.screenRecordingAccessGranted,
                description: needsScreenRecordingRelaunch
                    ? "Granted, but Edison needs to relaunch before it can capture screenshots."
                    : "Required for screenshot capture.",
                buttonTitle: needsScreenRecordingRelaunch ? "Quit & Reopen Edison" : "Open System Settings…"
            ) {
                if needsScreenRecordingRelaunch {
                    appState.quitAndReopen()
                } else {
                    appState.requestScreenRecordingAccess()
                }
            }

            statusCard(
                title: "Accessibility",
                isGranted: AXIsProcessTrusted(),
                description: "Needed only for direct paste-back into other apps."
            ) {
                appState.requestAccessibilityAccess()
            }

            LabeledContent("Last Capture Failure", value: appState.lastCaptureFailureReason ?? "None")
            LabeledContent("Bundle Identifier", value: Bundle.main.bundleIdentifier ?? "Unavailable")

            HStack {
                Button("Refresh Status") {
                    appState.refreshPermissionStatuses()
                }
                Button("Export Diagnostics…") {
                    appState.exportDiagnostics()
                }
            }
        }
        .formStyle(.grouped)
    }

    private func restoreDefaults(for pane: SettingsPane) {
        switch pane {
        case .general:
            editableSettings.general = AppSettings.default.general
        case .appearance:
            appearance.restoreSystem()
        case .shortcuts:
            editableShortcuts = .default
            appState.save(shortcuts: .default)
        case .capture:
            editableSettings.capture = AppSettings.default.capture
        case .editor:
            editableSettings.editor = AppSettings.default.editor
        case .privacy:
            // Routed through the same confirm gate as the pickers: going back to the default limit
            // and retention can delete just as much history as picking them directly.
            applyPrivacyChange(
                historyLimit: AppSettings.default.privacy.historyLimit,
                retentionDays: AppSettings.default.privacy.retentionDays
            )
        case .intelligence:
            editableSettings.intelligence = AppSettings.default.intelligence
        case .permissions:
            appState.refreshPermissionStatuses()
        }
    }

    private func shortcutBinding(for action: ShortcutAction) -> Binding<Shortcut?> {
        Binding(
            get: { editableShortcuts[action] },
            set: { editableShortcuts[action] = $0 }
        )
    }

    private func chooseDefaultSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            editableSettings.capture.defaultSaveFolderPath = panel.url?.path
        }
    }

    private func editorStyleStepper(_ title: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Stepper(
                "\(Int(value.rounded()))",
                value: Binding(
                    get: { value },
                    set: { set(min(max($0, range.lowerBound), range.upperBound)) }
                ),
                in: range
            )
            .labelsHidden()
        }
    }

    private func statusCard(
        title: String,
        isGranted: Bool,
        description: String,
        buttonTitle: String = "Open System Settings…",
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x2) {
            HStack {
                Label(title, systemImage: isGranted ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.headline)
                Spacer()
                Text(isGranted ? "Enabled" : "Needs Attention")
                    .foregroundStyle(isGranted ? .green : .orange)
            }
            Text(description)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(buttonTitle, action: action)
        }
        .padding(HubTheme.Space.x4)
        .background(HubTheme.cardFillMuted, in: RoundedRectangle(cornerRadius: HubTheme.Radius.card, style: .continuous))
    }

    /// Walks the whole storage folder, so it runs off the main thread; only the result assignment
    /// (back on this Task's own context, the main actor) touches view state.
    private func refreshStorageUsage() {
        let directory = HistoryStore.storageDirectory
        Task {
            let size = await Task.detached(priority: .utility) {
                Self.directorySize(at: directory)
            }.value
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            storageUsageDescription = formatter.string(fromByteCount: Int64(size))
        }
    }

    private nonisolated static func directorySize(at url: URL) -> Int {
        let resourceKeys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(resourceKeys))
        var total = 0
        while let fileURL = enumerator?.nextObject() as? URL {
            guard let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                  values.isDirectory != true else {
                continue
            }
            total += values.fileSize ?? 0
        }
        return total
    }
}

private extension Bundle {
    var edisonDisplayName: String {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String
            ?? "Edison"
    }

    var edisonShortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    }

    var edisonBuildNumber: String {
        object(forInfoDictionaryKey: kCFBundleVersionKey as String) as? String ?? "Unknown"
    }
}

/// Settings › Intelligence. Observes the coordinator directly so progress updates as items finish.
struct IntelligenceSettingsPane: View {
    @ObservedObject var intelligence: IntelligenceCoordinator
    @Binding var isEnabled: Bool

    var body: some View {
        Form {
            Toggle("Label and tag items", isOn: $isEnabled)
            Text("Edison works out what each item is, reads the text and QR codes in images, spots near-duplicate screenshots, and adds a few topic tags you can search for. Turning this off stops new processing; what's already added stays.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            LabeledContent("Apple Intelligence", value: availabilityDescription)
            if intelligence.textModelAvailability != .available {
                Text("Without Apple Intelligence, Edison still labels items and reads images; topic tags need it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if intelligence.eligibleCount > 0 {
                LabeledContent("Existing History") {
                    VStack(alignment: .trailing, spacing: HubTheme.Space.x1) {
                        ProgressView(
                            value: Double(intelligence.processedCount),
                            total: Double(max(intelligence.eligibleCount, 1))
                        )
                        .frame(width: 180)
                        .accessibilityLabel("Existing history processed")
                        .accessibilityValue("\(intelligence.processedCount) of \(intelligence.eligibleCount) items")
                        Text("\(intelligence.processedCount) of \(intelligence.eligibleCount) items")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Button("Process Existing History") {
                intelligence.processExistingHistory()
            }
            .disabled(!isEnabled || intelligence.isWorking || intelligence.processedCount >= intelligence.eligibleCount)
            .help("Works through older items now instead of a few at a time in the background.")

            Text("It all happens on this Mac. Nothing you copy is sent anywhere.")
                .font(.footnote)
                .foregroundStyle(.secondary)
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
