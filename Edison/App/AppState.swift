import AppKit
import Combine
import Foundation
import OSLog
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {

    // MARK: - Delegated clipboard/history state

    /// The coordinator owns historyItems, deletedItemForUndo and showDeleteUndoToast. AppState re-emits coordinator's objectWillChange
    /// so existing view bindings (which observe AppState) continue to trigger re-renders.
    private let clipboardCoordinator: ClipboardCoordinator
    private var coordinatorCancellable: AnyCancellable?
    private var filteredItemsCancellable: AnyCancellable?
    private var relatedItemsCancellable: AnyCancellable?
    private var relatedItemsTask: Task<Void, Never>?

    // MARK: - Delegated capture state

    /// The coordinator owns screenshot session state, capture errors, and screen recording
    /// permission. AppState re-emits its objectWillChange so view bindings remain live.
    private(set) var captureCoordinator: CaptureCoordinator
    private var captureCoordinatorCancellable: AnyCancellable?

    // MARK: - Published properties owned by AppState

    @Published var activeQuery = ""
    @Published var selectedTypeFilter: HistoryItemTypeFilter = .all
    @Published private(set) var collections: [ItemCollection] = []
    @Published var selectedCollectionID: UUID?
    @Published private(set) var settings: AppSettings
    @Published var showEditorDiscardAlert = false
    @Published private(set) var accessibilityDenied = false
    /// Whether Edison may press ⌘V for you; without it, choosing an item only copies it.
    @Published private(set) var isAccessibilityTrusted = true
    @Published private(set) var isHistoryPaused = false
    /// Shown in the Hub until dismissed.
    @Published var historyLoadProblem: HistoryLoadProblem?
    var onHistoryLoaded: (() -> Void)?
    @Published private(set) var failedShortcutActions: [ShortcutAction] = []
    @Published private(set) var launchAtLoginStatusDescription = "Unavailable"
    @Published private(set) var launchAtLoginErrorMessage: String?

    // MARK: - Public API that delegates to ClipboardCoordinator

    var historyItems: [ClipboardItem] { clipboardCoordinator.historyItems }
    /// An explicit local-file import must not disturb the pasteboard or replace an existing history item's ID.
    func addFileReferenceToHistory(_ file: URL) -> HubFileImportOutcome {
        guard let url = HubFileImportOutcome.localReference(file), !url.hasDirectoryPath else { return .rejected }
        if historyItems.contains(where: { item in
            guard case .fileURL(let stored) = item.payload, item.otherFileURLs == nil else { return false }
            return stored.standardizedFileURL.path == url.path
        }) { return .duplicate }
        let item = ClipboardItem(payload: .fileURL(url), fileBookmarks: FileBookmarks.make(for: [url]))
        clipboardCoordinator.addToHistory(item)
        return historyItems.contains(where: { $0.id == item.id }) ? .added : .rejected
    }

    var deletedItemForUndo: ClipboardItem? { clipboardCoordinator.deletedItemForUndo }
    var showDeleteUndoToast: Bool { clipboardCoordinator.showDeleteUndoToast }
    func itemsAtRisk(historyLimit: Int, retentionDays: Int?) -> Int {
        clipboardCoordinator.itemsAtRisk(historyLimit: historyLimit, retentionDays: retentionDays)
    }

    // MARK: - Public API that delegates to CaptureCoordinator

    var activeScreenshotSession: ScreenshotSession? { captureCoordinator.activeScreenshotSession }
    var editorExportInProgress: Bool { captureCoordinator.editorExportInProgress }
    var lastScreenshotSession: ScreenshotSession? { captureCoordinator.lastScreenshotSession }
    var canCapturePreviousArea: Bool { captureCoordinator.canCapturePreviousArea }
    var captureError: String? {
        get { captureCoordinator.captureError }
        set { captureCoordinator.captureError = newValue }
    }
    var screenRecordingAccessGranted: Bool { captureCoordinator.screenRecordingAccessGranted }
    var lastCaptureFailureReason: String? { captureCoordinator.lastCaptureFailureReason }
    var needsRelaunchForScreenRecording: Bool { captureCoordinator.needsRelaunchForScreenRecording }
    func quitAndReopen() { captureCoordinator.quitAndReopen() }

    // MARK: - View-model computed properties (stay in AppState)

    /// Cached, not computed: this used to re-run the full search over every history item on
    /// every read, and a single Hub render reads it half a dozen times (isEmpty, ForEach,
    /// selectedItem, onChange...). It now recomputes once per actual input change instead of
    /// once per read, via the Combine subscription set up in init.
    @Published private(set) var filteredItems: [ClipboardItem] = []

    /// Search-by-meaning results for a query, best first. Computed off the main thread after a
    /// short pause in typing, then appended after the keyword matches.
    private struct RelatedItems: Equatable {
        var query = ""
        var itemIDs: [UUID] = []
    }
    @Published private var relatedItems = RelatedItems()

    var favoriteItems: [ClipboardItem] {
        filteredItems.filter(\.isFavorite)
    }

    private static func computeFilteredItems(
        query: String,
        typeFilter: HistoryItemTypeFilter,
        collectionID: UUID?,
        collections: [ItemCollection],
        historyItems: [ClipboardItem],
        relatedItemIDs: [UUID],
        searchEngine: HistorySearchEngine
    ) -> [ClipboardItem] {
        Log.performance.withIntervalSignpost("Search Filter") {
            let searched = searchEngine.filter(
                query: query,
                in: historyItems,
                type: typeFilter,
                relatedItemIDs: relatedItemIDs
            )
            guard let collectionID,
                  let collection = collections.first(where: { $0.id == collectionID }) else {
                return searched
            }

            let itemIDs = Set(collection.itemIDs)
            return searched.filter { itemIDs.contains($0.id) }
        }
    }

    // MARK: - Services

    let shortcutStore = ShortcutStore()
    let settingsStore = SettingsStore()
    let hotKeyCenter = HotKeyCenter.shared
    let captureEngine = CaptureEngine()  // retained here for requestScreenRecordingAccess

    /// On-device labels and topics for history items; Settings › Intelligence observes it.
    let intelligence = IntelligenceCoordinator()
    private let historyStore: HistoryStore
    private let clipboardMonitor = ClipboardMonitor()
    private let launchAtLoginController = LaunchAtLoginController()
    private let searchEngine = HistorySearchEngine()
    private let missingWindowError = NSError(
        domain: "Edison.Share",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "No active window available for sharing."]
    )

    private let enableRuntimeServices: Bool
    private let frontmostApplicationProvider: () -> NSRunningApplication?
    private let pasteBackCoordinatorOverride: PasteBackCoordinator?
    private let accessibilityPromptRequester: () -> Void
    private let accessibilityTrustProvider: () -> Bool
    private let accessibilitySettingsOpener: () -> Void
    private let screenRecordingSettingsOpener: () -> Void
    private let captureThumbnail = CaptureThumbnail()
    private let messageHUD = MessageHUD()
    private lazy var pasteBackCoordinator = pasteBackCoordinatorOverride ?? makePasteBackCoordinator()

    weak var windowRouter: WindowRouter? {
        didSet { captureCoordinator.windowRouter = windowRouter }
    }
    private(set) var lastActiveApp: NSRunningApplication?
    private var pasteBackTargetApp: NSRunningApplication?
    private(set) var isPasteInFlight = false
    /// Where the last deleted item sat in each collection, by collection ID.
    private var collectionPositionsForUndo: [UUID: Int] = [:]
    private var retentionTimer: Timer?
    private var activeAppObserver: NSObjectProtocol?
    private var shortcutActionRequestObserver: NSObjectProtocol?

    // MARK: - Init

    init(
        enableRuntimeServices: Bool = true,
        historyStore: HistoryStore = HistoryStore(),
        frontmostApplicationProvider: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
        pasteBackCoordinatorOverride: PasteBackCoordinator? = nil,
        initialLastActiveApp: NSRunningApplication? = nil,
        accessibilityPromptRequester: (() -> Void)? = nil,
        accessibilityTrustProvider: @escaping () -> Bool = { AXIsProcessTrusted() },
        accessibilitySettingsOpener: (() -> Void)? = nil,
        screenRecordingSettingsOpener: (() -> Void)? = nil
    ) {
        self.enableRuntimeServices = enableRuntimeServices
        self.historyStore = historyStore
        self.frontmostApplicationProvider = frontmostApplicationProvider
        self.pasteBackCoordinatorOverride = pasteBackCoordinatorOverride
        self.lastActiveApp = initialLastActiveApp
        self.settings = settingsStore.current
        self.accessibilityTrustProvider = accessibilityTrustProvider
        self.accessibilityPromptRequester = accessibilityPromptRequester ?? {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            // The dialog is asynchronous — re-check on next paste attempt via AXIsProcessTrusted().
        }
        self.accessibilitySettingsOpener = accessibilitySettingsOpener ?? {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
                return
            }
            NSWorkspace.shared.open(url)
        }
        self.screenRecordingSettingsOpener = screenRecordingSettingsOpener ?? {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
                return
            }
            NSWorkspace.shared.open(url)
        }

        // Build coordinators. Both must be assigned before any self-referencing closures
        // so Swift's definite initialization is satisfied.
        let coordinator = ClipboardCoordinator(
            historyStore: historyStore,
            clipboardMonitor: clipboardMonitor
        )
        self.clipboardCoordinator = coordinator

        // CaptureCoordinator is initialized with placeholder closures here; the real
        // closures are wired below after `self` is fully initialized.
        self.captureCoordinator = CaptureCoordinator(
            captureEngine: captureEngine,
            windowRouter: nil  // windowRouter is set externally after init
        )

        // All stored properties are now initialized — `self` is safe to use.

        refreshLaunchAtLoginStatus()

        // Wire clipboard coordinator callbacks.
        coordinator.historyLimit = { [weak self] in
            self?.settings.privacy.historyLimit ?? 500
        }
        coordinator.retentionDays = { [weak self] in
            self?.settings.privacy.retentionDays
        }
        coordinator.onHistoryChanged = { [weak self] liveItemIDs in
            guard let self else { return }
            for index in self.collections.indices {
                self.collections[index].itemIDs.removeAll { !liveItemIDs.contains($0) }
            }
        }
        coordinator.onPersistRequested = { [weak self] in
            guard let self else { return }
            self.historyStore.save(items: self.clipboardCoordinator.historyItems, collections: self.collections)
        }
        coordinator.onItemAdded = { [weak self] item in
            self?.intelligence.itemAdded(item)
        }
        intelligence.isEnabled = { [weak self] in
            self?.settings.intelligence.isEnabled ?? false
        }
        intelligence.historyItems = { [weak self] in
            self?.clipboardCoordinator.historyItems ?? []
        }
        intelligence.applyUpdate = { [weak self] itemID, update in
            self?.clipboardCoordinator.updateIntelligence(itemID: itemID, update)
        }
        coordinator.onItemsReplaced = { [weak self] replacedIDs, newID in
            guard let self else { return }
            for index in self.collections.indices {
                guard let position = self.collections[index].itemIDs.firstIndex(where: replacedIDs.contains) else { continue }
                self.collections[index].itemIDs[position] = newID
                self.collections[index].itemIDs.removeAll(where: replacedIDs.contains)
            }
        }
        coordinator.onItemDeleted = { [weak self] itemID in
            guard let self else { return }
            self.collectionPositionsForUndo = [:]
            for index in self.collections.indices {
                guard let position = self.collections[index].itemIDs.firstIndex(of: itemID) else { continue }
                self.collectionPositionsForUndo[self.collections[index].id] = position
                self.collections[index].itemIDs.removeAll { $0 == itemID }
            }
        }
        coordinator.onDeleteUndone = { [weak self] itemID in
            guard let self else { return }
            for (collectionID, position) in self.collectionPositionsForUndo {
                guard let index = self.collections.firstIndex(where: { $0.id == collectionID }) else { continue }
                self.collections[index].itemIDs.insert(itemID, at: min(position, self.collections[index].itemIDs.count))
            }
            self.collectionPositionsForUndo = [:]
        }

        // Wire capture coordinator closures (closures reference self, safe now).
        captureCoordinator.addToHistory = { [weak self] item in
            self?.clipboardCoordinator.addToHistory(item)
        }
        captureCoordinator.writeToClipboard = { [weak self] pngData in
            self?.clipboardCoordinator.writeScreenshotToClipboard(pngData)
        }
        captureCoordinator.publishEditorCopy = { [weak self] job in
            self?.clipboardCoordinator.writeScreenshotToClipboard(job) ?? false
        }
        captureCoordinator.historyItems = { [weak self] in
            self?.clipboardCoordinator.historyItems ?? []
        }
        captureCoordinator.setHistoryItems = { [weak self] items in
            self?.clipboardCoordinator.setHistoryItems(items)
        }
        captureCoordinator.promoteItemToFront = { [weak self] id in
            self?.clipboardCoordinator.promoteItemToFront(itemID: id)
        }
        captureCoordinator.currentSettings = { [weak self] in
            self?.settings ?? .default
        }
        captureCoordinator.closeEditor = { [weak self] in
            self?.closeEditorImmediately()
        }
        captureCoordinator.presentError = { [weak self] error, title in
            self?.present(error: error, title: title)
        }
        captureCoordinator.showThumbnail = { [weak self] session, displayID, fadeIn in
            guard let self else { return }
            let screen = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
            }
            self.captureThumbnail.show(
                draft: session.draft,
                image: session.shownImage,
                on: screen,
                fadeIn: fadeIn
            ) { [weak self, decoded = session.decodedImage] in
                // A click on the thumbnail carries it from the thumbnail's frame to the editor canvas. The editor takes
                // over the decoded capture, which the session itself doesn't keep.
                withExtendedLifetime(decoded) {
                    self?.captureCoordinator.openEditor(for: session.duplicateForEditing(), from: .thumbnail)
                }
            }
        }
        captureCoordinator.thumbnailHold = { [weak self] session, displayID in
            guard let self else { return }
            let screen = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
            }
            // Clicks on the landing spot retarget the carrier; a right swipe takes the thumbnail from the carrier.
            self.captureThumbnail.hold(
                draft: session.draft,
                image: session.shownImage,
                on: screen,
                onOpen: { [weak self, decoded = session.decodedImage] in
                    withExtendedLifetime(decoded) {
                        self?.captureCoordinator.openEditor(for: session.duplicateForEditing(), from: .thumbnail)
                    }
                },
                carrierRectForSwipe: { [weak self] in
                    self?.captureCoordinator.thumbnailSwipedWhileHeld()
                }
            )
        }
        captureCoordinator.thumbnailClose = { [weak self] in self?.captureThumbnail.close() ?? false }
        captureCoordinator.thumbnailReveal = { [weak self] frame in
            self?.captureThumbnail.reveal(atGlobalFrame: frame)
        }
        captureCoordinator.requestScreenRecordingAccess = { [weak self] in
            self?.requestScreenRecordingAccess()
        }

        // Forward both coordinators' objectWillChange into AppState's objectWillChange
        // so views that observe AppState get re-rendered when coordinator state changes.
        coordinatorCancellable = coordinator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
        captureCoordinatorCancellable = captureCoordinator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }

        // Recomputes filteredItems exactly once per actual change to any of its inputs, using
        // the values Combine hands us (never `self.`) — @Published publishes on willSet, so
        // reading self's stored properties here would see last turn's value, not this one.
        filteredItemsCancellable = Publishers.CombineLatest4($activeQuery, $selectedTypeFilter, $selectedCollectionID, $collections)
            .combineLatest(coordinator.$historyItems, $relatedItems)
            .sink { [weak self] inputs, historyItems, related in
                guard let self else { return }
                let (query, typeFilter, collectionID, collections) = inputs
                self.filteredItems = Self.computeFilteredItems(
                    query: query,
                    typeFilter: typeFilter,
                    collectionID: collectionID,
                    collections: collections,
                    historyItems: historyItems,
                    relatedItemIDs: related.query == query ? related.itemIDs : [],
                    searchEngine: self.searchEngine
                )
            }

        relatedItemsCancellable = $activeQuery
            .removeDuplicates()
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] query in
                self?.findRelatedItems(for: query)
            }

        guard enableRuntimeServices else { return }

        historyStore.loadAsync { [weak self] loadedItems, loadedCollections in
            Task { @MainActor in
                guard let self else { return }
                self.historyLoadProblem = self.historyStore.loadProblem
                self.clipboardCoordinator.setHistoryItems(loadedItems)
                self.clipboardCoordinator.reconcileStoredFiles()
                self.clipboardCoordinator.reconcileIntelligenceVectors()
                self.collections = loadedCollections
                // Applies retention while the app wasn't running, not just when settings are saved.
                self.clipboardCoordinator.trimHistoryToSettingsLimit()
                if self.settingsStore.isHistoryPaused { self.setHistoryPaused(true) }
                self.clipboardCoordinator.startMonitor()
                self.intelligence.start()
                self.onHistoryLoaded?()
            }
        }

        // Copies also apply the age limit; this covers a Mac left alone. An overdue timer fires on wake.
        let retentionTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clipboardCoordinator.trimHistoryToSettingsLimit() }
        }
        retentionTimer.tolerance = 300
        self.retentionTimer = retentionTimer

        hotKeyCenter.updateHandler { [weak self] action in
            Task { @MainActor in
                self?.handle(hotKeyAction: action)
            }
        }
        hotKeyCenter.apply(shortcuts: shortcutStore.current)
        failedShortcutActions = hotKeyCenter.failedRegistrations

        shortcutActionRequestObserver = NotificationCenter.default.addObserver(
            forName: .edisonShortcutActionRequested,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let rawValue = note.object as? String,
                  let action = ShortcutAction(rawValue: rawValue) else { return }

            MainActor.assumeIsolated {
                self?.perform(action: action)
            }
        }

        activeAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                self?.lastActiveApp = app
            }
        }
    }

    /// Writes any history save still waiting in `HistoryStore` before the app quits.
    func flushHistory() {
        do {
            try captureCoordinator.saveUnsavedEdits()
        } catch {
            Log.capture.error("Couldn't save unsaved edits – \(error.localizedDescription)")
        }
        clipboardCoordinator.finishPendingDelete()
        historyStore.flush()
    }

    // MARK: - deinit
    //
    // Decision: remove NotificationCenter observers synchronously, not via
    // Task { @MainActor in }. Both observers are opaque tokens returned by the
    // block-based addObserver(forName:object:queue:using:) API; the underlying
    // NotificationCenter and NSWorkspace.notificationCenter removeObserver(_:)
    // calls are documented as thread-safe and do not require the main actor.
    //
    // A Task-based removal is unsafe at process exit: Swift Concurrency tasks
    // enqueued during deinit may never execute if the run-loop is torn down first,
    // leaking the observer registration. In practice the OS cleans up all observer
    // state on process exit anyway, but synchronous removal is more correct and
    // avoids any log noise from dangling observers if AppState is deallocated
    // mid-session (e.g. during unit tests).
    deinit {
        // Coordinator handles clipboardMonitor.stop() in its own cleanup.
        retentionTimer?.invalidate()
        if let shortcutActionRequestObserver {
            NotificationCenter.default.removeObserver(shortcutActionRequestObserver)
        }
        if let activeAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeAppObserver)
        }
    }

    // MARK: - Shortcut / action handling

    func handle(hotKeyAction: ShortcutAction) {
        perform(action: hotKeyAction)
    }

    /// Triggers the macOS system accessibility permission prompt.
    /// Call from a user-initiated action (e.g., Settings button) — not from the paste hot path.
    func refreshAccessibilityTrust() {
        let trusted = accessibilityTrustProvider()
        guard trusted != isAccessibilityTrusted else { return }
        isAccessibilityTrusted = trusted
    }

    func requestAccessibilityAccess() {
        accessibilityPromptRequester()
        accessibilitySettingsOpener()
    }

    func requestScreenRecordingAccess() {
        _ = captureEngine.requestScreenRecordingPermission()
        screenRecordingSettingsOpener()
        refreshPermissionStatuses()
    }

    func refreshPermissionStatuses() {
        captureCoordinator.refreshPermissionStatuses()
    }

    private func perform(action: ShortcutAction) {
        switch action {
        case .openHub:
            toggleHubFromShortcut()
        case .captureScreenshot:
            Task { await startCapture(.screenshot) }
        case .captureWindow:
            Task { await startCapture(.window) }
        case .captureFullScreen:
            Task { await startCapture(.fullScreen) }
        case .capturePreviousArea:
            Task { await startCapture(.previousArea) }
        case .editLastScreenshot:
            editLastScreenshot()
        case .toggleHistoryPause:
            setHistoryPaused(!isHistoryPaused)
        case .openSettings:
            windowRouter?.openSettings()
        case .pasteAsPlainText:
            pasteClipboardAsPlainText()
        }
    }

    func save(shortcuts: ShortcutSet) {
        shortcutStore.save(shortcuts)
        hotKeyCenter.apply(shortcuts: shortcuts)
        failedShortcutActions = hotKeyCenter.failedRegistrations
    }

    func save(settings: AppSettings) {
        let intelligenceWasEnabled = self.settings.intelligence.isEnabled
        self.settings = settings
        settingsStore.save(settings)
        if settings.intelligence.isEnabled != intelligenceWasEnabled, enableRuntimeServices {
            if settings.intelligence.isEnabled {
                intelligence.start()
            } else {
                intelligence.stop()
            }
        }
        refreshLaunchAtLogin(settings.general.launchAtLogin)
        clipboardCoordinator.trimHistoryToSettingsLimit()
    }

    /// Remembers the editor's last-used colour and size without the side effects of `save(settings:)`.
    func updateEditorDefaultStyle(_ style: AnnotationStyleSettings) {
        guard settings.editor.defaultStyle != style else { return }
        settings.editor.defaultStyle = style
        settingsStore.save(settings)
    }

    func restoreDefaultSettings() {
        save(settings: .default)
    }

    // MARK: - Collections

    func createCollection(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let existing = collections.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            selectedCollectionID = existing.id
            return
        }

        let collection = ItemCollection(name: trimmed)
        collections.insert(collection, at: 0)
        selectedCollectionID = collection.id
        clipboardCoordinator.persistHistory()
    }

    func deleteCollection(id: UUID) {
        collections.removeAll { $0.id == id }
        if selectedCollectionID == id {
            selectedCollectionID = nil
        }
        clipboardCoordinator.persistHistory()
    }

    func addItem(_ itemID: UUID, toCollection collectionID: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        guard !collections[index].itemIDs.contains(itemID) else { return }

        collections[index].itemIDs.insert(itemID, at: 0)
        clipboardCoordinator.persistHistory()
    }

    func removeItem(_ itemID: UUID, fromCollection collectionID: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return }

        collections[index].itemIDs.removeAll { $0 == itemID }
        clipboardCoordinator.persistHistory()
    }

    func toggleItem(_ itemID: UUID, inCollection collectionID: UUID) {
        guard let collection = collections.first(where: { $0.id == collectionID }) else { return }
        if collection.itemIDs.contains(itemID) {
            removeItem(itemID, fromCollection: collectionID)
        } else {
            addItem(itemID, toCollection: collectionID)
        }
    }

    @discardableResult
    func toggleItem(_ itemID: UUID, inCollectionAt index: Int) -> Bool {
        guard collections.indices.contains(index) else { return false }
        toggleItem(itemID, inCollection: collections[index].id)
        return true
    }

    func cycleSelectedCollection(delta: Int) {
        guard !collections.isEmpty, delta != 0 else {
            if collections.isEmpty { selectedCollectionID = nil }
            return
        }
        let slots: [UUID?] = [nil] + collections.map(\.id)
        let currentIndex = slots.firstIndex(of: selectedCollectionID) ?? 0
        let nextIndex = ((currentIndex + delta) % slots.count + slots.count) % slots.count
        selectedCollectionID = slots[nextIndex]
    }

    func collectionContains(_ itemID: UUID, collectionID: UUID) -> Bool {
        collections
            .first(where: { $0.id == collectionID })?
            .itemIDs
            .contains(itemID) ?? false
    }

    // MARK: - Clipboard / history delegation

    func toggleFavorite(itemID: UUID) {
        clipboardCoordinator.toggleFavorite(itemID: itemID)
    }

    func deleteItem(itemID: UUID) {
        clipboardCoordinator.deleteItem(itemID: itemID)
    }

    func undoDelete() {
        clipboardCoordinator.undoDelete()
    }

    func dragItemProvider(for item: ClipboardItem) -> NSItemProvider {
        clipboardCoordinator.dragItemProvider(for: item)
    }

    func copyToClipboard(itemID: UUID) {
        guard let item = clipboardCoordinator.historyItems.first(where: { $0.id == itemID }) else { return }
        _ = clipboardCoordinator.writeItemToClipboard(item)
    }

    func pasteItem(itemID: UUID, mode: ClipboardWriteMode = .sourceFormatting) {
        guard let item = clipboardCoordinator.historyItems.first(where: { $0.id == itemID }) else { return }
        pasteResolvedItem(item, mode: mode)
    }

    func pasteSelection(
        from items: [ClipboardItem],
        selectedItemID: UUID?,
        mode: ClipboardWriteMode = .sourceFormatting
    ) {
        guard let item = PasteSelectionResolver.resolve(from: items, selectedItemID: selectedItemID) else { return }
        pasteResolvedItem(item, mode: mode)
    }

    func dismissHub() {
        guard !isPasteInFlight else { return }
        clearPasteBackContext()
        windowRouter?.dismissHub()
    }

    func clearHistory() {
        // Collections are kept, emptied; only the items go.
        for index in collections.indices {
            collections[index].itemIDs.removeAll()
        }
        clipboardCoordinator.clearHistory()
    }

    func exportItem(itemID: UUID) {
        guard let item = clipboardCoordinator.historyItems.first(where: { $0.id == itemID }) else { return }
        do {
            let export = try makeExportPayload(for: item)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = export.defaultFileName
            panel.allowedContentTypes = [export.contentType]
            panel.canCreateDirectories = true

            if let window = NSApp.keyWindow {
                panel.beginSheetModal(for: window) { [weak self] response in
                    guard response == .OK, let url = panel.url else { return }
                    self?.writeExportPayload(export, to: url)
                }
            } else if panel.runModal() == .OK, let url = panel.url {
                writeExportPayload(export, to: url)
            }
        } catch {
            present(error: error, title: "Export Failed")
        }
    }

    func shareItem(itemID: UUID) {
        guard let item = clipboardCoordinator.historyItems.first(where: { $0.id == itemID }) else { return }
        do {
            let shareItems = try makeShareItems(for: item)
            let picker = NSSharingServicePicker(items: shareItems)
            guard let window = NSApp.keyWindow, let contentView = window.contentView else {
                throw missingWindowError
            }

            // Share is chosen from the card's context menu, so the pointer is on or next to that card.
            let pointer = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let origin = contentView.bounds.contains(pointer)
                ? pointer
                : NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
            picker.show(relativeTo: NSRect(origin: origin, size: NSSize(width: 1, height: 1)), of: contentView, preferredEdge: .minY)
        } catch {
            present(error: error, title: "Share Failed")
        }
    }

    // MARK: - Editor

    func requestEditorClose() {
        guard let activeScreenshotSession else {
            closeEditorImmediately()
            return
        }
        activeScreenshotSession.commitTextDraft(style: settings.editor.defaultStyle)
        if activeScreenshotSession.hasUnsavedChanges {
            showEditorDiscardAlert = true
            return
        }
        captureCoordinator.lastScreenshotSession = activeScreenshotSession.duplicateForEditing()
        closeEditorImmediately()
    }

    func discardAndCloseEditor() {
        if let activeScreenshotSession {
            captureCoordinator.lastScreenshotSession = activeScreenshotSession.duplicateForEditing()
        }
        showEditorDiscardAlert = false
        closeEditorImmediately()
    }

    func closeEditorImmediately() {
        TemporaryFiles.purge(.dragOut)
        showEditorDiscardAlert = false
        captureCoordinator.editorWillClose()
        windowRouter?.dismissEditor()
        captureCoordinator.activeScreenshotSession = nil
    }

    /// Opens any history image in the annotation editor. Saving creates a new history item,
    /// so the original is never overwritten.
    func editImageItem(itemID: UUID) {
        guard let item = historyItems.first(where: { $0.id == itemID }),
              case let .image(image) = item.payload else { return }
        do {
            let data = try ImageStore.load(relativePath: image.imagePath)
            let draft = ScreenshotDraft(baseImageData: data, fileNameHint: settings.defaultFileName())
            let session = ScreenshotSession(draft: draft, committedSnapshot: .empty)
            dismissHub()
            captureCoordinator.openEditor(for: session)
        } catch {
            present(error: error, title: "Couldn't Open Image")
        }
    }

    /// Opens a link in the default browser or reveals a file in Finder.
    /// Appends a search token (such as `topic:git`) unless the query already has it.
    func addSearchToken(_ token: String) {
        let existing = activeQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !existing.contains(where: { $0.caseInsensitiveCompare(token) == .orderedSame }) else { return }
        activeQuery = (existing + [token]).joined(separator: " ")
    }

    private func findRelatedItems(for query: String) {
        relatedItemsTask?.cancel()
        let words = HistorySearchQuery(query).terms.joined(separator: " ")
        guard settings.intelligence.isEnabled, words.count >= 3 else {
            setRelatedItems(RelatedItems(query: query))
            return
        }
        let candidates = historyItems.map(\.id)
        relatedItemsTask = Task { [weak self] in
            let itemIDs = await Task.detached(priority: .userInitiated) {
                SemanticSearchIndex.shared.matches(for: words, among: candidates)
            }.value
            guard !Task.isCancelled, let self, self.activeQuery == query else { return }
            self.setRelatedItems(RelatedItems(query: query, itemIDs: itemIDs))
        }
    }

    /// Every assignment searches the history again, so going from no related items to none is skipped.
    private func setRelatedItems(_ new: RelatedItems) {
        guard !new.itemIDs.isEmpty || !relatedItems.itemIDs.isEmpty else { return }
        relatedItems = new
    }

    func openItem(itemID: UUID) {
        guard let item = historyItems.first(where: { $0.id == itemID }) else { return }
        if let url = item.linkURL {
            dismissHub()
            NSWorkspace.shared.open(url)
        } else if case .fileURL = item.payload {
            dismissHub()
            NSWorkspace.shared.activateFileViewerSelecting(FileBookmarks.readableURLs(for: item))
        } else if case .image = item.payload {
            editImageItem(itemID: itemID)
        }
    }

    func setHistoryPaused(_ paused: Bool) {
        isHistoryPaused = paused
        clipboardMonitor.isPaused = paused
        if enableRuntimeServices { settingsStore.isHistoryPaused = paused }
        NotificationCenter.default.post(name: .edisonHistoryPauseChanged, object: paused)
    }

    func editLastScreenshot() {
        guard let lastScreenshotSession else {
            let message = "There is no previous screenshot to edit yet."
            captureCoordinator.captureError = message
            messageHUD.show(message: message)
            return
        }
        captureCoordinator.openEditor(for: lastScreenshotSession.duplicateForEditing())
    }

    func keepActiveScreenshot() {
        guard let activeScreenshotSession else { return }
        captureCoordinator.exportEditorScreenshot(activeScreenshotSession)
    }

    func copyActiveScreenshot(closeAfterwards: Bool = false) {
        guard let activeScreenshotSession else { return }
        captureCoordinator.exportEditorScreenshot(activeScreenshotSession, copy: true, closeAfterwards: closeAfterwards)
    }

    func saveActiveScreenshot() {
        guard let activeScreenshotSession, !editorExportInProgress else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = PNGFileName.make(from: settings.defaultFileName())
        if let defaultSaveFolderPath = settings.capture.defaultSaveFolderPath {
            panel.directoryURL = URL(fileURLWithPath: defaultSaveFolderPath, isDirectory: true)
        }

        let save: (URL) -> Void = { [weak self] url in
            self?.captureCoordinator.exportEditorScreenshot(activeScreenshotSession, destination: url)
        }
        if let editorWindow = windowRouter?.editorWindow {
            panel.beginSheetModal(for: editorWindow) { response in
                guard response == .OK, let url = panel.url else { return }
                save(url)
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            save(url)
        }
    }

    // MARK: - Diagnostics

    func revealStorageFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([HistoryStore.storageDirectory])
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "edison-diagnostics.txt"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let diagnostics = """
        Edison Diagnostics
        Generated: \(ISO8601DateFormatter().string(from: .now))
        Screen Recording Access: \(screenRecordingAccessGranted)
        Accessibility Access: \(AXIsProcessTrusted())
        Failed Shortcuts: \(failedShortcutActions.map(\.title).joined(separator: ", "))
        History Count: \(clipboardCoordinator.historyItems.count)
        Collections Count: \(collections.count)
        Last Capture Failure: \(lastCaptureFailureReason ?? "None")
        Launch At Login: \(launchAtLoginStatusDescription)
        Settings: \(String(describing: settings))
        """

        do {
            try diagnostics.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            present(error: error, title: "Diagnostics Export Failed")
        }
    }

    // MARK: - Private helpers

    private func refreshLaunchAtLogin(_ isEnabled: Bool) {
        launchAtLoginController.setEnabled(isEnabled)
        launchAtLoginErrorMessage = launchAtLoginController.lastErrorMessage
        refreshLaunchAtLoginStatus()
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLoginController.refreshStatus()
        launchAtLoginErrorMessage = launchAtLoginController.lastErrorMessage
        launchAtLoginStatusDescription = launchAtLoginController.statusDescription
    }

    private func toggleHubFromShortcut() {
        let signposter = Log.performance
        let state = signposter.beginInterval("Hub Toggle")
        defer { signposter.endInterval("Hub Toggle", state) }

        guard let windowRouter else { return }

        if windowRouter.isHubPresented {
            dismissHub()
        } else {
            capturePasteBackTargetApp()
            windowRouter.openHub()
        }
    }

    private func capturePasteBackTargetApp() {
        let frontmostApplication = frontmostApplicationProvider()
        if let frontmostApplication,
           frontmostApplication.bundleIdentifier != Bundle.main.bundleIdentifier {
            pasteBackTargetApp = frontmostApplication
        } else if NSApp.mainWindow?.isVisible == true {
            // The editor or Settings is in front. The Hub is never the main window.
            pasteBackTargetApp = .current
        } else {
            pasteBackTargetApp = lastActiveApp
        }
    }

    private func clearPasteBackContext() {
        pasteBackTargetApp = nil
    }

    private func pasteResolvedItem(
        _ item: ClipboardItem,
        mode: ClipboardWriteMode = .sourceFormatting
    ) {
        guard !isPasteInFlight else { return }

        isPasteInFlight = true
        accessibilityDenied = false
        let targetApp = pasteBackTargetApp ?? lastActiveApp

        pasteBackCoordinator.run(
            item: item,
            targetApp: targetApp,
            mode: mode,
            onAccessibilityDenied: { [weak self] in
                self?.handleAccessibilityDeniedForPasteBack()
            },
            completion: { [weak self] in
                self?.finishPasteBack()
            }
        )
    }

    /// The global "Paste Clipboard as Plain Text" shortcut: strips the clipboard to its text and pastes it into the app
    /// in front, whether or not the Hub is open.
    func pasteClipboardAsPlainText() {
        guard !isPasteInFlight else { return }

        capturePasteBackTargetApp()
        let targetApp = pasteBackTargetApp ?? lastActiveApp
        isPasteInFlight = true
        accessibilityDenied = false

        pasteBackCoordinator.run(
            prepareClipboard: { [weak self] in
                guard let self else { return false }
                guard self.clipboardCoordinator.rewriteClipboardAsPlainText() else {
                    self.messageHUD.show(message: "The clipboard has no text to paste as plain text.")
                    return false
                }
                return true
            },
            targetApp: targetApp,
            onAccessibilityDenied: { [weak self] in
                self?.handleAccessibilityDeniedForPasteBack()
            },
            completion: { [weak self] in
                self?.finishPasteBack()
            }
        )
    }

    private func finishPasteBack() {
        isPasteInFlight = false
        clearPasteBackContext()
    }

    private func handleAccessibilityDeniedForPasteBack() {
        Log.permissions.info("Accessibility not granted; paste-back unavailable")
        accessibilityDenied = true
        // Craft rule 13: this is a status with an optional fix, not a decision, so it is a
        // banner, not a modal alert that blocks whatever the hotkey interrupted.
        messageHUD.show(
            message: "Copied — press ⌘V to paste. To paste for you, Edison needs Accessibility access.",
            actions: [HubMessageBanner.Action(title: "Open Accessibility Settings") { [weak self] in
                self?.requestAccessibilityAccess()
            }]
        )
    }

    private func makePasteBackCoordinator() -> PasteBackCoordinator {
        PasteBackCoordinator(
            writeItemToClipboard: { [weak self] item, mode in
                self?.clipboardCoordinator.writeItemToClipboard(item, mode: mode) ?? false
            },
            dispatchPaste: { [weak self] pid in
                guard pid == ProcessInfo.processInfo.processIdentifier else {
                    PasteBackCoordinator.dispatchPaste(to: pid)
                    return
                }
                if !NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) {
                    self?.messageHUD.show(message: "Copied. There's no text field here to paste into.")
                }
            },
            closeHub: { [weak self] in
                self?.windowRouter?.dismissHubForPasteBack()
            }
        )
    }

    // MARK: - Capture (delegated to CaptureCoordinator)

    private func startCapture(_ request: CaptureRequest) async {
        await captureCoordinator.startCapture(request)
    }

    private enum ExportSource {
        case data(Data)
        case file(URL)
    }

    /// Text and images are named like captures, after the item's date; a file keeps its name and is copied as is.
    private func makeExportPayload(
        for item: ClipboardItem
    ) throws -> (source: ExportSource, defaultFileName: String, contentType: UTType) {
        let baseName = settings.defaultFileName(at: item.createdAt)
        switch item.payload {
        case let .text(value):
            guard let data = value.data(using: .utf8) else {
                throw CocoaError(.fileWriteInapplicableStringEncoding)
            }
            return (.data(data), "\(baseName).txt", .plainText)
        case let .image(image):
            let data = try ImageStore.load(relativePath: image.imagePath)
            return (.data(data), "\(baseName).png", .png)
        case .fileURL:
            let url = FileBookmarks.readableURLs(for: item)[0]
            let filename = url.lastPathComponent.isEmpty ? baseName : url.lastPathComponent
            let contentType = UTType(filenameExtension: url.pathExtension) ?? .data
            return (.file(url), filename, contentType)
        }
    }

    private func writeExportPayload(
        _ payload: (source: ExportSource, defaultFileName: String, contentType: UTType),
        to url: URL
    ) {
        do {
            switch payload.source {
            case let .data(data):
                try data.write(to: url, options: .atomic)
            case let .file(sourceURL):
                try FileExport.copyReplacingItem(at: url, from: sourceURL)
            }
        } catch {
            present(error: error, title: "Export Failed")
        }
    }

    private func makeShareItems(for item: ClipboardItem) throws -> [Any] {
        switch item.payload {
        case let .text(value):
            return [clipboardCoordinator.attributedText(of: item) ?? value]
        case let .image(image):
            // The stored PNG under the item's file name, not a re-encoded NSImage.
            let data = try ImageStore.load(relativePath: image.imagePath)
            let url = try TemporaryFiles.url(
                in: .dragOut,
                subfolder: item.id.uuidString,
                fileName: settings.defaultFileName(at: item.createdAt) + ".png"
            )
            try data.write(to: url, options: .atomic)
            return [url]
        case .fileURL:
            return FileBookmarks.readableURLs(for: item)
        }
    }

    /// A floating banner, not `NSAlert.runModal()`: export/save/commit errors can be triggered from a
    /// hotkey while another app is active, and a modal alert can open behind it and block the run loop.
    private func present(error: Error, title: String) {
        messageHUD.show(message: "\(title): \(error.localizedDescription)")
    }
}

extension Notification.Name {
    static let edisonScreenshotCaptured = Notification.Name("edison.screenshot.captured")
    static let edisonShortcutActionRequested = Notification.Name("edison.shortcut-action.requested")
    static let edisonCaptureFailed = Notification.Name("edison.capture.failed")
    static let edisonHistoryPauseChanged = Notification.Name("edison.history.pause-changed")
}
