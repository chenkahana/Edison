import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum HubFileImportOutcome: Equatable {
    case added, duplicate, rejected

    static func localReference(_ url: URL) -> URL? {
        let host = url.host()?.lowercased() ?? ""
        guard url.isFileURL, host.isEmpty || host == "localhost", !url.path.isEmpty else { return nil }
        // Keep a reference, not a copy. Don't open, follow or read the file.
        return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: url.hasDirectoryPath)
    }
}

struct HubFileImportProgress: Equatable {
    let total: Int
    private(set) var added = 0
    private(set) var duplicates = 0
    private(set) var rejected = 0
    var processed: Int { added + duplicates + rejected }
    var fraction: Double { total > 0 ? Double(processed) / Double(total) : 0 }

    mutating func record(_ outcome: HubFileImportOutcome) {
        guard processed < total else { return }
        switch outcome {
        case .added: added += 1
        case .duplicate: duplicates += 1
        case .rejected: rejected += 1
        }
    }
}

@MainActor
final class HubFileImportSession: ObservableObject {
    enum Target: Equatable { case header, shelf }
    private enum Phase: Equatable { case idle, reading, saving, full, finished, cancelled, tooMany }
    static let maxBatch = 100

    @Published private(set) var target: Target?
    @Published private var phase: Phase = .idle
    @Published private(set) var progress: HubFileImportProgress?
    @Published private(set) var fileName: String?
    @Published private(set) var fileType: String?
    private var generation = UUID()
    private var task: Task<Void, Never>?

    var canCancel: Bool { phase == .reading || phase == .saving }
    var busy: Bool { canCancel || phase == .full }
    var showingFullPill: Bool { phase == .full }
    var absorbing: Bool { phase == .reading }
    var succeeded: Bool { phase == .finished && (progress?.added ?? 0) > 0 }
    var title: String {
        switch phase {
        case .idle: "Drop files to add"
        case .reading: "Reading file link"
        case .saving: fileName ?? "Adding files"
        case .full: "Import complete"
        case .finished:
            (progress?.added ?? 0) > 0 ? "Added to history"
            : (progress?.duplicates ?? 0) > 0 ? "Already in history" : "No files added"
        case .cancelled: "Cancelled"
        case .tooMany: "Choose up to \(Self.maxBatch) files"
        }
    }
    var detail: String? {
        guard !busy, let progress, progress.processed > 0 else { return nil }
        return [progress.added > 0 ? "\(progress.added) added" : nil,
                progress.duplicates > 0 ? "\(progress.duplicates) already saved" : nil,
                progress.rejected > 0 ? "\(progress.rejected) couldn’t be added" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @discardableResult
    func receive(_ providers: [NSItemProvider], at target: Target,
                 add: @escaping (URL) -> HubFileImportOutcome) -> Bool {
        // Internal clipboard-card drags belong to the existing collection drop route, not Finder import.
        guard !providers.contains(where: { $0.hasItemConformingToTypeIdentifier(ClipboardItemDrag.contentType.identifier) })
        else { return false }
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        return begin(count: files.count, target: target, load: { index in
            await withCheckedContinuation { continuation in
                files[index].loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let direct = item as? URL { url = direct }
                    else if let bytes = item as? Data { url = URL(dataRepresentation: bytes, relativeTo: nil) }
                    else if let text = item as? String { url = URL(string: text) }
                    else { url = nil }
                    continuation.resume(returning: url)
                }
            }
        }, add: add)
    }

    func receive(_ urls: [URL], at target: Target, add: @escaping (URL) -> HubFileImportOutcome) {
        begin(count: urls.count, target: target, load: { urls[$0] }, add: add)
    }

    @discardableResult
    private func begin(count: Int, target: Target, load: @escaping (Int) async -> URL?,
                       add: @escaping (URL) -> HubFileImportOutcome) -> Bool {
        guard !busy, count > 0 else { return false }
        self.target = target
        progress = nil
        guard count <= Self.maxBatch else { phase = .tooMany; return false }
        let token = UUID()
        generation = token
        var tally = HubFileImportProgress(total: count)
        progress = tally
        phase = .reading
        task = Task { [weak self] in
            for index in 0..<count {
                let url = await load(index).flatMap(HubFileImportOutcome.localReference)
                guard let self, generation == token, !Task.isCancelled else { return }
                fileName = url.map { String($0.lastPathComponent.prefix(80)) }
                fileType = url.map { String($0.pathExtension.uppercased().prefix(5)) }
                phase = .saving
                tally.record(url.map(add) ?? .rejected)
                progress = tally
                await Task.yield()
            }
            guard let self, generation == token, !Task.isCancelled else { return }
            if tally.added > 0 && !HubTheme.Anim.reduceMotion {
                phase = .full
                try? await Task.sleep(for: .milliseconds(140))
            }
            guard generation == token, !Task.isCancelled else { return }
            finish(.finished)
        }
        return true
    }

    func cancel() {
        guard canCancel else { return }
        generation = UUID()
        task?.cancel()
        finish(.cancelled)
    }

    private func finish(_ next: Phase) {
        task = nil
        fileName = nil
        fileType = nil
        phase = next
    }
}

struct HubFileDropPill: View {
    @ObservedObject var session: HubFileImportSession
    let target: HubFileImportSession.Target
    let add: (URL) -> HubFileImportOutcome
    var surfaceTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var picking = false
    @State private var particles = false
    @State private var drifted = false

    private var active: Bool { session.target == target }
    private var highlight: Bool { (hovering || surfaceTargeted) && !session.busy }
    private var title: String { highlight ? "Release to add" : active ? session.title : "Drop files to add" }

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x1) {
            if active, session.canCancel, let progress = session.progress {
                Text(progress.fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                    .foregroundStyle(HubTheme.textSecondary)
                    .accessibilityHidden(true)
            }
            HStack(spacing: HubTheme.Space.x1) {
                Button { picking = true } label: {
                    HStack(spacing: HubTheme.Space.x1) {
                        Image(systemName: active && session.succeeded ? "checkmark" : "tray.and.arrow.down")
                            .frame(width: 30, height: HubTheme.searchPillHeight)
                            .background(HubTheme.selectionFill)
                        if !active || !session.showingFullPill {
                            Text(active && session.busy ? (session.fileName ?? title) : title)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if active && session.canCancel, let kind = session.fileType, !kind.isEmpty {
                            Text(kind).font(HubTheme.TypeRamp.size10Bold)
                                .padding(3).background(HubTheme.selectionFill, in: Capsule())
                                .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(HubTheme.textPrimary)
                    .font(HubTheme.TypeRamp.size12Semibold)
                    .padding(.trailing, HubTheme.Space.x2)
                    .background {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(highlight ? Color.green.opacity(0.14) : HubTheme.cardFillMuted)
                                if active, let progress = session.progress {
                                    Rectangle().fill(Color.green.opacity(session.succeeded || session.showingFullPill ? 0.32 : 0.19))
                                        .frame(width: proxy.size.width * progress.fraction)
                                }
                            }
                        }
                    }
                    .clipShape(Capsule())
                    .overlay {
                        Capsule().strokeBorder(highlight ? Color.green : HubTheme.glassStroke.opacity(0.55),
                                              style: StrokeStyle(lineWidth: 1, dash: highlight ? [4, 3] : []))
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    .overlay(alignment: .topTrailing) {
                        if !reduceMotion && (highlight || active && session.absorbing) {
                            Image(systemName: "document.fill")
                                .font(HubTheme.TypeRamp.size11MediumMonoDigit)
                                .frame(width: 21, height: 26)
                                .background(.regularMaterial, in: .rect(cornerRadius: 5))
                                .rotationEffect(.degrees(highlight ? -7 : 0))
                                .scaleEffect(highlight ? 1 : 0.3)
                                .offset(x: highlight ? 8 : -7, y: highlight ? -4 : 6)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        if active && particles && !reduceMotion {
                            ForEach(0..<2) { index in
                                Circle().fill(.green).frame(width: 3, height: 3)
                                    .offset(x: drifted ? CGFloat(4 + index * 6) : -2,
                                            y: drifted ? CGFloat(-7 - index * 3) : 1)
                                    .opacity(drifted ? 0 : 0.8)
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(session.busy)
                .accessibilityLabel(title)
                .accessibilityValue(accessibilityValue)
                .accessibilityHint(session.busy ? "" : "Opens a file picker to add a link to history")
                .onDrop(of: [UTType.fileURL], isTargeted: $hovering) { session.receive($0, at: target, add: add) }
                if active && session.canCancel {
                    Button("Cancel") { session.cancel() }
                        .buttonStyle(.plain)
                        .accessibilityHint("Stops remaining files. Links already added are kept.")
                }
            }
            if active, let detail = session.detail {
                Text(detail).font(HubTheme.TypeRamp.size11MediumMonoDigit).foregroundStyle(HubTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 190, alignment: .leading)
        .animation(reduceMotion ? nil : HubTheme.Anim.fastSpring, value: title)
        .animation(reduceMotion ? nil : HubTheme.Anim.fastSpring, value: session.progress?.fraction)
        .onChange(of: highlight) { _, entered in
            if entered { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        }
        .onChange(of: session.succeeded) { _, succeeded in
            if active && succeeded { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
        .task(id: active && session.succeeded) {
            particles = false
            drifted = false
            guard active, session.succeeded, !reduceMotion else { return }
            particles = true
            await Task.yield()
            withAnimation(HubTheme.Anim.fastSpring) { drifted = true }
            try? await Task.sleep(for: .milliseconds(220))
            particles = false
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.receive(urls, at: target, add: add) }
        }
    }

    private var accessibilityValue: String {
        guard active else { return "" }
        if session.busy, let progress = session.progress {
            let percent = progress.fraction.formatted(.percent.precision(.fractionLength(0)))
            return [session.fileName, percent].compactMap { $0 }.joined(separator: ", ")
        }
        return session.detail ?? ""
    }
}
