import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

struct EditorWindowView: View {
    @Environment(\.appearanceChrome) private var chrome
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if let session = appState.activeScreenshotSession {
                EditorSessionView(session: session)
                    .environmentObject(appState)
            } else {
                ContentUnavailableView("No Screenshot", systemImage: "photo")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(chrome.color(.background) ?? Color.clear)
            }
        }
        .background(
            EditorWindowAccessor(
                onResolveWindow: { window in
                    guard let window else { return }
                    window.identifier = NSUserInterfaceItemIdentifier("editor-window")
                    window.minSize = NSSize(width: 920, height: 620)
                    appState.windowRouter?.registerEditorWindow(window)
                },
                onShouldClose: {
                    appState.requestEditorClose()
                    return false
                }
            )
        )
    }
}

private struct EditorTextDraft: Equatable {
    /// Top-left of the text in image coordinates.
    var topLeft: CGPoint
    var text: String
    var editingID: UUID?
}

private struct EditorSessionView: View {
    @Environment(\.appearanceChrome) private var chrome
    @EnvironmentObject private var appState: AppState
    @ObservedObject var session: ScreenshotSession

    @State private var tool: ScreenshotTool = .arrow
    @State private var draftSnapshot: ScreenshotDocumentSnapshot?
    @State private var dragContext: EditorDragContext?
    @State private var isSnapped = false
    @State private var cropDraft: CGRect?
    @State private var textDraft: EditorTextDraft?
    @State private var zoom: CGFloat = EditorZoom.defaultZoom
    @GestureState private var pinchMagnification: CGFloat = 1.0
    @FocusState private var isTextFieldFocused: Bool

    private var effectiveZoom: CGFloat {
        EditorZoom.pinch(baseZoom: zoom, magnification: pinchMagnification)
    }

    // Resolve dynamic system colors in the application's OS appearance, not the themed window.
    // The selected annotation RGB is document data and must not depend on the chrome theme.
    private static let palette: [(name: String, color: CodableColor)] = {
        var swatches: [(String, CodableColor)] = []
        NSApplication.shared.effectiveAppearance.performAsCurrentDrawingAppearance {
            swatches = [
                ("Red", .systemRed),
                ("Orange", .systemOrange),
                ("Yellow", CodableColor(nsColor: .systemYellow)),
                ("Green", CodableColor(nsColor: .systemGreen)),
                ("Blue", CodableColor(nsColor: .systemBlue)),
                ("Purple", CodableColor(nsColor: .systemPurple)),
                ("White", CodableColor(red: 1, green: 1, blue: 1)),
                ("Black", CodableColor(red: 0.08, green: 0.08, blue: 0.09))
            ]
        }
        return swatches
    }()

    private var style: AnnotationStyleSettings { appState.settings.editor.defaultStyle }

    private var displayedSnapshot: ScreenshotDocumentSnapshot {
        draftSnapshot ?? session.currentSnapshot
    }

    private var visibleImageRect: CGRect {
        displayedSnapshot.cropRect ?? CGRect(origin: .zero, size: session.canvasSize)
    }

    private var currentSelection: ScreenshotAnnotation? {
        guard let selectedID = session.selectedAnnotationID else { return nil }
        return displayedSnapshot.annotations.first(where: { $0.id == selectedID })
    }

    private var activeColor: CodableColor { currentSelection?.color ?? style.color }

    private var activeSize: AnnotationSizePreset {
        AnnotationSizePreset.nearest(toLineWidth: currentSelection?.lineWidth ?? style.lineWidth)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x3) {
            toolbar
            styleBar
            canvas
        }
        .padding(HubTheme.Space.x5)
        .background(HubGlassBackground())
        .background(EditorKeyMonitor(handler: handleKey))
        .alert("Discard Changes?", isPresented: $appState.showEditorDiscardAlert) {
            Button("Discard", role: .destructive) {
                appState.discardAndCloseEditor()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This screenshot has changes that haven't been copied, saved, or added to history yet.")
        }
        .onChange(of: session.id) { _, _ in
            resetTransientState()
        }
        .onChange(of: session.currentSnapshot.cropRect) { _, _ in
            zoom = EditorZoom.defaultZoom
        }
        .onChange(of: tool) { _, _ in
            commitTextIfNeeded()
            cropDraft = nil
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        // Below the full row's ideal width the action buttons move into a menu instead of crushing.
        ViewThatFits(in: .horizontal) {
            toolbarRow(actionsInMenu: false)
            toolbarRow(actionsInMenu: true)
        }
        .controlSize(.regular)
    }

    private func toolbarRow(actionsInMenu: Bool) -> some View {
        HStack(spacing: HubTheme.Space.x3) {
            HStack(spacing: 2) {
                ForEach(ScreenshotTool.allCases) { item in
                    EditorToolButton(tool: item, isSelected: tool == item) {
                        tool = item
                    }
                }
            }
            .padding(3)
            .background(chrome.color(.main, or: HubTheme.cardFillMuted), in: RoundedRectangle(cornerRadius: HubTheme.Radius.menu, style: .continuous))

            Spacer(minLength: HubTheme.Space.x2)

            HStack(spacing: 2) {
                iconButton("arrow.uturn.backward", help: "Undo (⌘Z)") {
                    commitPreviewIfNeeded()
                    session.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!session.canUndo)

                iconButton("arrow.uturn.forward", help: "Redo (⇧⌘Z)") {
                    commitPreviewIfNeeded()
                    session.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!session.canRedo)
            }

            dragOutChip

            if actionsInMenu {
                actionsMenu
            } else {
                saveButton
                addToHistoryButton
                copyButton
            }

            Button("Close") {
                commitPreviewIfNeeded()
                appState.requestEditorClose()
            }
            .keyboardShortcut(.cancelAction)
        }
    }

    private var saveButton: some View {
        Button("Save…") {
            commitPreviewIfNeeded()
            appState.saveActiveScreenshot()
        }
        .keyboardShortcut("s", modifiers: .command)
        .help("Save as PNG (⌘S)")
    }

    private var addToHistoryButton: some View {
        Button("Add to History") {
            commitPreviewIfNeeded()
            appState.keepActiveScreenshot()
        }
        .help("Add to Edison history without copying")
    }

    @ViewBuilder
    private var copyButton: some View {
        if let fill = chrome.color(.accentFill), let label = chrome.color(.onAccent) {
            copyAction.buttonStyle(AppearanceFilledButtonStyle(fill: fill, label: label))
        } else {
            copyAction.buttonStyle(.borderedProminent).tint(HubTheme.accentBrand)
        }
    }

    private var copyAction: some View {
        Button("Copy") {
            commitPreviewIfNeeded()
            appState.copyActiveScreenshot()
        }
        .keyboardShortcut("c", modifiers: .command)
        .help("Copy to clipboard (⌘C) · Copy and close (⌘↩)")
    }

    /// Narrow-window home for the action buttons, so the toolbar never wraps or crushes them.
    private var actionsMenu: some View {
        Menu {
            saveButton
            addToHistoryButton
            copyButton
        } label: {
            Image(systemName: "ellipsis")
                .font(HubTheme.TypeRamp.size13Semibold)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Save, history, and copy actions")
        .accessibilityLabel("More actions")
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(HubTheme.TypeRamp.size13Semibold)
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }

    /// Drag the finished image straight into Finder, Mail, Slack, or any drop target.
    private var dragOutChip: some View {
        HStack(spacing: HubTheme.Space.x2) {
            if let thumbnail = basePreviewImage() {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
                    .frame(width: 30, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text("Drag")
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, HubTheme.Space.x2)
        .padding(.vertical, 4)
        .background(HubTheme.cardFillMuted, in: Capsule(style: .continuous))
        .onDrag { makeDragItemProvider() }
        .help("Drag the annotated image into any app")
        .accessibilityLabel("Drag annotated image")
    }

    // MARK: - Style bar

    private var styleBar: some View {
        HStack(spacing: HubTheme.Space.x4) {
            HStack(spacing: HubTheme.Space.x2) {
                ForEach(Self.palette, id: \.name) { name, color in
                    Button {
                        apply(color: color)
                    } label: {
                        Circle()
                            .fill(color.color)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                            .overlay(
                                Circle()
                                    .strokeBorder(HubTheme.accentBrand, lineWidth: 2)
                                    .padding(-4)
                                    .opacity(activeColor == color ? 1 : 0)
                            )
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(activeColor == color ? .isSelected : [])
                    .help(name)
                }
            }

            Picker("Size", selection: Binding(get: { activeSize }, set: { apply(size: $0) })) {
                ForEach(AnnotationSizePreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 150)
            .help("Size & thickness (⌘[ / ⌘])")

            if currentSelection != nil {
                Button(role: .destructive) {
                    session.deleteSelectedAnnotation()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.borderless)
            }

            if session.currentSnapshot.cropRect != nil {
                Button {
                    var snapshot = session.currentSnapshot
                    snapshot.cropRect = nil
                    session.commit(snapshot: snapshot)
                } label: {
                    Label("Reset Crop", systemImage: "arrow.up.left.and.arrow.down.right")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderless)
            }

            Spacer(minLength: 0)

            Text(hintText)
                .font(HubTheme.TypeRamp.size11Regular)
                .foregroundStyle(HubTheme.textTertiary)
                .lineLimit(1)
                .truncationMode(.head)

            zoomControl

            Text("\(Int(visibleImageRect.width)) × \(Int(visibleImageRect.height))")
                .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                .foregroundStyle(HubTheme.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, HubTheme.Space.x3)
        .padding(.vertical, HubTheme.Space.x1)
        .background(HubTheme.cardFillMuted, in: RoundedRectangle(cornerRadius: HubTheme.Radius.menu, style: .continuous))
    }

    private var zoomControl: some View {
        HStack(spacing: 2) {
            Button {
                applyZoom(EditorZoom.steppedOut(from: effectiveZoom))
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(!EditorZoom.canZoomOut(effectiveZoom))
            .help("Zoom Out (⌘−)")
            .accessibilityLabel("Zoom Out")

            Button {
                applyZoom(EditorZoom.defaultZoom)
            } label: {
                Text(EditorZoom.formattedPercentage(effectiveZoom))
                    .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                    .foregroundStyle(EditorZoom.isDefault(effectiveZoom) ? chrome.color(.muted, or: HubTheme.textSecondary) : chrome.color(.accent, or: HubTheme.accentBrand))
                    .frame(minWidth: 38, minHeight: 22)
            }
            .buttonStyle(.borderless)
            .help(EditorZoom.isDefault(effectiveZoom) ? "Zoom 100% (⌘0)" : "Reset Zoom to Fit (⌘0)")
            .accessibilityLabel("Zoom \(EditorZoom.formattedPercentage(effectiveZoom))")
            .accessibilityHint("Resets zoom to fit")

            Button {
                applyZoom(EditorZoom.steppedIn(from: effectiveZoom))
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(!EditorZoom.canZoomIn(effectiveZoom))
            .help("Zoom In (⌘+)")
            .accessibilityLabel("Zoom In")
        }
    }

    private var hintText: String {
        switch tool {
        case .select: return "Drag to move · arrows nudge · ⌘D duplicate · ⌫ delete"
        case .arrow, .line: return "⇧ snaps to 45°"
        case .rectangle, .ellipse: return "⇧ draws a square or circle"
        case .pen, .highlighter: return "Draw freely"
        case .text: return "Click to type · click text to edit · ↩ to finish"
        case .counter: return "Click to drop the next number"
        case .redact: return "Drag over anything private"
        case .crop: return "Drag to crop · ⇧ for square"
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { proxy in
            let transform = EditorViewportTransform(
                viewportSize: proxy.size,
                visibleImageRect: visibleImageRect,
                zoom: effectiveZoom,
                padding: HubTheme.Space.x3
            )

            let redactsBase = displayedSnapshot.annotations.contains { $0.kind == .redact }
            ScrollView([.horizontal, .vertical], showsIndicators: transform.isScrollable) {
                ZStack(alignment: .topLeading) {
                    if !redactsBase, let image = basePreviewImage() {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: transform.displayRect.width, height: transform.displayRect.height)
                            .background(EditorCanvasDrawReporter(sessionID: session.id))
                            .position(x: transform.displayRect.midX, y: transform.displayRect.midY)
                            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                    }

                    if redactsBase {
                        annotationCanvas(transform: transform, compositesBase: true)
                            .background(EditorCanvasDrawReporter(sessionID: session.id))
                    } else {
                        annotationCanvas(transform: transform, compositesBase: false)
                    }

                    if let selected = currentSelection, textDraft?.editingID != selected.id {
                        selectionOverlay(for: selected, transform: transform)
                    }

                    if let cropDraft {
                        cropOverlay(cropDraft, transform: transform)
                    }

                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(dragGesture(transform: transform))
                        .onContinuousHover { phase in
                            switch phase {
                            case let .active(location):
                                cursor(at: transform.toImagePoint(location), transform: transform).set()
                            case .ended:
                                NSCursor.arrow.set()
                            }
                        }

                    if let textDraft {
                        textEditor(textDraft, transform: transform)
                    }
                }
                .frame(width: transform.contentSize.width, height: transform.contentSize.height, alignment: .topLeading)
            }
            .background(
                RoundedRectangle(cornerRadius: HubTheme.Radius.card, style: .continuous)
                    .fill(HubTheme.cardFillMuted)
            )
            .clipShape(RoundedRectangle(cornerRadius: HubTheme.Radius.card, style: .continuous))
            .simultaneousGesture(magnifyGesture)
            .background(EditorCanvasProbe())
        }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .updating($pinchMagnification) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                zoom = EditorZoom.pinch(baseZoom: zoom, magnification: value.magnification)
            }
    }

    /// Draws annotations with the same renderer used for export.
    private func annotationCanvas(transform: EditorViewportTransform, compositesBase: Bool) -> some View {
        let visible = transform.visibleImageRect
        let displayRect = transform.displayRect
        let hiddenID = textDraft?.editingID
        let annotations = displayedSnapshot.annotations.filter { $0.id != hiddenID }

        return Canvas { context, size in
            guard visible.width > 0, visible.height > 0,
                  size.width > 0, size.height > 0 else { return }
            let scaleX = size.width / visible.width
            let scaleY = size.height / visible.height
            context.withCGContext { cgContext in
                cgContext.translateBy(x: 0, y: size.height)
                cgContext.scaleBy(x: scaleX, y: -scaleY)
                cgContext.translateBy(x: -visible.minX, y: -visible.minY)
                cgContext.clip(to: visible)
                if compositesBase, let base = session.baseCGImage {
                    // Both must be on the same surface for the redaction to replace base alpha.
                    cgContext.interpolationQuality = .high
                    cgContext.draw(base, in: CGRect(origin: .zero, size: session.canvasSize))
                }
                session.drawAnnotations(annotations, in: cgContext, displayScale: scaleX)
            }
        }
        .frame(width: displayRect.width, height: displayRect.height)
        .position(x: displayRect.midX, y: displayRect.midY)
        .allowsHitTesting(false)
    }

    private func selectionOverlay(for annotation: ScreenshotAnnotation, transform: EditorViewportTransform) -> some View {
        let rect = transform.frameFor(imageRect: annotation.bounds).insetBy(dx: -4, dy: -4)
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .shadow(color: .black.opacity(0.5), radius: 1)
                .frame(width: rect.width, height: rect.height)
                .position(center(of: rect))

            ForEach(annotation.handles(), id: \.self) { handle in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(HubTheme.accentBrand, lineWidth: 2))
                    .frame(width: 11, height: 11)
                    .shadow(color: .black.opacity(0.35), radius: 1.5)
                    .position(transform.toDisplayPoint(handle.point))
            }
        }
        .allowsHitTesting(false)
    }

    private func cropOverlay(_ crop: CGRect, transform: EditorViewportTransform) -> some View {
        let displayRect = transform.displayRect
        let frame = transform.frameFor(imageRect: crop)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(displayRect)
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))

            Rectangle()
                .stroke(Color.white, lineWidth: 1.5)
                .frame(width: frame.width, height: frame.height)
                .position(center(of: frame))

            Text("\(Int(crop.width)) × \(Int(crop.height))")
                .font(HubTheme.TypeRamp.size11SemiboldMonoDigit)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.7), in: Capsule())
                .position(x: frame.midX, y: max(frame.minY - 14, displayRect.minY + 12))
        }
        .allowsHitTesting(false)
    }

    private func textEditor(_ draft: EditorTextDraft, transform: EditorViewportTransform) -> some View {
        let fontSize = (currentSelection?.id == draft.editingID ? currentSelection?.fontSize : nil) ?? style.fontSize
        let topLeft = transform.toDisplayPoint(draft.topLeft)
        let color = (draft.editingID.flatMap { id in session.currentSnapshot.annotations.first { $0.id == id }?.color }) ?? style.color

        return TextField(
            "Type here",
            text: Binding(
                get: { textDraft?.text ?? "" },
                set: { textDraft?.text = $0 }
            )
        )
        .textFieldStyle(.plain)
        .font(Font(ScreenshotAnnotationRenderer.textFont(size: max(fontSize * transform.displayScale, 11))))
        .foregroundStyle(color.color)
        .shadow(color: .black.opacity(0.45), radius: 2)
        .fixedSize()
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .focused($isTextFieldFocused)
        .onSubmit { commitTextIfNeeded() }
        .offset(x: topLeft.x - 4, y: topLeft.y)
        .onAppear { isTextFieldFocused = true }
    }

    // MARK: - Gestures

    private func dragGesture(transform: EditorViewportTransform) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let imagePoint = transform.toImagePoint(value.location)
                let shift = NSEvent.modifierFlags.contains(.shift)
                if dragContext == nil {
                    beginDrag(at: imagePoint, transform: transform)
                } else {
                    updateDrag(to: imagePoint, constrained: shift, transform: transform)
                }
            }
            .onEnded { _ in
                finishDrag()
            }
    }

    private func beginDrag(at point: CGPoint, transform: EditorViewportTransform) {
        if textDraft != nil {
            commitTextIfNeeded()
            dragContext = .ignored
            return
        }

        // Handles and the selected mark stay directly manipulable from every tool.
        if let handle = handle(at: point, transform: transform) {
            dragContext = .resize(handle: handle, base: displayedSnapshot)
            return
        }
        if tool != .text, let selected = currentSelection,
           selected.contains(point, tolerance: transform.hitTolerance(screenPoints: 8)) {
            dragContext = .move(annotationID: selected.id, start: point, base: displayedSnapshot)
            return
        }

        switch tool {
        case .select:
            if let annotation = annotation(at: point, transform: transform) {
                session.selectedAnnotationID = annotation.id
                dragContext = .move(annotationID: annotation.id, start: point, base: displayedSnapshot)
            } else {
                session.selectedAnnotationID = nil
                dragContext = .ignored
            }

        case .arrow, .line, .rectangle, .ellipse, .redact:
            session.selectedAnnotationID = nil
            dragContext = .draw(tool: tool, start: point, base: displayedSnapshot)

        case .pen, .highlighter:
            session.selectedAnnotationID = nil
            let kind: ScreenshotAnnotationKind = tool == .pen ? .pen : .highlighter
            let annotation = ScreenshotAnnotation.freehand(kind, points: [point], style: style)
            dragContext = .freehand(annotationID: annotation.id, base: displayedSnapshot)
            var snapshot = displayedSnapshot
            snapshot.annotations.append(annotation)
            draftSnapshot = snapshot

        case .counter:
            let annotation = ScreenshotAnnotation.counter(session.nextCounterNumber, center: point, style: style)
            var snapshot = displayedSnapshot
            snapshot.annotations.append(annotation)
            draftSnapshot = snapshot
            session.selectedAnnotationID = annotation.id
            dragContext = .move(annotationID: annotation.id, start: point, base: snapshot)

        case .text:
            if let existing = annotation(at: point, transform: transform), existing.kind == .text {
                session.selectedAnnotationID = existing.id
                textDraft = EditorTextDraft(
                    topLeft: CGPoint(x: existing.rect.minX, y: existing.rect.maxY),
                    text: existing.text,
                    editingID: existing.id
                )
            } else {
                session.selectedAnnotationID = nil
                textDraft = EditorTextDraft(topLeft: point, text: "", editingID: nil)
            }
            dragContext = .ignored

        case .crop:
            session.selectedAnnotationID = nil
            dragContext = .crop(start: point)
            cropDraft = CGRect(origin: point, size: .zero)
        }
    }

    private func updateDrag(to point: CGPoint, constrained: Bool, transform: EditorViewportTransform) {
        guard let dragContext else { return }

        switch dragContext {
        case let .move(annotationID, start, base):
            let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
            var snapshot = base
            guard let index = snapshot.annotations.firstIndex(where: { $0.id == annotationID }) else { return }
            snapshot.annotations[index] = snapshot.annotations[index].moved(by: delta)
            draftSnapshot = snapshot

        case let .resize(handle, base):
            var snapshot = base
            guard let index = snapshot.annotations.firstIndex(where: { $0.id == handle.annotationID }) else { return }
            var target = point
            if constrained, snapshot.annotations[index].kind.isSegment {
                let anchor = handle.handle == .arrowStart
                    ? snapshot.annotations[index].endPoint
                    : snapshot.annotations[index].startPoint
                if let anchor {
                    target = AnnotationConstraint.snappedSegmentEnd(start: anchor, end: point)
                }
            }
            updateSnapFeedback(constrained && snapshot.annotations[index].kind.isSegment)
            snapshot.annotations[index] = snapshot.annotations[index].resized(handle: handle.handle, to: target)
            draftSnapshot = snapshot

        case let .draw(tool, start, base):
            var snapshot = base
            if let annotation = makeShape(tool: tool, start: start, end: point, constrained: constrained) {
                snapshot.annotations.append(annotation)
            }
            draftSnapshot = snapshot
            updateSnapFeedback(constrained)

        case let .freehand(annotationID, _):
            guard var snapshot = draftSnapshot,
                  let index = snapshot.annotations.firstIndex(where: { $0.id == annotationID }) else { return }
            var annotation = snapshot.annotations[index]
            let minSpacing = min(1.5, 1.5 / max(transform.displayScale, 1))
            if let last = annotation.points.last, hypot(last.x - point.x, last.y - point.y) < minSpacing { return }
            annotation.points.append(point)
            annotation.rect = CGRect(enclosing: annotation.points)
            snapshot.annotations[index] = annotation
            draftSnapshot = snapshot

        case let .crop(start):
            updateSnapFeedback(constrained)
            cropDraft = transform.clampedCropRect(from: start, to: point, constrained: constrained)

        case .ignored:
            break
        }
    }

    /// A trackpad tap on the way into a Shift snap (45°, square, circle), never while it stays snapped.
    private func updateSnapFeedback(_ snapped: Bool) {
        if snapped, !isSnapped {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        isSnapped = snapped
    }

    private func finishDrag() {
        defer {
            dragContext = nil
            isSnapped = false
        }
        guard let dragContext else { return }

        switch dragContext {
        case .crop:
            if let cropDraft, cropDraft.width >= 8, cropDraft.height >= 8 {
                var snapshot = session.currentSnapshot
                snapshot.cropRect = cropDraft.integral
                session.commit(snapshot: snapshot)
                tool = .select
            }
            cropDraft = nil

        case .draw:
            // A click without a drag leaves no zero-size mark behind.
            if let draft = draftSnapshot, let added = draft.annotations.last,
               draft.annotations.count > session.currentSnapshot.annotations.count {
                session.commit(snapshot: draft)
                session.selectedAnnotationID = added.id
            }
            draftSnapshot = nil

        case let .freehand(annotationID, _):
            if let draft = draftSnapshot {
                session.commit(snapshot: draft)
                session.selectedAnnotationID = annotationID
            }
            draftSnapshot = nil

        case .move, .resize:
            if let draftSnapshot, draftSnapshot != session.currentSnapshot {
                session.commit(snapshot: draftSnapshot)
            }
            draftSnapshot = nil

        case .ignored:
            break
        }
    }

    private func makeShape(tool: ScreenshotTool, start: CGPoint, end: CGPoint, constrained: Bool) -> ScreenshotAnnotation? {
        switch tool {
        case .arrow, .line:
            let target = constrained ? AnnotationConstraint.snappedSegmentEnd(start: start, end: end) : end
            guard hypot(target.x - start.x, target.y - start.y) >= 4 else { return nil }
            return tool == .arrow
                ? .arrow(start: start, end: target, style: style)
                : .line(start: start, end: target, style: style)
        case .rectangle, .ellipse, .redact:
            let rect = constrained
                ? AnnotationConstraint.squareRect(start: start, end: end)
                : CGRect(segmentFrom: start, to: end)
            guard rect.width >= 3, rect.height >= 3 else { return nil }
            switch tool {
            case .rectangle: return .rectangle(rect, style: style)
            case .ellipse: return .ellipse(rect, style: style)
            default: return .redact(rect, style: style)
            }
        default:
            return nil
        }
    }

    // MARK: - Keyboard

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if textDraft != nil {
            if event.keyCode == 53 {
                textDraft = nil
                return true
            }
            return false
        }

        if let zoomCommand = EditorZoom.command(
            forKeyCode: event.keyCode,
            characters: characters,
            modifiers: modifiers
        ) {
            switch zoomCommand {
            case .zoomIn:
                applyZoom(EditorZoom.steppedIn(from: effectiveZoom))
            case .zoomOut:
                applyZoom(EditorZoom.steppedOut(from: effectiveZoom))
            case .reset:
                applyZoom(EditorZoom.defaultZoom)
            }
            return true
        }

        if modifiers == [.command] {
            switch (event.keyCode, characters) {
            case (36, _), (76, _):
                commitPreviewIfNeeded()
                appState.copyActiveScreenshot()
                appState.requestEditorClose()
                return true
            case (_, "["):
                apply(size: activeSize.stepped(by: -1))
                return true
            case (_, "]"):
                apply(size: activeSize.stepped(by: 1))
                return true
            case (_, "d"):
                duplicateSelection()
                return true
            default:
                return false
            }
        }

        switch event.keyCode {
        case 53: // Escape
            if cropDraft != nil || session.selectedAnnotationID != nil {
                cropDraft = nil
                session.selectedAnnotationID = nil
                return true
            }
            return false
        case 51, 117: // Delete
            guard session.selectedAnnotationID != nil else { return false }
            session.deleteSelectedAnnotation()
            return true
        case 123, 124, 125, 126:
            guard modifiers.isSubset(of: [.shift, .function, .numericPad]),
                  session.selectedAnnotationID != nil else { return false }
            let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
            let delta: CGSize
            switch event.keyCode {
            case 123: delta = CGSize(width: -step, height: 0)
            case 124: delta = CGSize(width: step, height: 0)
            case 125: delta = CGSize(width: 0, height: -step)
            default: delta = CGSize(width: 0, height: step)
            }
            session.nudgeSelectedAnnotation(by: delta)
            return true
        default:
            break
        }

        if modifiers.isEmpty, let key = characters.first, characters.count == 1,
           let shortcutTool = ScreenshotTool.forShortcutKey(key) {
            tool = shortcutTool
            return true
        }
        return false
    }

    // MARK: - Actions

    private func applyZoom(_ target: CGFloat) {
        let clamped = EditorZoom.clamped(target)
        withAnimation(HubTheme.Anim.motion(HubTheme.Anim.fastSpring)) {
            zoom = clamped
        }
    }

    private func apply(color: CodableColor) {
        if currentSelection != nil {
            session.updateSelectedAnnotation { $0.color = color }
        }
        var updated = style
        updated.color = color
        appState.updateEditorDefaultStyle(updated)
    }

    private func apply(size preset: AnnotationSizePreset) {
        if currentSelection != nil {
            session.updateSelectedAnnotation { annotation in
                annotation.lineWidth = preset.lineWidth
                annotation.fontSize = preset.fontSize
                switch annotation.kind {
                case .text:
                    annotation.rect.size = ScreenshotAnnotationRenderer.textSize(annotation.text, fontSize: preset.fontSize)
                case .counter:
                    let center = CGPoint(x: annotation.rect.midX, y: annotation.rect.midY)
                    let diameter = ScreenshotAnnotation.counterDiameter(fontSize: preset.fontSize)
                    annotation.rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
                default:
                    break
                }
            }
        }
        var updated = style
        updated.lineWidth = preset.lineWidth
        updated.fontSize = preset.fontSize
        appState.updateEditorDefaultStyle(updated)
    }

    private func duplicateSelection() {
        guard let selection = currentSelection else { return }
        var copy = selection.moved(by: CGSize(width: 16, height: -16))
        copy.id = UUID()
        if copy.kind == .counter {
            copy.number = session.nextCounterNumber
        }
        var snapshot = session.currentSnapshot
        snapshot.annotations.append(copy)
        session.commit(snapshot: snapshot)
        session.selectedAnnotationID = copy.id
    }

    private func commitTextIfNeeded() {
        guard let draft = textDraft else { return }
        textDraft = nil
        let text = draft.text

        var snapshot = session.currentSnapshot
        if let editingID = draft.editingID,
           let index = snapshot.annotations.firstIndex(where: { $0.id == editingID }) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                snapshot.annotations.remove(at: index)
                session.selectedAnnotationID = nil
            } else {
                snapshot.annotations[index].text = text
                snapshot.annotations[index].rect.size = ScreenshotAnnotationRenderer.textSize(
                    text,
                    fontSize: snapshot.annotations[index].fontSize
                )
            }
        } else {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let height = ScreenshotAnnotationRenderer.textSize(text, fontSize: style.fontSize).height
            let annotation = ScreenshotAnnotation.text(
                text,
                origin: CGPoint(x: draft.topLeft.x, y: draft.topLeft.y - height),
                style: style
            )
            snapshot.annotations.append(annotation)
            session.selectedAnnotationID = annotation.id
        }
        if snapshot != session.currentSnapshot {
            session.commit(snapshot: snapshot)
        }
    }

    private func commitPreviewIfNeeded() {
        commitTextIfNeeded()
        if let draftSnapshot, draftSnapshot != session.currentSnapshot {
            session.commit(snapshot: draftSnapshot)
        }
        draftSnapshot = nil
        dragContext = nil
        cropDraft = nil
    }

    /// Renders and writes the PNG only once the drag actually needs it, not when it starts.
    private func makeDragItemProvider() -> NSItemProvider {
        let session = session
        let fileName = PNGFileName.make(from: session.draft.fileNameHint)
        let sessionID = session.id

        let provider = NSItemProvider()
        provider.suggestedName = PNGFileName.stem(from: session.draft.fileNameHint)
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { completion in
            Task { @MainActor in
                do {
                    let data = try session.renderedPNGData()
                    let url = try TemporaryFiles.url(in: .dragOut, subfolder: sessionID.uuidString, fileName: fileName)
                    try data.write(to: url, options: .atomic)
                    completion(url, true, nil)
                } catch {
                    Log.capture.error("Editor drag-out write failed – \(error.localizedDescription)")
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }

    /// Resize over a handle, a hand over what can be moved, an I-beam for Text, a crosshair for drawing.
    private func cursor(at point: CGPoint, transform: EditorViewportTransform) -> NSCursor {
        if textDraft == nil, let handle = handle(at: point, transform: transform) {
            if #available(macOS 15, *), let position = handle.handle.frameResizePosition {
                return .frameResize(position: position, directions: .all)
            }
            return .crosshair
        }
        if tool != .text, let selected = currentSelection,
           selected.contains(point, tolerance: transform.hitTolerance(screenPoints: 8)) {
            return .openHand
        }
        switch tool {
        case .select: return annotation(at: point, transform: transform) == nil ? .arrow : .openHand
        case .text: return .iBeam
        default: return .crosshair
        }
    }

    // MARK: - Geometry helpers

    private func annotation(at point: CGPoint, transform: EditorViewportTransform) -> ScreenshotAnnotation? {
        transform.hitAnnotation(at: point, in: displayedSnapshot.annotations)
    }

    private func handle(at point: CGPoint, transform: EditorViewportTransform) -> ScreenshotAnnotationHandle? {
        guard let selected = currentSelection else { return nil }
        return transform.hitHandle(at: point, in: selected)
    }

    private func basePreviewImage() -> NSImage? {
        let rect = visibleImageRect
        guard let cropped = session.croppedBaseImage(to: rect) else { return nil }
        return NSImage(cgImage: cropped, size: rect.size)
    }

    private func center(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private func resetTransientState() {
        tool = .arrow
        draftSnapshot = nil
        dragContext = nil
        cropDraft = nil
        textDraft = nil
        zoom = EditorZoom.defaultZoom
    }
}

private struct EditorToolButton: View {
    @Environment(\.appearanceChrome) private var chrome
    let tool: ScreenshotTool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbolName)
                .font(HubTheme.TypeRamp.size14Semibold)
                .frame(width: 30, height: 28)
                .foregroundStyle(isSelected ? chrome.color(.onAccent, or: .white) : chrome.color(.text, or: HubTheme.textPrimary))
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? chrome.color(.accentFill, or: HubTheme.accentBrand) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.rawValue) (\(String(tool.shortcutKey).uppercased()))")
        .accessibilityLabel(tool.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum EditorDragContext {
    case move(annotationID: UUID, start: CGPoint, base: ScreenshotDocumentSnapshot)
    case resize(handle: ScreenshotAnnotationHandle, base: ScreenshotDocumentSnapshot)
    case draw(tool: ScreenshotTool, start: CGPoint, base: ScreenshotDocumentSnapshot)
    case freehand(annotationID: UUID, base: ScreenshotDocumentSnapshot)
    case crop(start: CGPoint)
    case ignored
}

/// Routes editor key presses (tool letters, nudging, size steps) before the default responder chain.
private struct EditorKeyMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.view = view
        context.coordinator.handler = handler
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.handler = handler
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator {
        weak var view: NSView?
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      let window = self.view?.window,
                      event.window === window,
                      window.attachedSheet == nil else { return event }
                let isEditingText = window.firstResponder is NSTextView
                // While a text field has focus, only Escape is ours.
                if isEditingText, event.keyCode != 53 { return event }
                return (self.handler?(event) ?? false) ? nil : event
            }
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        deinit { uninstall() }
    }
}

private struct EditorWindowAccessor: NSViewRepresentable {
    let onResolveWindow: (NSWindow?) -> Void
    let onShouldClose: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = EditorWindowHoldView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.attach(to: nsView)
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        var parent: EditorWindowAccessor
        weak var view: NSView?
        weak var window: NSWindow?

        init(parent: EditorWindowAccessor) {
            self.parent = parent
        }

        func attach(to view: NSView) {
            self.view = view
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let resolvedWindow = view.window
                guard self.window !== resolvedWindow else { return }
                self.window?.delegate = nil
                self.window = resolvedWindow
                self.window?.delegate = self
                self.parent.onResolveWindow(resolvedWindow)
            }
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            parent.onShouldClose()
        }
    }
}

private extension ScreenshotResizeHandle {
    @available(macOS 15, *)
    var frameResizePosition: NSCursor.FrameResizePosition? {
        switch self {
        case .topLeading: return .topLeft
        case .topTrailing: return .topRight
        case .bottomLeading: return .bottomLeft
        case .bottomTrailing: return .bottomRight
        case .arrowStart, .arrowEnd: return nil
        }
    }
}

/// Fills the canvas and registers itself as `EditorCanvas.view` (CK-247). Flipped, like the canvas.
private struct EditorCanvasProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ProbeView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class ProbeView: NSView {
        override var isFlipped: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { EditorCanvas.view = self }
        }
    }
}

/// Sits behind the canvas image and records the session when AppKit draws it. The two are drawn in the same
/// display pass, so the capture carrier can leave once this has run.
private struct EditorCanvasDrawReporter: NSViewRepresentable {
    let sessionID: UUID

    func makeNSView(context: Context) -> DrawView { DrawView() }

    func updateNSView(_ view: DrawView, context: Context) {
        guard view.sessionID != sessionID else { return }
        view.sessionID = sessionID
        view.needsDisplay = true
    }

    final class DrawView: NSView {
        var sessionID: UUID?
        override func draw(_ dirtyRect: NSRect) { EditorCanvas.drawnSessionID = sessionID }
    }
}

/// Set by `WindowRouter.openEditor(startingHidden: true)` until `revealEditor`. While set, the editor's window
/// is made transparent the moment this view joins it, which is before the window is ordered front (CK-247).
@MainActor
enum EditorWindowHold {
    static var holdsHidden = false
}

/// The accessor's view. It runs `viewDidMoveToWindow` synchronously while the window is being assembled, so a
/// held editor never gets a visible frame before its carrier lands.
private final class EditorWindowHoldView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if EditorWindowHold.holdsHidden {
            window?.alphaValue = 0
        }
    }
}
