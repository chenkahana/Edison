import AppKit
import Combine
import CoreImage
import Foundation

enum ScreenshotTool: String, CaseIterable, Identifiable {
    case select = "Select"
    case arrow = "Arrow"
    case line = "Line"
    case rectangle = "Rectangle"
    case ellipse = "Ellipse"
    case pen = "Pen"
    case highlighter = "Highlighter"
    case text = "Text"
    case counter = "Step Counter"
    case redact = "Pixelate"
    case crop = "Crop"

    var id: String { rawValue }

    /// Single-key shortcut, active whenever the editor is not editing text.
    var shortcutKey: Character {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .line: return "l"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .pen: return "p"
        case .highlighter: return "h"
        case .text: return "t"
        case .counter: return "n"
        case .redact: return "b"
        case .crop: return "c"
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .pen: return "scribble"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .redact: return "checkerboard.rectangle"
        case .crop: return "crop"
        }
    }

    static func forShortcutKey(_ key: Character) -> ScreenshotTool? {
        allCases.first { $0.shortcutKey == key }
    }
}

/// Discrete size presets shared by stroke width and text size, so one control
/// scales every mark consistently (and ⌘[ / ⌘] can step through it).
enum AnnotationSizePreset: Int, CaseIterable, Identifiable {
    case small, medium, large, extraLarge

    var id: Int { rawValue }

    var lineWidth: Double {
        switch self {
        case .small: return 3
        case .medium: return 6
        case .large: return 10
        case .extraLarge: return 16
        }
    }

    var fontSize: Double {
        switch self {
        case .small: return 20
        case .medium: return 30
        case .large: return 44
        case .extraLarge: return 64
        }
    }

    var title: String {
        switch self {
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        case .extraLarge: return "XL"
        }
    }

    static func nearest(toLineWidth lineWidth: Double) -> AnnotationSizePreset {
        allCases.min { abs($0.lineWidth - lineWidth) < abs($1.lineWidth - lineWidth) } ?? .medium
    }

    func stepped(by delta: Int) -> AnnotationSizePreset {
        AnnotationSizePreset(rawValue: max(0, min(Self.allCases.count - 1, rawValue + delta))) ?? self
    }
}

struct ScreenshotDraft: Identifiable {
    let id: UUID
    private let png: PNG
    let fileNameHint: String
    let captureDisplayID: CGDirectDisplayID?
    let captureRect: CGRect?

    private enum PNG {
        case data(Data)
        case job(ScreenshotPNGJob)
    }

    /// The capture as a PNG. Right after a capture this waits for the encoder, so don't read it before the thumbnail
    /// is on screen. Empty if the capture couldn't be encoded.
    var baseImageData: Data {
        switch png {
        case let .data(data): return data
        case let .job(job): return (try? job.waitForData()) ?? Data()
        }
    }

    init(
        id: UUID = UUID(),
        baseImageData: Data,
        fileNameHint: String,
        captureDisplayID: CGDirectDisplayID? = nil,
        captureRect: CGRect? = nil
    ) {
        self.id = id
        self.png = .data(baseImageData)
        self.fileNameHint = fileNameHint
        self.captureDisplayID = captureDisplayID
        self.captureRect = captureRect
    }

    /// A capture whose PNG is still being encoded.
    init(pngJob: ScreenshotPNGJob, fileNameHint: String, captureDisplayID: CGDirectDisplayID?, captureRect: CGRect?) {
        self.id = UUID()
        self.png = .job(pngJob)
        self.fileNameHint = fileNameHint
        self.captureDisplayID = captureDisplayID
        self.captureRect = captureRect
    }
}

enum ScreenshotResizeHandle: Hashable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing
    case arrowStart
    case arrowEnd
}

struct ScreenshotAnnotationHandle: Hashable {
    var annotationID: UUID
    var handle: ScreenshotResizeHandle
    var point: CGPoint

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.annotationID == rhs.annotationID
            && lhs.handle == rhs.handle
            && lhs.point.x == rhs.point.x
            && lhs.point.y == rhs.point.y
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(annotationID)
        hasher.combine(handle)
        hasher.combine(point.x)
        hasher.combine(point.y)
    }
}

enum ScreenshotAnnotationKind: String, Hashable {
    case arrow
    case line
    case rectangle
    case ellipse
    case pen
    case highlighter
    case text
    case counter
    case redact

    /// Kinds whose geometry is a start/end segment.
    var isSegment: Bool { self == .arrow || self == .line }
    /// Kinds whose geometry is a freehand point list.
    var isFreehand: Bool { self == .pen || self == .highlighter }
}

struct ScreenshotAnnotation: Identifiable, Equatable {
    var id = UUID()
    var kind: ScreenshotAnnotationKind
    var rect: CGRect
    var startPoint: CGPoint?
    var endPoint: CGPoint?
    var points: [CGPoint]
    var text: String
    var number: Int
    var color: CodableColor
    var lineWidth: Double
    var fontSize: Double
    var blurRadius: Double

    init(
        kind: ScreenshotAnnotationKind,
        rect: CGRect,
        startPoint: CGPoint? = nil,
        endPoint: CGPoint? = nil,
        points: [CGPoint] = [],
        text: String = "",
        number: Int = 0,
        color: CodableColor = .systemRed,
        lineWidth: Double = 6,
        fontSize: Double = 34,
        blurRadius: Double = 18
    ) {
        self.kind = kind
        self.rect = rect.standardized
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.points = points
        self.text = text
        self.number = number
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.blurRadius = blurRadius
    }

    private init(kind: ScreenshotAnnotationKind, rect: CGRect, style: AnnotationStyleSettings) {
        self.init(
            kind: kind,
            rect: rect,
            color: style.color,
            lineWidth: style.lineWidth,
            fontSize: style.fontSize,
            blurRadius: style.blurRadius
        )
    }

    static func arrow(start: CGPoint, end: CGPoint, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        segment(.arrow, start: start, end: end, style: style)
    }

    static func line(start: CGPoint, end: CGPoint, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        segment(.line, start: start, end: end, style: style)
    }

    private static func segment(
        _ kind: ScreenshotAnnotationKind,
        start: CGPoint,
        end: CGPoint,
        style: AnnotationStyleSettings
    ) -> ScreenshotAnnotation {
        var annotation = ScreenshotAnnotation(kind: kind, rect: .zero, style: style)
        annotation.startPoint = start
        annotation.endPoint = end
        annotation.rect = CGRect(segmentFrom: start, to: end)
        return annotation
    }

    static func rectangle(_ rect: CGRect, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        ScreenshotAnnotation(kind: .rectangle, rect: rect, style: style)
    }

    static func ellipse(_ rect: CGRect, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        ScreenshotAnnotation(kind: .ellipse, rect: rect, style: style)
    }

    static func redact(_ rect: CGRect, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        ScreenshotAnnotation(kind: .redact, rect: rect, style: style)
    }

    static func freehand(
        _ kind: ScreenshotAnnotationKind,
        points: [CGPoint],
        style: AnnotationStyleSettings
    ) -> ScreenshotAnnotation {
        var annotation = ScreenshotAnnotation(kind: kind, rect: .zero, style: style)
        annotation.points = points
        annotation.rect = CGRect(enclosing: points)
        return annotation
    }

    static func counter(_ number: Int, center: CGPoint, style: AnnotationStyleSettings) -> ScreenshotAnnotation {
        let diameter = counterDiameter(fontSize: style.fontSize)
        var annotation = ScreenshotAnnotation(
            kind: .counter,
            rect: CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter),
            style: style
        )
        annotation.number = number
        return annotation
    }

    static func counterDiameter(fontSize: Double) -> CGFloat {
        CGFloat(max(26, fontSize * 1.15))
    }

    static func text(
        _ text: String,
        origin: CGPoint,
        style: AnnotationStyleSettings
    ) -> ScreenshotAnnotation {
        var annotation = ScreenshotAnnotation(kind: .text, rect: .zero, style: style)
        annotation.text = text
        annotation.rect = CGRect(origin: origin, size: ScreenshotAnnotationRenderer.textSize(text, fontSize: style.fontSize))
        return annotation
    }

    /// The tightest rect that visually contains the mark, used for selection and hit-testing.
    var bounds: CGRect {
        switch kind {
        case .arrow, .line:
            guard let startPoint, let endPoint else { return rect }
            return CGRect(segmentFrom: startPoint, to: endPoint)
                .insetBy(dx: -max(lineWidth, 12), dy: -max(lineWidth, 12))
        case .pen, .highlighter:
            let inset = -max(ScreenshotAnnotationRenderer.strokeWidth(for: self) / 2, 6)
            return CGRect(enclosing: points).insetBy(dx: inset, dy: inset)
        case .rectangle, .ellipse, .text, .counter, .redact:
            return rect.standardized
        }
    }

    func handles() -> [ScreenshotAnnotationHandle] {
        switch kind {
        case .arrow, .line:
            guard let startPoint, let endPoint else { return [] }
            return [
                ScreenshotAnnotationHandle(annotationID: id, handle: .arrowStart, point: startPoint),
                ScreenshotAnnotationHandle(annotationID: id, handle: .arrowEnd, point: endPoint)
            ]
        case .pen, .highlighter, .counter:
            return []
        case .rectangle, .ellipse, .text, .redact:
            let bounds = rect.standardized
            return [
                ScreenshotAnnotationHandle(annotationID: id, handle: .topLeading, point: CGPoint(x: bounds.minX, y: bounds.maxY)),
                ScreenshotAnnotationHandle(annotationID: id, handle: .topTrailing, point: CGPoint(x: bounds.maxX, y: bounds.maxY)),
                ScreenshotAnnotationHandle(annotationID: id, handle: .bottomLeading, point: CGPoint(x: bounds.minX, y: bounds.minY)),
                ScreenshotAnnotationHandle(annotationID: id, handle: .bottomTrailing, point: CGPoint(x: bounds.maxX, y: bounds.minY))
            ]
        }
    }

    func contains(_ point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch kind {
        case .arrow, .line:
            guard let startPoint, let endPoint else { return false }
            return point.distanceToSegment(start: startPoint, end: endPoint) <= max(tolerance, CGFloat(lineWidth))
        case .pen, .highlighter:
            let reach = max(tolerance, ScreenshotAnnotationRenderer.strokeWidth(for: self) / 2)
            if points.count == 1, let only = points.first {
                return hypot(point.x - only.x, point.y - only.y) <= reach
            }
            return zip(points, points.dropFirst()).contains { point.distanceToSegment(start: $0, end: $1) <= reach }
        case .ellipse:
            let r = rect.standardized.insetBy(dx: -tolerance, dy: -tolerance)
            guard r.width > 0, r.height > 0 else { return false }
            let nx = (point.x - r.midX) / (r.width / 2)
            let ny = (point.y - r.midY) / (r.height / 2)
            return nx * nx + ny * ny <= 1
        case .rectangle, .text, .counter, .redact:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    func moved(by delta: CGSize) -> ScreenshotAnnotation {
        var copy = self
        copy.rect = rect.offsetBy(dx: delta.width, dy: delta.height)
        copy.startPoint = startPoint.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        copy.endPoint = endPoint.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        copy.points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        return copy
    }

    func resized(handle: ScreenshotResizeHandle, to point: CGPoint) -> ScreenshotAnnotation {
        var copy = self

        switch (kind, handle) {
        case (.arrow, .arrowStart), (.line, .arrowStart):
            copy.startPoint = point
        case (.arrow, .arrowEnd), (.line, .arrowEnd):
            copy.endPoint = point
        case (.rectangle, _), (.ellipse, _), (.text, _), (.redact, _):
            var bounds = rect.standardized
            switch handle {
            case .topLeading:
                bounds = CGRect(x: point.x, y: bounds.minY, width: bounds.maxX - point.x, height: point.y - bounds.minY)
            case .topTrailing:
                bounds = CGRect(x: bounds.minX, y: bounds.minY, width: point.x - bounds.minX, height: point.y - bounds.minY)
            case .bottomLeading:
                bounds = CGRect(x: point.x, y: point.y, width: bounds.maxX - point.x, height: bounds.maxY - point.y)
            case .bottomTrailing:
                bounds = CGRect(x: bounds.minX, y: point.y, width: point.x - bounds.minX, height: bounds.maxY - point.y)
            case .arrowStart, .arrowEnd:
                break
            }
            bounds = bounds.standardized
            bounds.size.width = max(bounds.width, 20)
            bounds.size.height = max(bounds.height, 20)
            if copy.kind == .text {
                copy.fontSize = max(14, min(120, ScreenshotAnnotationRenderer.fontSize(fittingHeight: bounds.height)))
                bounds.size = ScreenshotAnnotationRenderer.textSize(copy.text, fontSize: copy.fontSize)
            }
            copy.rect = bounds
        default:
            break
        }

        if copy.kind.isSegment, let startPoint = copy.startPoint, let endPoint = copy.endPoint {
            copy.rect = CGRect(segmentFrom: startPoint, to: endPoint)
        }

        return copy
    }
}

extension CGRect {
    init(segmentFrom start: CGPoint, to end: CGPoint) {
        self.init(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    init(enclosing points: [CGPoint]) {
        guard let first = points.first else {
            self = .zero
            return
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = Swift.min(minX, point.x)
            maxX = Swift.max(maxX, point.x)
            minY = Swift.min(minY, point.y)
            maxY = Swift.max(maxY, point.y)
        }
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// Shift-key constraints shared by every drawing tool.
enum AnnotationConstraint {
    /// Snaps the segment end so the angle is a multiple of 45°.
    static func snappedSegmentEnd(start: CGPoint, end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return end }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
    }

    /// Grows the drag rect into a square anchored at the start point.
    static func squareRect(start: CGPoint, end: CGPoint) -> CGRect {
        let side = max(abs(end.x - start.x), abs(end.y - start.y))
        let x = end.x >= start.x ? start.x : start.x - side
        let y = end.y >= start.y ? start.y : start.y - side
        return CGRect(x: x, y: y, width: side, height: side)
    }
}

enum EditorZoomCommand: Equatable {
    case zoomIn
    case zoomOut
    case reset
}

enum EditorZoom {
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 8.0
    static let defaultZoom: CGFloat = 1.0
    static let steps: [CGFloat] = [0.25, 0.33, 0.5, 0.67, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]

    static func clamped(_ zoom: CGFloat) -> CGFloat {
        guard zoom.isFinite else { return defaultZoom }
        return Swift.min(Swift.max(zoom, minZoom), maxZoom)
    }

    static func steppedIn(from zoom: CGFloat) -> CGFloat {
        let current = clamped(zoom)
        return steps.first(where: { $0 > current + 0.001 }) ?? maxZoom
    }

    static func steppedOut(from zoom: CGFloat) -> CGFloat {
        let current = clamped(zoom)
        return steps.last(where: { $0 < current - 0.001 }) ?? minZoom
    }

    static func pinch(baseZoom: CGFloat, magnification: CGFloat) -> CGFloat {
        guard magnification.isFinite, magnification > 0 else { return clamped(baseZoom) }
        return clamped(clamped(baseZoom) * magnification)
    }

    static func canZoomIn(_ zoom: CGFloat) -> Bool {
        clamped(zoom) < maxZoom - 0.001
    }

    static func canZoomOut(_ zoom: CGFloat) -> Bool {
        clamped(zoom) > minZoom + 0.001
    }

    static func isDefault(_ zoom: CGFloat) -> Bool {
        abs(clamped(zoom) - defaultZoom) < 0.005
    }

    static func formattedPercentage(_ zoom: CGFloat) -> String {
        "\(Int((clamped(zoom) * 100).rounded()))%"
    }

    static func command(forKeyCode keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> EditorZoomCommand? {
        let normalized = modifiers.intersection([.command, .option, .control, .shift])
        let lower = characters.lowercased()
        if normalized == [.command] {
            if lower == "=" || lower == "+" || keyCode == 69 { return .zoomIn }
            if lower == "-" || keyCode == 78 { return .zoomOut }
            if lower == "0" || keyCode == 82 { return .reset }
        } else if normalized == [.command, .shift] {
            if lower == "+" || lower == "=" || keyCode == 24 { return .zoomIn }
            if lower == "0" { return .reset }
        }
        return nil
    }
}

struct EditorViewportTransform: Equatable {
    let viewportSize: CGSize
    let visibleImageRect: CGRect
    let zoom: CGFloat
    let padding: CGFloat
    let fitScale: CGFloat
    let displayScale: CGFloat
    let contentSize: CGSize
    let displayRect: CGRect

    init(
        viewportSize: CGSize,
        visibleImageRect: CGRect,
        zoom: CGFloat = EditorZoom.defaultZoom,
        padding: CGFloat = 0
    ) {
        let clampedZoom = EditorZoom.clamped(zoom)
        let safePadding = max(0, padding)
        let safeViewport = CGSize(width: max(0, viewportSize.width), height: max(0, viewportSize.height))
        let imageRect = visibleImageRect.standardized

        self.viewportSize = safeViewport
        self.visibleImageRect = imageRect
        self.zoom = clampedZoom
        self.padding = safePadding

        guard imageRect.width > 0, imageRect.height > 0,
              safeViewport.width > 0, safeViewport.height > 0 else {
            self.fitScale = 1
            self.displayScale = clampedZoom
            self.contentSize = safeViewport
            self.displayRect = CGRect(origin: .zero, size: safeViewport)
            return
        }

        let usableWidth = max(1, safeViewport.width - safePadding * 2)
        let usableHeight = max(1, safeViewport.height - safePadding * 2)
        // Cap baseline fit at 2x so small captures don't start overly soft.
        let fit = min(usableWidth / imageRect.width, usableHeight / imageRect.height, 2)
        let scale = fit * clampedZoom
        let scaledSize = CGSize(width: imageRect.width * scale, height: imageRect.height * scale)
        let content = CGSize(
            width: max(safeViewport.width, scaledSize.width + safePadding * 2),
            height: max(safeViewport.height, scaledSize.height + safePadding * 2)
        )

        self.fitScale = fit
        self.displayScale = scale
        self.contentSize = content
        self.displayRect = CGRect(
            x: (content.width - scaledSize.width) * 0.5,
            y: (content.height - scaledSize.height) * 0.5,
            width: scaledSize.width,
            height: scaledSize.height
        )
    }

    var isScrollable: Bool {
        contentSize.width > viewportSize.width + 0.5 || contentSize.height > viewportSize.height + 0.5
    }

    func toImagePoint(_ contentPoint: CGPoint, clamped: Bool = true) -> CGPoint {
        guard displayRect.width > 0, displayRect.height > 0 else { return visibleImageRect.origin }
        let rawX = (contentPoint.x - displayRect.minX) / displayRect.width
        let rawY = (contentPoint.y - displayRect.minY) / displayRect.height
        let normalizedX = clamped ? min(max(rawX, 0), 1) : rawX
        let normalizedY = clamped ? min(max(rawY, 0), 1) : rawY
        return CGPoint(
            x: visibleImageRect.minX + normalizedX * visibleImageRect.width,
            y: visibleImageRect.minY + (1 - normalizedY) * visibleImageRect.height
        )
    }

    func toImagePoint(fromViewport viewportPoint: CGPoint, scrollOffset: CGPoint, clamped: Bool = true) -> CGPoint {
        toImagePoint(
            CGPoint(x: viewportPoint.x + scrollOffset.x, y: viewportPoint.y + scrollOffset.y),
            clamped: clamped
        )
    }

    func toDisplayPoint(_ imagePoint: CGPoint) -> CGPoint {
        guard visibleImageRect.width > 0, visibleImageRect.height > 0 else { return displayRect.origin }
        let normalizedX = (imagePoint.x - visibleImageRect.minX) / visibleImageRect.width
        let normalizedY = (imagePoint.y - visibleImageRect.minY) / visibleImageRect.height
        return CGPoint(
            x: displayRect.minX + normalizedX * displayRect.width,
            y: displayRect.minY + (1 - normalizedY) * displayRect.height
        )
    }

    func toViewportPoint(fromImage imagePoint: CGPoint, scrollOffset: CGPoint) -> CGPoint {
        let displayPoint = toDisplayPoint(imagePoint)
        return CGPoint(x: displayPoint.x - scrollOffset.x, y: displayPoint.y - scrollOffset.y)
    }

    func frameFor(imageRect rect: CGRect) -> CGRect {
        let origin = toDisplayPoint(CGPoint(x: rect.minX, y: rect.maxY))
        let opposite = toDisplayPoint(CGPoint(x: rect.maxX, y: rect.minY))
        return CGRect(
            x: min(origin.x, opposite.x),
            y: min(origin.y, opposite.y),
            width: abs(opposite.x - origin.x),
            height: abs(opposite.y - origin.y)
        )
    }

    func hitTolerance(screenPoints: CGFloat) -> CGFloat {
        guard displayScale > 0 else { return screenPoints }
        return screenPoints / displayScale
    }

    func hitHandle(
        at imagePoint: CGPoint,
        in annotation: ScreenshotAnnotation,
        screenTolerance: CGFloat = 10
    ) -> ScreenshotAnnotationHandle? {
        let tolerance = hitTolerance(screenPoints: screenTolerance)
        return annotation.handles()
            .map { ($0, hypot($0.point.x - imagePoint.x, $0.point.y - imagePoint.y)) }
            .filter { $0.1 <= tolerance }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    func hitAnnotation(
        at imagePoint: CGPoint,
        in annotations: [ScreenshotAnnotation],
        screenTolerance: CGFloat = 8
    ) -> ScreenshotAnnotation? {
        let tolerance = hitTolerance(screenPoints: screenTolerance)
        return annotations.reversed().first(where: { $0.contains(imagePoint, tolerance: tolerance) })
    }

    func clampedCropRect(from start: CGPoint, to end: CGPoint, constrained: Bool) -> CGRect {
        let raw = constrained
            ? AnnotationConstraint.squareRect(start: start, end: end)
            : CGRect(segmentFrom: start, to: end)
        let clipped = raw.intersection(visibleImageRect)
        return clipped.isNull ? .zero : clipped
    }
}

struct ScreenshotDocumentSnapshot: Equatable {
    var cropRect: CGRect?
    var annotations: [ScreenshotAnnotation]

    static let empty = ScreenshotDocumentSnapshot(cropRect: nil, annotations: [])
}

/// Text being typed on the canvas, before it becomes an annotation.
struct ScreenshotTextDraft: Equatable {
    /// Top-left of the text in image coordinates.
    var topLeft: CGPoint
    var text: String
    var editingID: UUID?
}

@MainActor
final class ScreenshotSession: ObservableObject, Identifiable {
    let id: UUID
    let draft: ScreenshotDraft

    @Published private(set) var history: [ScreenshotDocumentSnapshot]
    @Published private(set) var historyIndex: Int
    @Published var selectedAnnotationID: UUID?
    @Published var textDraft: ScreenshotTextDraft?
    @Published private(set) var committedItemID: UUID?

    private var committedSnapshot: ScreenshotDocumentSnapshot?
    private var commitCount = 0
    private var lastNudge: (annotationID: UUID, commitCount: Int, historyIndex: Int)?

    init(
        draft: ScreenshotDraft,
        initialSnapshot: ScreenshotDocumentSnapshot = .empty,
        committedItemID: UUID? = nil,
        committedSnapshot: ScreenshotDocumentSnapshot? = nil
    ) {
        self.id = draft.id
        self.draft = draft
        self.history = [initialSnapshot]
        self.historyIndex = 0
        self.committedItemID = committedItemID
        self.committedSnapshot = committedSnapshot
    }

    var currentSnapshot: ScreenshotDocumentSnapshot {
        history[historyIndex]
    }

    private static let ciContext = CIContext()
    private var pixelatedCache: [Int: CGImage] = [:]

    /// The capture, already decoded: decoding a 5K PNG on the main thread takes about half a second. Weak, so the
    /// pixels go when nothing shows them.
    weak var decodedImage: NSImage?
    /// The same picture in the display's colours, for the thumbnail and its landing. Never edited or saved.
    weak var shownImage: NSImage?
    private(set) lazy var baseImage: NSImage? = decodedImage ?? NSImage(data: draft.baseImageData)
    private(set) lazy var baseCGImage: CGImage? = baseImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    private(set) lazy var canvasSize: CGSize = baseImage?.size ?? .zero

    var visibleImageRect: CGRect {
        currentSnapshot.cropRect ?? CGRect(origin: .zero, size: canvasSize)
    }

    var canUndo: Bool { historyIndex > 0 }
    var canRedo: Bool { historyIndex < history.count - 1 }
    var hasCommittedHistoryItem: Bool { committedItemID != nil }

    var hasUnsavedChanges: Bool {
        if let committedSnapshot {
            return committedSnapshot != currentSnapshot
        }
        return currentSnapshot != .empty || committedItemID == nil
    }

    func commit(snapshot: ScreenshotDocumentSnapshot) {
        var next = Array(history.prefix(historyIndex + 1))
        next.append(snapshot)
        if next.count > 100 {
            next.removeFirst(next.count - 100)
        }
        history = next
        historyIndex = history.count - 1
        commitCount += 1
    }

    /// Turns the text being typed into an annotation, or updates the one being edited.
    func commitTextDraft(style: AnnotationStyleSettings) {
        guard let draft = textDraft else { return }
        textDraft = nil
        let text = draft.text
        let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        var snapshot = currentSnapshot
        if let editingID = draft.editingID,
           let index = snapshot.annotations.firstIndex(where: { $0.id == editingID }) {
            if isBlank {
                snapshot.annotations.remove(at: index)
                selectedAnnotationID = nil
            } else {
                snapshot.annotations[index].text = text
                snapshot.annotations[index].rect.size = ScreenshotAnnotationRenderer.textSize(
                    text,
                    fontSize: snapshot.annotations[index].fontSize
                )
            }
        } else {
            guard !isBlank else { return }
            let height = ScreenshotAnnotationRenderer.textSize(text, fontSize: style.fontSize).height
            let annotation = ScreenshotAnnotation.text(
                text,
                origin: CGPoint(x: draft.topLeft.x, y: draft.topLeft.y - height),
                style: style
            )
            snapshot.annotations.append(annotation)
            selectedAnnotationID = annotation.id
        }
        if snapshot != currentSnapshot {
            commit(snapshot: snapshot)
        }
    }

    func undo() {
        guard canUndo else { return }
        historyIndex -= 1
        if !currentSnapshot.annotations.contains(where: { $0.id == selectedAnnotationID }) {
            selectedAnnotationID = nil
        }
    }

    func redo() {
        guard canRedo else { return }
        historyIndex += 1
        if !currentSnapshot.annotations.contains(where: { $0.id == selectedAnnotationID }) {
            selectedAnnotationID = nil
        }
    }

    func deleteSelectedAnnotation() {
        guard let selectedAnnotationID else { return }
        var snapshot = currentSnapshot
        snapshot.annotations.removeAll { $0.id == selectedAnnotationID }
        self.selectedAnnotationID = nil
        commit(snapshot: snapshot)
    }

    /// Next number for the step-counter tool.
    var nextCounterNumber: Int {
        (currentSnapshot.annotations.filter { $0.kind == .counter }.map(\.number).max() ?? 0) + 1
    }

    func updateSelectedAnnotation(_ mutate: (inout ScreenshotAnnotation) -> Void) {
        guard let selectedAnnotationID else { return }
        var snapshot = currentSnapshot
        guard let index = snapshot.annotations.firstIndex(where: { $0.id == selectedAnnotationID }) else { return }
        mutate(&snapshot.annotations[index])
        commit(snapshot: snapshot)
    }

    /// Arrow-key nudges of the same annotation, with nothing in between, are one undo step.
    func nudgeSelectedAnnotation(by delta: CGSize) {
        guard let selectedAnnotationID else { return }
        var snapshot = currentSnapshot
        guard let index = snapshot.annotations.firstIndex(where: { $0.id == selectedAnnotationID }) else { return }
        snapshot.annotations[index] = snapshot.annotations[index].moved(by: delta)
        if let lastNudge, lastNudge.annotationID == selectedAnnotationID,
           lastNudge.commitCount == commitCount, lastNudge.historyIndex == historyIndex {
            history[historyIndex] = snapshot
        } else {
            commit(snapshot: snapshot)
        }
        lastNudge = (selectedAnnotationID, commitCount, historyIndex)
    }

    func recordCommit(itemID: UUID?, snapshot: ScreenshotDocumentSnapshot? = nil) {
        committedItemID = itemID
        committedSnapshot = snapshot ?? currentSnapshot
    }

    /// The history item this session was going to be couldn't be saved, so it counts as unsaved again.
    func forgetCommit() {
        committedItemID = nil
        committedSnapshot = nil
    }

    func duplicateForEditing() -> ScreenshotSession {
        let copy = ScreenshotSession(
            draft: draft,
            initialSnapshot: currentSnapshot,
            committedItemID: committedItemID,
            committedSnapshot: committedSnapshot
        )
        copy.decodedImage = decodedImage
        return copy
    }

    // MARK: - Rendering

    /// The base image cropped to `rect` (image points, bottom-left origin).
    func croppedBaseImage(to rect: CGRect) -> CGImage? {
        guard let cgImage = baseCGImage else { return nil }
        let size = canvasSize
        guard size.width > 0, size.height > 0 else { return nil }
        let scaleX = CGFloat(cgImage.width) / size.width
        let scaleY = CGFloat(cgImage.height) / size.height
        // CGImage cropping uses a top-left origin; annotation space is bottom-left.
        let pixelRect = CGRect(
            x: rect.minX * scaleX,
            y: (size.height - rect.maxY) * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral
        return cgImage.cropping(to: pixelRect)
    }

    /// The whole base image pixelated with `blockSize` points per block, cached per size.
    func pixelatedBaseImage(blockSize: Double) -> CGImage? {
        let key = max(4, Int(blockSize.rounded()))
        if let cached = pixelatedCache[key] { return cached }
        guard let cgImage = baseCGImage else { return nil }

        let pixelsPerPoint = CGFloat(cgImage.width) / max(canvasSize.width, 1)
        let input = CIImage(cgImage: cgImage)
        let output = input
            .clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: CGFloat(key) * pixelsPerPoint,
                kCIInputCenterKey: CIVector(x: 0, y: 0)
            ])
            .cropped(to: input.extent)
            // Solid, or the original would show through where the image is transparent.
            .composited(over: CIImage(color: .white).cropped(to: input.extent))
        guard let rendered = Self.ciContext.createCGImage(output, from: input.extent) else { return nil }
        pixelatedCache[key] = rendered
        return rendered
    }

    func drawAnnotations(
        _ annotations: [ScreenshotAnnotation],
        in context: CGContext,
        displayScale: CGFloat
    ) {
        ScreenshotAnnotationRenderer.draw(
            annotations,
            in: context,
            displayScale: displayScale,
            canvasSize: canvasSize,
            pixelatedSource: { [weak self] in self?.pixelatedBaseImage(blockSize: $0) }
        )
    }

    func makePNGInput() throws -> ScreenshotPNGJob.Input {
        // Nothing was drawn or cropped, so the capture is already the result.
        if currentSnapshot == .empty, draft.baseImageData.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return .originalPNG(draft.baseImageData)
        }
        guard let cgImage = renderedCGImage() else { throw CocoaError(.fileWriteUnknown) }
        return .raster(cgImage, pointSize: visibleImageRect.standardized.size)
    }

    func renderedPNGData() throws -> Data { try makePNGInput().encode() }

    func renderedImage() -> NSImage? {
        guard let cgImage = renderedCGImage() else { return nil }
        return NSImage(cgImage: cgImage, size: visibleImageRect.standardized.size)
    }

    func renderedCGImage() -> CGImage? {
        let visibleRect = visibleImageRect.standardized
        guard visibleRect.width > 0, visibleRect.height > 0,
              let cropped = croppedBaseImage(to: visibleRect) else { return nil }

        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let preferredSpace = cropped.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? sRGB
        guard let context = CGContext(
            data: nil,
            width: cropped.width,
            height: cropped.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: preferredSpace,
            bitmapInfo: bitmapInfo
        ) ?? CGContext(
            data: nil,
            width: cropped.width,
            height: cropped.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        let scaleX = CGFloat(cropped.width) / visibleRect.width
        let scaleY = CGFloat(cropped.height) / visibleRect.height
        context.scaleBy(x: scaleX, y: scaleY)
        context.translateBy(x: -visibleRect.minX, y: -visibleRect.minY)
        drawAnnotations(currentSnapshot.annotations, in: context, displayScale: scaleX)
        return context.makeImage()
    }
}

private extension CGPoint {
    func distanceToSegment(start: CGPoint, end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        if dx == 0, dy == 0 {
            return hypot(x - start.x, y - start.y)
        }

        let projection = ((x - start.x) * dx + (y - start.y) * dy) / (dx * dx + dy * dy)
        let clamped = min(max(projection, 0), 1)
        let projected = CGPoint(x: start.x + clamped * dx, y: start.y + clamped * dy)
        return hypot(x - projected.x, y - projected.y)
    }
}
