import AppKit
import AudioToolbox
import Combine
import Foundation
import OSLog

// MARK: - CaptureCoordinator
//
// Owns capture/screenshot session state and coordinates the full lifecycle:
// capture -> session -> commit -> history + clipboard.
//
// Created and owned by AppState. AppState preserves its public API by
// delegating to this coordinator. The clipboard seam is explicit: two
// injected closures (addToHistory, writeToClipboard) allow
// CaptureCoordinator to call back into ClipboardCoordinator through AppState
// without a direct dependency between the two coordinators.

@MainActor
final class CaptureCoordinator: ObservableObject {

    // MARK: - Published state

    @Published var activeScreenshotSession: ScreenshotSession?
    @Published var lastScreenshotSession: ScreenshotSession?
    @Published var captureError: String?
    @Published private(set) var editorExportInProgress = false
    @Published private(set) var screenRecordingAccessGranted: Bool
    @Published private(set) var lastCaptureFailureReason: String?
    /// Set once a capture was refused for lack of Screen Recording access. macOS only applies a grant
    /// made afterwards in System Settings once Edison relaunches, so Settings offers Quit & Reopen
    /// instead of claiming the grant alone fixed it.
    @Published private(set) var needsRelaunchForScreenRecording = false

    // MARK: - Dependencies

    private let captureEngine: CaptureEngine
    private let imageStore: ImageStore.Type
    private let messageHUD = MessageHUD()
    private var activationObserver: NSObjectProtocol?
    weak var windowRouter: WindowRouter?

    // MARK: - Injected closures

    /// Called when a screenshot becomes a ClipboardItem in history.
    var addToHistory: (ClipboardItem) -> Void

    /// Copies a screenshot's PNG without recording it in history a second time.
    var writeToClipboard: (Data) -> Void
    var publishEditorCopy: (ScreenshotPNGJob) -> Bool = { _ in false }
    var encodeEditorPNG: ScreenshotPNGJob.Encoder = { try $0.encode() }

    /// Called when the coordinator needs to look up an existing item in history
    /// (for in-place update during commit). Injected by AppState.
    var historyItems: () -> [ClipboardItem]

    /// Called to replace the full history slice (used for in-place image updates).
    var setHistoryItems: ([ClipboardItem]) -> Void

    /// Called to promote an item to front of history after in-place update.
    var promoteItemToFront: (UUID) -> Void

    /// Provides the current AppSettings (filename template, editor prefs, etc.)
    var currentSettings: () -> AppSettings

    /// Called when editor should be closed (delegates back to AppState).
    var closeEditor: () -> Void

    /// Called to present an NSAlert for errors.
    var presentError: (Error, String) -> Void

    /// Holds the thumbnail at its final frame while a carrier travels toward it (transparent; clicks and right
    /// swipes on it are live). AppState wires this to `CaptureThumbnail.hold`.
    var thumbnailHold: (ScreenshotSession, CGDirectDisplayID?) -> Void = { _, _ in }
    /// Reveals the held thumbnail. A non-nil frame moves it first. AppState wires this to `CaptureThumbnail.reveal`.
    var thumbnailReveal: (CGRect?) -> Void = { _ in }
    /// Closes the thumbnail and says whether there was one. AppState wires this to `CaptureThumbnail.close`.
    var thumbnailClose: () -> Bool = { false }
    private var isClearingScreen = false

    /// Shows the floating thumbnail for a capture that went to history instead of the editor. The last
    /// argument asks for the opacity-only fade (Reduce Motion or a fallback) rather than a carrier landing.
    var showThumbnail: (ScreenshotSession, CGDirectDisplayID?, _ fadeIn: Bool) -> Void = { _, _, _ in }

    // MARK: - Capture carrier (CK-247)

    /// Where an editor carrier starts: the captured selection (open editor after capture), the thumbnail
    /// (thumbnail click), or nowhere (menu and other entry points, which open the editor without motion).
    enum CarrierSource: Equatable {
        case none
        case selection
        case thumbnail
    }

    /// Read by tests; only the coordinator drives it.
    let carrier = CaptureCarrier()
    /// Runs when the current carrier lands or is interrupted: reveals the thumbnail or the editor.
    private var pendingReveal: (() -> Void)?
    /// The capture whose pixels the carrier shows, and whether it is on its way to the editor.
    private var carriedDraftID: UUID?
    private var carrierTargetsEditor = false
    /// Bumped to drop a landing that a newer capture or an interruption has superseded.
    private var landingToken = 0
    private var screenObserver: NSObjectProtocol?

    /// Reads the system setting when a motion starts, so a change in System Settings applies to the next capture.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// How many 0.02 s turns a landed carrier waits for the editor to draw the capture.
    var editorDrawTurns = 50

    /// Called when the user asks for Screen Recording access: prompts and opens the System Settings pane.
    var requestScreenRecordingAccess: () -> Void

    // MARK: - Init

    init(
        captureEngine: CaptureEngine,
        imageStore: ImageStore.Type = ImageStore.self,
        windowRouter: WindowRouter?,
        addToHistory: @escaping (ClipboardItem) -> Void = { _ in },
        writeToClipboard: @escaping (Data) -> Void = { _ in },
        historyItems: @escaping () -> [ClipboardItem] = { [] },
        setHistoryItems: @escaping ([ClipboardItem]) -> Void = { _ in },
        promoteItemToFront: @escaping (UUID) -> Void = { _ in },
        currentSettings: @escaping () -> AppSettings = { .default },
        closeEditor: @escaping () -> Void = {},
        presentError: @escaping (Error, String) -> Void = { _, _ in },
        requestScreenRecordingAccess: @escaping () -> Void = {}
    ) {
        self.captureEngine = captureEngine
        self.imageStore = imageStore
        self.windowRouter = windowRouter
        self.addToHistory = addToHistory
        self.writeToClipboard = writeToClipboard
        self.historyItems = historyItems
        self.setHistoryItems = setHistoryItems
        self.promoteItemToFront = promoteItemToFront
        self.currentSettings = currentSettings
        self.closeEditor = closeEditor
        self.presentError = presentError
        self.requestScreenRecordingAccess = requestScreenRecordingAccess
        self.screenRecordingAccessGranted = CGPreflightScreenCaptureAccess()

        // Catches a Screen Recording grant made in System Settings while Edison was in the background,
        // without waiting for the user to open Settings and press Refresh Status.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissionStatuses()
            }
        }

        // A display change during motion cancels the carrier, and the thumbnail or editor appears at once.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Also posted when only the Dock or menu bar changed; the motion can go on then.
                guard let self, !NSScreen.screens.contains(where: { $0.frame == self.carrier.displayFrame }) else { return }
                self.interruptCarrier()
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    // MARK: - Permission

    func refreshPermissionStatuses() {
        screenRecordingAccessGranted = CGPreflightScreenCaptureAccess()
    }

    /// Quits and relaunches Edison so a Screen Recording grant made after launch takes effect.
    func quitAndReopen() {
        SingleInstance.willRelaunch()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in }
        NSApp.terminate(nil)
    }

    // MARK: - Capture

    var canCapturePreviousArea: Bool {
        captureEngine.previousArea(settings: currentSettings()) != nil
    }

    func startCapture(_ request: CaptureRequest) async {
        guard !isClearingScreen, !captureEngine.focusOpenSelection() else { return }
        // A new capture during travel ends the old carrier at its end state; the new one starts over.
        interruptCarrier()
        if thumbnailClose() {
            // The closed thumbnail stays in the screen's pixels until the next redraw.
            isClearingScreen = true
            try? await Task.sleep(for: .milliseconds(60))
            isClearingScreen = false
        }
        screenRecordingAccessGranted = CGPreflightScreenCaptureAccess()
        let result = await captureEngine.capture(request, settings: currentSettings())
        await handleCaptureResult(result)
    }

    func handleCaptureResult(_ result: CaptureResult) async {
        let settings = currentSettings()
        switch result {
        case let .captured(captured, displayID, rect):
            let draft = ScreenshotDraft(
                pngJob: captured.pngJob,
                fileNameHint: settings.defaultFileName(),
                captureDisplayID: displayID,
                captureRect: rect
            )
            await present(draft, pixels: NSImage(cgImage: captured.cgImage, size: captured.pointSize), settings: settings)
        case let .success(data, displayID, rect):
            let draft = ScreenshotDraft(
                baseImageData: data,
                fileNameHint: settings.defaultFileName(),
                captureDisplayID: displayID,
                captureRect: rect
            )
            await present(draft, pixels: nil, settings: settings)

        case .cancelled:
            captureError = nil
            windowRouter?.yieldFocusIfIdle()
        case .permissionDenied:
            screenRecordingAccessGranted = false
            needsRelaunchForScreenRecording = true
            lastCaptureFailureReason = "Screen Recording permission is required before Edison can capture screenshots."
            captureError = lastCaptureFailureReason
            presentScreenRecordingPermissionPrompt()
        case let .failure(reason):
            lastCaptureFailureReason = reason
            captureError = reason
            Log.capture.error("Capture failed – \(reason)")
            // Capture often starts from a hotkey with the Hub closed, so the failure must surface on
            // its own rather than wait inside a window nobody has open.
            messageHUD.show(message: reason)
        }
    }

    /// Shows a new capture and puts it in history. `pixels` is nil when the capture exists only as a PNG.
    private func present(_ draft: ScreenshotDraft, pixels: NSImage?, settings: AppSettings) async {
        CaptureSound.play()
        captureError = nil
        lastCaptureFailureReason = nil
        let session = ScreenshotSession(draft: draft)
        let copies = settings.capture.defaultResult == .copyAndOpenEditor
        let savesNow = copies || !settings.capture.openEditorAfterCapture
        let saving = Task.detached(priority: .userInitiated) {
            savesNow ? ImageProcessing.prepareImagePayload(from: draft.baseImageData) : nil
        }
        var image = pixels
        if image == nil {
            let decoded = await Task.detached(priority: .userInitiated) {
                ImageProcessing.decodedImage(from: draft.baseImageData)
            }.value
            image = decoded.map { NSImage(cgImage: $0, size: NSImage(data: draft.baseImageData)?.size ?? .zero) }
        }
        // Kept until the thumbnail or the editor holds it.
        session.decodedImage = image
        defer { withExtendedLifetime(image) {} }
        let shown = settings.capture.openEditorAfterCapture ? nil : await Self.forShowing(image, on: draft.captureDisplayID)
        session.shownImage = shown
        defer { withExtendedLifetime(shown) {} }

        guard keepUnsavedEdits() else {
            if let prepared = await saving.value {
                imageStore.delete(relativePath: prepared.imagePath)
                imageStore.delete(relativePath: prepared.thumbnailPath)
            }
            return
        }

        if settings.capture.openEditorAfterCapture {
            if copies {
                persistAndCopy(session, copyToClipboard: true, prepared: await saving.value)
            }
            openEditor(for: session, from: .selection)
            return
        }

        // Like ⇧⌘5: the capture goes to history (and the clipboard) and a thumbnail offers the editor. The thumbnail
        // doesn't wait for the PNG or the disk. The session has its history item's ID from the start, so an editor
        // opened from the thumbnail before the item exists still belongs to it.
        let itemID = UUID()
        session.recordCommit(itemID: itemID)
        activeScreenshotSession = session
        lastScreenshotSession = session.duplicateForEditing()
        windowRouter?.yieldFocusIfIdle()
        showThumbnailWithCarrier(session, displayID: draft.captureDisplayID, selection: draft.captureRect)
        commitScreenshotSession(session, copyToClipboard: copies, prepared: await saving.value, newItemID: itemID)
    }

    /// Core Animation converts an image in other colours than the display's on the main thread, which for a 5K capture
    /// holds up the whole app. This does it before, off the main thread.
    private static func forShowing(_ image: NSImage?, on displayID: CGDirectDisplayID?) async -> NSImage? {
        guard let image, let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = (screen(for: displayID) ?? NSScreen.main)?.colorSpace?.cgColorSpace else { return image }
        let converted = await Task.detached(priority: .userInitiated) {
            ImageProcessing.detachedCopy(of: pixels, displaySpace: space)
        }.value
        return NSImage(cgImage: converted, size: image.size)
    }

    func openEditor(for requestedSession: ScreenshotSession, from source: CarrierSource = .none) {
        var session = requestedSession
        if let open = activeScreenshotSession, open !== session {
            open.commitTextDraft(style: currentSettings().editor.defaultStyle)
            if open.id == session.id, open.hasUnsavedChanges {
                // The same capture is already open with edits; reopening it must not start over.
                session = open
            } else {
                guard keepUnsavedEdits() else { return }
            }
        }
        activeScreenshotSession = session
        lastScreenshotSession = session.duplicateForEditing()
        // A click on the held thumbnail while the carrier is still landing: the carrier keeps its current
        // position and travels to the editor instead. The thumbnail is not revealed. A thumbnail of any other
        // capture starts its own motion: the carrier would show the wrong pixels.
        if source == .thumbnail, carrier.isActive, pendingReveal != nil, carriedDraftID == session.draft.id {
            retargetCarrierToEditor()
            return
        }
        // An editor opened during a landing supersedes it: the thumbnail is not shown afterwards.
        interruptCarrier()

        guard source != .none else {
            windowRouter?.openEditor()
            return
        }

        let screen = Self.screen(for: session.draft.captureDisplayID) ?? NSScreen.main
        let image = session.baseCGImage
        let start: CGRect?
        if source == .selection {
            start = session.draft.captureRect.map { CaptureCarrierGeometry.startFrame(selection: $0) }
        } else {
            start = CaptureThumbnail.frame(imageSize: session.canvasSize, on: screen)
        }

        let route = CaptureCarrierPlan.route(
            reduceMotion: reduceMotion(),
            startAvailable: start != nil && image != nil && screen != nil,
            targetOnSameDisplay: true // checked again at travel time, when the canvas is known
        )
        guard route == .carrier, let screen, let start, let image else {
            // Reduce Motion or no start: nothing travels. The editor fades in, opacity only.
            windowRouter?.openEditor(startingHidden: true)
            windowRouter?.revealEditor(duration: CaptureCarrierPlan.fadeInDuration)
            return
        }

        windowRouter?.openEditor(startingHidden: true)
        carrier.begin(
            image: image,
            startGlobal: start,
            displayFrame: screen.frame,
            contentsScale: CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: image.width, selectionPointWidth: start.width)
        )
        carriedDraftID = session.draft.id
        carrierTargetsEditor = true
        landingToken += 1
        let token = landingToken
        pendingReveal = { [weak self] in
            self?.windowRouter?.revealEditor(duration: CaptureCarrierPlan.chromeFadeDuration)
        }
        let displayFrame = screen.frame
        carrier.lift { [weak self] in
            self?.travelToEditorCanvas(token: token, attempt: 0, displayFrame: displayFrame)
        }
    }

    // MARK: - Carrier helpers (CK-247)

    /// Shows the thumbnail after the carrier lands on it. Falls back to the opacity-only fade when Reduce
    /// Motion is on, the screen is gone, or the capture has no usable start.
    private func showThumbnailWithCarrier(
        _ session: ScreenshotSession,
        displayID: CGDirectDisplayID?,
        selection: CGRect?
    ) {
        // An editor opened while this capture was being taken may still be waiting for its own landing.
        interruptCarrier()
        let screen = Self.screen(for: displayID)
        let image = session.shownImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        // Not `canvasSize`, which would keep the pixels for as long as the session.
        let thumbnail = session.decodedImage.flatMap { CaptureThumbnail.frame(imageSize: $0.size, on: screen) }
        let displayFrame = screen?.frame
        let route = CaptureCarrierPlan.route(
            reduceMotion: reduceMotion(),
            startAvailable: selection != nil && image != nil && screen != nil,
            targetOnSameDisplay: thumbnail.map { displayFrame?.intersects($0) == true } ?? false
        )
        guard route == .carrier, let selection, let image, let screen, let thumbnail else {
            showThumbnail(session, displayID, true)
            return
        }

        carriedDraftID = session.draft.id
        carrierTargetsEditor = false
        landingToken += 1
        let token = landingToken
        // Held first, so a click or right swipe on the landing spot is live from the start of the travel.
        thumbnailHold(session, displayID)
        pendingReveal = { [weak self] in
            self?.thumbnailReveal(nil)
        }
        let start = CaptureCarrierGeometry.startFrame(selection: selection)
        carrier.begin(
            image: image,
            startGlobal: start,
            displayFrame: screen.frame,
            contentsScale: CaptureCarrierGeometry.carrierContentsScale(cropPixelWidth: image.width, selectionPointWidth: start.width)
        )
        carrier.lift { [weak self] in
            guard let self, token == self.landingToken else { return }
            self.carrier.travel(toGlobal: thumbnail) { [weak self] in
                self?.landed(token: token)
            }
        }
    }

    /// The carrier is still travelling to the held thumbnail, and it was clicked. The carrier keeps its
    /// current position and travels to the editor canvas; the thumbnail is not revealed.
    private func retargetCarrierToEditor() {
        windowRouter?.openEditor(startingHidden: true)
        carrierTargetsEditor = true
        landingToken += 1
        let token = landingToken
        pendingReveal = { [weak self] in
            self?.windowRouter?.revealEditor(duration: CaptureCarrierPlan.chromeFadeDuration)
        }
        travelToEditorCanvas(token: token, attempt: 0, displayFrame: carrier.displayFrame)
    }

    /// A right swipe on the held thumbnail while the carrier is still travelling. The carrier stops and gives
    /// up its current frame, so the swipe slides the thumbnail out from there. Nothing is revealed at the end
    /// state, because the swipe now owns the thumbnail. Returns nil when no carrier is travelling.
    func thumbnailSwipedWhileHeld() -> CGRect? {
        guard carrier.isActive else { return nil }
        let rect = carrier.currentGlobalRect
        dropCarrier()
        return rect
    }

    /// The editor is closing: a carrier still on its way to it must not land and show it again. A carrier on
    /// its way to a thumbnail is left alone.
    func editorWillClose() {
        guard carrier.isActive, carrierTargetsEditor else { return }
        dropCarrier()
    }

    /// Removes the carrier without revealing what it was carrying.
    private func dropCarrier() {
        landingToken += 1
        pendingReveal = nil
        carrier.cancel()
    }

    /// Retries until the editor canvas has laid out (up to about 0.5 s), then travels to its fitted image
    /// rectangle. A destination on another display, or one that never appears, fades the carrier out instead.
    private func travelToEditorCanvas(token: Int, attempt: Int, displayFrame: CGRect) {
        guard token == landingToken, carrier.isActive else { return }
        if let imageSize = activeScreenshotSession?.visibleImageRect.size,
           let target = windowRouter?.editorCanvasScreenRect(imageSize: imageSize) {
            if CaptureCarrierPlan.canTravel(to: target, on: displayFrame) {
                carrier.travel(toGlobal: target) { [weak self] in
                    self?.landedOnEditor(token: token, attempt: 0)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + CaptureCarrierPlan.editorRevealDelay) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, token == self.landingToken else { return }
                        self.runPendingReveal()
                    }
                }
            } else {
                abandonCarrier(fadeOutDuration: CaptureCarrierPlan.fadeInDuration)
            }
            return
        }
        guard attempt < 25 else {
            abandonCarrier(fadeOutDuration: CaptureCarrierPlan.fadeInDuration)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            MainActor.assumeIsolated {
                self?.travelToEditorCanvas(token: token, attempt: attempt + 1, displayFrame: displayFrame)
            }
        }
    }

    /// The carrier arrived at the thumbnail: reveal it, then remove the carrier in the same turn.
    private func landed(token: Int) {
        guard token == landingToken else { return }
        runPendingReveal()
        carrier.cancel()
    }

    /// The carrier arrived at the editor. It covers the canvas until the editor is opaque and has drawn this
    /// capture, for up to about 1 s, so there is no frame without the screenshot.
    private func landedOnEditor(token: Int, attempt: Int) {
        guard token == landingToken, carrier.isActive else { return }
        runPendingReveal()
        if attempt >= editorDrawTurns || windowRouter?.editorShows(sessionID: activeScreenshotSession?.id) == true {
            carrier.cancel()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            MainActor.assumeIsolated { self?.landedOnEditor(token: token, attempt: attempt + 1) }
        }
    }

    private func runPendingReveal() {
        let reveal = pendingReveal
        pendingReveal = nil
        reveal?()
    }

    /// Ends the current carrier at once. Whatever it was carrying appears at its end state, with no
    /// animation, and the carrier is removed. No-op when nothing is moving.
    private func interruptCarrier() {
        guard carrier.isActive else { return }
        abandonCarrier(fadeOutDuration: nil)
    }

    private func abandonCarrier(fadeOutDuration: TimeInterval?) {
        landingToken += 1
        let reveal = pendingReveal
        pendingReveal = nil
        if let fadeOutDuration {
            carrier.fadeOutAndCancel(duration: fadeOutDuration)
        } else {
            carrier.cancel()
        }
        reveal?()
    }

    /// The screen for a display ID, while it is still connected.
    private static func screen(for displayID: CGDirectDisplayID?) -> NSScreen? {
        guard let displayID else { return nil }
        return NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    func commitScreenshotSession(
        _ session: ScreenshotSession,
        copyToClipboard: Bool,
        prepared: ClipboardImageData? = nil,
        newItemID: UUID? = nil
    ) {
        guard persistAndCopy(session, copyToClipboard: copyToClipboard, prepared: prepared, newItemID: newItemID) else { return }
        // While a capture was being saved, its thumbnail may have opened an editor that must stay open.
        let openedMeanwhile = newItemID != nil && activeScreenshotSession !== session
        if currentSettings().editor.closeAfterCopySave, !openedMeanwhile {
            closeEditor()
        }
    }

    /// Renders one immutable snapshot on the main actor. Encoding, saving the selected file and
    /// preparing history storage all run elsewhere. Copy claims the pasteboard before returning.
    @discardableResult
    func exportEditorScreenshot(
        _ session: ScreenshotSession,
        copy: Bool = false,
        destination: URL? = nil,
        closeAfterwards: Bool = false
    ) -> Task<Void, Never>? {
        guard !editorExportInProgress else { return nil }
        let snapshot = session.currentSnapshot
        let existingID = session.committedItemID
        let errorTitle = copy ? "Copy Failed" : (destination != nil ? "Save Failed" : "Couldn't Add to History")
        let job: ScreenshotPNGJob
        do {
            job = ScreenshotPNGJob(input: try session.makePNGInput(), encode: encodeEditorPNG)
            if copy, !publishEditorCopy(job) { throw CocoaError(.fileWriteUnknown) }
        } catch {
            presentError(error, errorTitle)
            return nil
        }

        editorExportInProgress = true
        return Task { [self] in
            defer { editorExportInProgress = false }
            do {
                let data = try await job.data()
                let prepared = try await Task.detached(priority: .userInitiated) {
                    if let destination { try data.write(to: destination, options: .atomic) }
                    // Fresh names avoid overwriting any PNG the on-disk history still refers to.
                    return ImageProcessing.prepareImagePayload(from: data)
                }.value
                guard let prepared else {
                    let title = destination != nil ? "Saved, but Couldn't Add to History"
                        : (copy ? "Copied, but Couldn't Add to History" : errorTitle)
                    presentError(CocoaError(.fileWriteUnknown), title)
                    return
                }
                let item = try persistScreenshotImage(data, existingItemID: existingID, prepared: prepared,
                                                      keepReplacedFiles: true)
                session.recordCommit(itemID: item.id, snapshot: snapshot)
                guard activeScreenshotSession === session else { return }
                lastScreenshotSession = session.duplicateForEditing()
                // In-flight export must not mark or close newer edits that weren't exported.
                if (closeAfterwards || currentSettings().editor.closeAfterCopySave),
                   !session.hasUnsavedChanges, session.textDraft == nil {
                    closeEditor()
                }
            } catch {
                presentError(error, errorTitle)
            }
        }
    }

    /// Puts the open screenshot's unsaved edits in history before it is replaced or Edison quits. They become a new
    /// item, because nobody asked for the original to be overwritten.
    func saveUnsavedEdits() throws {
        guard let session = activeScreenshotSession else { return }
        session.commitTextDraft(style: currentSettings().editor.defaultStyle)
        guard session.hasUnsavedChanges else { return }
        let item = try persistScreenshotImage(try session.renderedPNGData(), existingItemID: nil)
        session.recordCommit(itemID: item.id)
    }

    /// Returns false if the open screenshot has edits that couldn't be saved, and must stay open.
    private func keepUnsavedEdits() -> Bool {
        do {
            try saveUnsavedEdits()
            return true
        } catch {
            presentError(error, "Couldn't Save Your Edits")
            return false
        }
    }

    /// `prepared` holds the files of an unedited capture that were already saved in the background. `newItemID` is the
    /// ID a capture on screen already has.
    @discardableResult
    private func persistAndCopy(
        _ session: ScreenshotSession,
        copyToClipboard: Bool,
        prepared: ClipboardImageData? = nil,
        newItemID: UUID? = nil
    ) -> Bool {
        do {
            let pngData = try session.renderedPNGData()
            let item = try persistScreenshotImage(
                pngData,
                existingItemID: session.committedItemID,
                prepared: prepared,
                newItemID: newItemID
            )
            session.recordCommit(itemID: item.id)
            if newItemID == nil { lastScreenshotSession = session.duplicateForEditing() }

            if copyToClipboard {
                writeToClipboard(pngData)
            }
            return true
        } catch {
            if let newItemID {
                for unsaved in [session, activeScreenshotSession, lastScreenshotSession]
                where unsaved?.committedItemID == newItemID {
                    unsaved?.forgetCommit()
                }
            }
            presentError(error, "Screenshot Commit Failed")
            return false
        }
    }

    private func persistScreenshotImage(
        _ data: Data,
        existingItemID: UUID?,
        prepared: ClipboardImageData? = nil,
        newItemID: UUID? = nil,
        keepReplacedFiles: Bool = false
    ) throws -> ClipboardItem {
        guard let prepared = prepared ?? ImageProcessing.prepareImagePayload(from: data, id: existingItemID ?? UUID()) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let items = historyItems()
        if let existingItemID,
           let index = items.firstIndex(where: { $0.id == existingItemID }) {
            let oldItem = items[index]
            // The new image reuses this item's id, so its files have the same names. Deleting the old
            // paths after writing would delete the new files (and the clipboard's copy of them).
            // The async editor path lets normal orphan reconciliation remove replaced files later.
            if !keepReplacedFiles, case let .image(oldImage) = oldItem.payload {
                if oldImage.imagePath != prepared.imagePath { imageStore.delete(relativePath: oldImage.imagePath) }
                if oldImage.thumbnailPath != prepared.thumbnailPath { imageStore.delete(relativePath: oldImage.thumbnailPath) }
            }

            var updated = items
            updated[index] = ClipboardItem(
                id: existingItemID,
                createdAt: .now,
                isFavorite: oldItem.isFavorite,
                sourceApplication: oldItem.sourceApplication,
                payload: .image(prepared)
            )
            setHistoryItems(updated)
            promoteItemToFront(existingItemID)
            let current = historyItems()
            return current.first(where: { $0.id == existingItemID }) ?? current[0]
        }

        let item = ClipboardItem(id: newItemID ?? UUID(), payload: .image(prepared))
        addToHistory(item)
        return item
    }

    /// A floating prompt, not `NSAlert.runModal()`: this fires from a hotkey while another app is
    /// active, and a modal alert can open behind that app and block the run loop until answered.
    private func presentScreenRecordingPermissionPrompt() {
        let action: HubMessageBanner.Action = needsRelaunchForScreenRecording && screenRecordingAccessGranted
            ? HubMessageBanner.Action(title: "Quit & Reopen Edison", handler: { [weak self] in self?.quitAndReopen() })
            : HubMessageBanner.Action(title: "Open System Settings", handler: { [weak self] in self?.requestScreenRecordingAccess() })
        messageHUD.show(
            message: "Edison needs Screen Recording access to capture screenshots.",
            actions: [action]
        )
    }
}

/// The macOS screenshot sound. Played as a UI sound, so it follows "Play user interface sound effects".
private enum CaptureSound {
    private static let soundID: SystemSoundID? = {
        let url = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
        var soundID: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &soundID) == kAudioServicesNoError else { return nil }
        return soundID
    }()

    static func play() {
        if let soundID {
            AudioServicesPlaySystemSound(soundID)
        }
    }
}
