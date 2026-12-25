import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - HubShelfView

/// The horizontal-scrolling shelf layout (rail mode).
struct HubShelfView: View {
    let fileImports: HubFileImportSession
    let addFile: (URL) -> HubFileImportOutcome
    @State private var fileDropTargeted = false
    let items: [ClipboardItem]
    let selectedItem: ClipboardItem?
    @FocusState.Binding var focusedField: HubFocusTarget?
    let sideLength: CGFloat
    let hubOpenSequence: Int
    let showsQuickPasteBadges: Bool
    let collections: [ItemCollection]
    let isInCollection: (UUID, UUID) -> Bool
    let onSelect: (UUID) -> Void
    let onActivate: (UUID) -> Void
    let onPasteAsPlainText: (UUID) -> Void
    let onCopy: (UUID) -> Void
    let onToggleFavorite: (UUID) -> Void
    let onToggleCollectionMembership: (UUID, UUID) -> Void
    let onExport: (UUID) -> Void
    let onShare: (UUID) -> Void
    let onDelete: (UUID) -> Void
    let onEditImage: (UUID) -> Void
    let onOpen: (UUID) -> Void
    let makeDragItemProvider: (ClipboardItem) -> NSItemProvider
    let scrollToSelection: (ScrollViewProxy, UUID?, Bool) -> Void

    var body: some View {
        ScrollViewReader { listProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HubTheme.Space.x4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HubShelfCardView(
                            item: item,
                            focusedField: $focusedField,
                            sideLength: sideLength,
                            collections: collections,
                            isSelected: item.id == selectedItem?.id,
                            isKeyboardFocused: focusedField == .card(item.id),
                            quickPasteNumber: showsQuickPasteBadges && index < 9 ? index + 1 : nil,
                            isInCollection: { collectionID in
                                isInCollection(item.id, collectionID)
                            },
                            onSelect: { onSelect(item.id) },
                            onActivate: { onActivate(item.id) },
                            onPasteAsPlainText: { onPasteAsPlainText(item.id) },
                            onCopy: { onCopy(item.id) },
                            onToggleFavorite: { onToggleFavorite(item.id) },
                            onToggleCollectionMembership: { collectionID in
                                onToggleCollectionMembership(item.id, collectionID)
                            },
                            onExport: { onExport(item.id) },
                            onShare: { onShare(item.id) },
                            onDelete: { onDelete(item.id) },
                            onEditImage: { onEditImage(item.id) },
                            onOpen: { onOpen(item.id) },
                            makeDragItemProvider: { makeDragItemProvider(item) }
                        )
                        .id(item.id)
                    }
                }
                .padding(.horizontal, HubTheme.Space.x1)
                .padding(.top, HubTheme.Space.x1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .onDrop(of: [UTType.fileURL], isTargeted: $fileDropTargeted) {
                fileImports.receive($0, at: .shelf, add: addFile)
            }
            .onChange(of: selectedItem?.id) { _, newValue in
                scrollToSelection(listProxy, newValue, false)
            }
            .onChange(of: hubOpenSequence) { _, _ in
                scrollToSelection(listProxy, selectedItem?.id, true)
            }
            .onAppear {
                scrollToSelection(listProxy, selectedItem?.id, true)
            }
        }
        // One drop pill per layout: the header carries it, so the shelf does not repeat it (#126). Dropping files on the
        // shelf itself still works through the onDrop above.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - HubShelfCardView

struct HubShelfCardView: View {
    @Environment(\.appearanceChrome) private var chrome
    let item: ClipboardItem
    @FocusState.Binding var focusedField: HubFocusTarget?
    let sideLength: CGFloat
    let collections: [ItemCollection]
    let isSelected: Bool
    let isKeyboardFocused: Bool
    var quickPasteNumber: Int?
    let isInCollection: (UUID) -> Bool
    let onSelect: () -> Void
    let onActivate: () -> Void
    let onPasteAsPlainText: () -> Void
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleCollectionMembership: (UUID) -> Void
    let onExport: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void
    var onEditImage: (() -> Void)?
    var onOpen: (() -> Void)?
    let makeDragItemProvider: () -> NSItemProvider

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var kind: ClipboardContentKind { item.contentKind }
    private var accent: Color { HubTheme.accentColor(for: item) }
    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: HubTheme.Radius.card, style: .continuous)
    }
    // "84" is the header + footer + padding this leaves for text (header is a fixed 30 pt, the
    // rest is the card's own top/bottom padding) — the content area's height is sideLength minus
    // that. The line height below is the 14 pt medium font the default text case actually draws in
    // (HubTextContentView.plain), not a constant that can drift from it.
    private var textLineLimit: Int {
        let lineHeight = HubTheme.lineHeight(size: 14, weight: .medium)
        return max(3, Int((sideLength - 84) / lineHeight))
    }

    var body: some View {
        let shadows = HubTheme.cardShadows(
            colorScheme: colorScheme,
            background: chrome.palette?.rgb(.background, increasedContrast: chrome.increasedContrast)
        )
        VStack(alignment: .leading, spacing: 0) {
            HubCardHeader(item: item, kind: kind, accent: accent)
                .padding(.horizontal, HubTheme.Space.x3)
                .frame(height: 30)
                .background(accent.opacity(colorScheme == .dark ? 0.20 : 0.13))

            content
                .padding(.horizontal, HubTheme.Space.x3)
                .padding(.top, HubTheme.Space.x2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HubCardFooter(item: item)
                .padding(.horizontal, HubTheme.Space.x3)
                .padding(.bottom, HubTheme.Space.x2)
                .padding(.top, HubTheme.Space.x1)
        }
        .frame(width: sideLength, height: sideLength, alignment: .topLeading)
        .background(
            cardShape
                .fill(isSelected ? chrome.color(.main, or: HubTheme.selectionFill) : chrome.color(.surface, or: HubTheme.cardFill))
        )
        .overlay(
            cardShape
                .strokeBorder(
                    isSelected ? chrome.color(.accent, or: HubTheme.selectionStroke) : (isHovered ? HubTheme.cardStrokeHovered : HubTheme.cardStroke),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .clipShape(cardShape)
        .overlay {
            if isKeyboardFocused {
                HubTheme.cardFocusOutline(cardShape)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let quickPasteNumber {
                HubQuickPasteBadge(number: quickPasteNumber)
                    .padding(HubTheme.Space.x2)
                    .compositingGroup()
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .shadow(color: shadows.ambient, radius: 10, y: 2)
        .shadow(color: shadows.key, radius: 28, x: 0, y: 10)
        .animation(HubTheme.Anim.motion(HubTheme.Anim.fastSpring), value: quickPasteNumber)
        .contentShape(cardShape)
        .focusable()
        .focused($focusedField, equals: .card(item.id))
        .onHover { isHovered = $0 }
        .onDrag(makeDragItemProvider)
        // Two separate onTapGesture modifiers left this to SwiftUI's gesture-conflict resolution,
        // which favoured the single tap; exclusively(before:) tries the double tap first instead.
        .gesture(
            TapGesture(count: 2)
                .onEnded { onActivate() }
                .exclusively(before: TapGesture(count: 1).onEnded { onSelect() })
        )
        .contextMenu {
            HubItemActionMenu(
                item: item,
                collections: collections,
                isInCollection: isInCollection,
                onPaste: onActivate,
                onPasteAsPlainText: onPasteAsPlainText,
                onCopy: onCopy,
                onToggleFavorite: onToggleFavorite,
                onToggleCollectionMembership: onToggleCollectionMembership,
                onExport: onExport,
                onShare: onShare,
                onDelete: onDelete,
                onEditImage: onEditImage,
                onOpen: onOpen
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title): \(item.accessibilityTitle)")
        .accessibilityValue(item.accessibilityTimestampAndSource)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            Button("Paste") { onActivate() }
            Button("Copy") { onCopy() }
            Button(item.isFavorite ? "Remove Favorite" : "Add Favorite") { onToggleFavorite() }
            Button("Delete", role: .destructive) { onDelete() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item.payload {
        case let .text(text):
            HubTextContentView(item: item, text: text, kind: kind, lineLimit: textLineLimit)
        case let .image(imageData):
            HubImagePreviewView(
                dataPath: imageData.thumbnailPath,
                fallbackSymbol: item.fallbackPreviewSymbol,
                accent: accent,
                cornerRadius: 10,
                padding: 0
            )
        case let .fileURL(url):
            HubFileContentView(url: url, title: item.fileTitle ?? url.lastPathComponent)
        }
    }
}

// MARK: - Card building blocks

struct HubCardHeader: View {
    let item: ClipboardItem
    let kind: ClipboardContentKind
    let accent: Color

    var body: some View {
        HStack(spacing: HubTheme.Space.x2) {
            Image(systemName: kind.symbolName)
                .font(HubTheme.TypeRamp.size11Bold)
                .foregroundStyle(accent)
            Text(kind.title)
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(1)
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(HubTheme.TypeRamp.size10Bold)
                    .foregroundStyle(HubTheme.accentBrand)
                    .accessibilityLabel("Favorite")
            }
            Spacer(minLength: 0)
            if let appIcon = item.sourceApplicationIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .help(item.sourceApplication?.localizedName ?? "")
            }
        }
    }
}

/// Text payloads rendered by what they are: links show their site, colours show a swatch,
/// code keeps its indentation. Rendering never changes the stored text.
struct HubTextContentView: View {
    let item: ClipboardItem
    let text: String
    let kind: ClipboardContentKind
    let lineLimit: Int

    @Environment(\.hubSearchTerms) private var searchTerms

    var body: some View {
        switch kind {
        case .link:
            if let url = item.linkURL {
                linkContent(url)
            } else {
                plain
            }
        case .color:
            if let value = item.colorValue {
                colorContent(value)
            } else {
                plain
            }
        case .code, .terminal:
            Text(HubClipboardTextView.highlighted(HubCodePreview.displayText(text), matching: searchTerms))
                .font(HubTheme.TypeRamp.codePreview)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(lineLimit + 1)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        default:
            plain
        }
    }

    private var plain: some View {
        HubClipboardTextView(text: text, fontSize: 14, fontWeight: .medium, lineLimit: lineLimit)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func linkContent(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x1) {
            Text(HubLinkPreview.displayHost(for: url))
                .font(HubTheme.TypeRamp.size17Bold)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(2)
            Text(HubLinkPreview.displayPath(for: url))
                .font(HubTheme.TypeRamp.size12Regular)
                .foregroundStyle(HubTheme.textSecondary)
                .lineLimit(max(2, lineLimit - 2))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func colorContent(_ value: ClipboardColorValue) -> some View {
        let swatch = Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(swatch)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(value.hexString)
                        .font(HubTheme.TypeRamp.size15BoldMonospaced)
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != value.hexString {
                        Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(HubTheme.TypeRamp.size11Monospaced)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(value.isLight || value.alpha < 0.5 ? Color.black.opacity(0.8) : Color.white)
                .padding(HubTheme.Space.x2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HubFileContentView: View {
    let url: URL
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.x2) {
            Image(nsImage: HubFileIconProvider.icon(for: url))
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
            Text(title)
                .font(HubTheme.TypeRamp.size14Semibold)
                .foregroundStyle(HubTheme.textPrimary)
                .lineLimit(2)
            Text((url.deletingLastPathComponent().path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                .font(HubTheme.TypeRamp.size11Regular)
                .foregroundStyle(HubTheme.textSecondary)
                .lineLimit(2)
                .truncationMode(.head)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct HubQuickPasteBadge: View {
    let number: Int

    var body: some View {
        Text("⌘\(number)")
            .font(HubTheme.TypeRamp.size12BoldRoundedMonoDigit)
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.72)))
            .accessibilityLabel("Command \(number) to paste")
    }
}

enum HubLinkPreview {
    static func displayHost(for url: URL) -> String {
        if url.scheme?.lowercased() == "mailto" {
            return url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
        }
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func displayPath(for url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let query = url.query(percentEncoded: false).map { "?\($0)" } ?? ""
        let combined = path + query
        return combined.isEmpty || combined == "/" ? url.absoluteString : combined
    }
}

enum HubCodePreview {
    /// Display-only: drops surrounding blank lines and expands tabs so indentation stays readable.
    static func displayText(_ text: String) -> String {
        text.trimmingCharacters(in: .newlines).replacingOccurrences(of: "\t", with: "    ")
    }
}

enum HubFileIconProvider {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

/// Thumbnails are small and requested on every render, so decode each one once.
enum HubThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    static func image(for relativePath: String) -> NSImage? {
        let url = ImageStore.imagesDirectoryURL.appendingPathComponent(relativePath)
        // Re-annotated screenshots keep their filename, so the modification date is part of the key.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(relativePath)|\(modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = try? ImageStore.load(relativePath: relativePath),
              let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - HubImagePreviewView

struct HubImagePreviewView: View {
    let dataPath: String
    let fallbackSymbol: String
    let accent: Color
    let cornerRadius: CGFloat
    let padding: CGFloat
    var fixedSize: CGSize? = nil

    private var previewShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            previewShape
                .fill(HubTheme.cardFillMuted)

            if let image = HubThumbnailCache.image(for: dataPath) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(padding)
            } else {
                HubItemIconView(icon: .system(fallbackSymbol), tint: accent, size: 20)
            }
        }
        .frame(
            width: fixedSize?.width,
            height: fixedSize?.height
        )
        .frame(maxWidth: fixedSize == nil ? .infinity : nil, maxHeight: fixedSize == nil ? .infinity : nil)
        .clipShape(previewShape)
    }
}

// MARK: - HubCardFooter

struct HubCardFooter: View {
    let item: ClipboardItem
    /// List rows have room for topic tags after the metadata; shelf cards don't.
    var showsTopics = false

    var body: some View {
        HStack(spacing: HubTheme.Space.x2) {
            Text(item.compactRelativeTimestamp)
                .font(HubTheme.TypeRamp.size12Semibold)
                .foregroundStyle(HubTheme.textSecondary)
                .lineLimit(1)
            if let detail = item.detailSummary {
                Text("·")
                    .foregroundStyle(HubTheme.textTertiary)
                Text(detail)
                    .font(HubTheme.TypeRamp.size12MediumMonoDigit)
                    .foregroundStyle(HubTheme.textSecondary)
                    .lineLimit(1)
            }
            if showsTopics, !item.topics.isEmpty {
                Text("·")
                    .foregroundStyle(HubTheme.textTertiary)
                Label(item.topics.joined(separator: ", "), systemImage: "tag")
                    .labelStyle(.titleAndIcon)
                    .font(HubTheme.TypeRamp.size12Medium)
                    .foregroundStyle(HubTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            HubImageInsightBadges(item: item)
        }
    }
}

/// Small marks on image cards for what Vision found: a QR code link (click to open) and a
/// near-duplicate of an earlier image. Nothing for other items.
struct HubImageInsightBadges: View {
    let item: ClipboardItem

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: HubTheme.Space.x1) {
            if item.intelligence?.nearDuplicateOf != nil {
                Image(systemName: "square.on.square")
                    .font(HubTheme.TypeRamp.size11Bold)
                    .foregroundStyle(HubTheme.textSecondary)
                    .help("Looks almost the same as an earlier image")
                    .accessibilityHidden(true)
            }
            if let url = item.barcodeURL {
                Button {
                    openURL(url)
                } label: {
                    Image(systemName: "qrcode")
                        .font(HubTheme.TypeRamp.size11Bold)
                        .foregroundStyle(HubTheme.accentBrand)
                }
                .buttonStyle(.plain)
                .help("Open \(url.host() ?? url.absoluteString) from the QR code")
                .accessibilityLabel("Open QR Code Link")
            }
        }
    }
}

extension ClipboardItem {
    /// Short, scannable metadata: character/line counts, image size, or file type.
    var detailSummary: String? {
        switch payload {
        case let .text(text):
            switch contentKind {
            case .link, .color:
                return nil
            default:
                let characters = text.count
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
                let charLabel = characters == 1 ? "1 char" : "\(characters.formatted()) chars"
                return lines > 1 ? "\(lines) lines" : charLabel
            }
        case let .image(image):
            guard let size = ImageStore.pixelSize(relativePath: image.imagePath) else { return nil }
            return "\(Int(size.width))×\(Int(size.height))"
        case let .fileURL(url):
            if otherFileURLs != nil { return "\(fileURLs.count.formatted()) files" }
            if url.hasDirectoryPath { return "Folder" }
            let ext = url.pathExtension.uppercased()
            return ext.isEmpty ? nil : ext
        }
    }
}
