import AppKit
import CoreGraphics
import Foundation
import OSLog
import ScreenCaptureKit

enum CaptureRequest {
    case screenshot
    case window
    case fullScreen
    case previousArea
}

/// A capture that can be shown now, while its PNG is still being encoded.
struct CapturedImage {
    let cgImage: CGImage
    let pointSize: CGSize
    let pngJob: ScreenshotPNGJob

    init(
        _ cgImage: CGImage,
        pointSize: CGSize,
        encode: @escaping ScreenshotPNGJob.Encoder = { try $0.encode() }
    ) {
        self.cgImage = cgImage
        self.pointSize = pointSize
        pngJob = ScreenshotPNGJob(input: .raster(cgImage, pointSize: pointSize), encode: encode)
    }

    /// Encodes `source` and, at the same time, copies it for showing. Core Animation prepares an image that isn't in
    /// plain memory on the main thread, which for a 5K display holds up the whole app.
    init(copying source: CGImage, pointSize: CGSize) async {
        self.pointSize = pointSize
        pngJob = ScreenshotPNGJob(input: .raster(source, pointSize: pointSize), encode: { try $0.encode() })
        cgImage = await Task.detached(priority: .userInitiated) { ImageProcessing.detachedCopy(of: source) }.value
    }
}

enum CaptureResult {
    case captured(CapturedImage, displayID: CGDirectDisplayID?, rect: CGRect?)
    /// Only a PNG: what `screencapture` gives when ScreenCaptureKit fails.
    case success(data: Data, displayID: CGDirectDisplayID?, rect: CGRect?)
    case cancelled
    case permissionDenied
    case failure(String)
}

@MainActor
final class CaptureEngine {
    private var selectionSession: RegionSelectionSession?
    /// Relative to the display's origin, so it still fits after the displays are rearranged.
    private var lastAreaByDisplay: [CGDirectDisplayID: CGRect] = [:]

    /// Gives an open selection the keyboard. Returns false when none is open.
    func focusOpenSelection() -> Bool {
        guard let selectionSession else { return false }
        selectionSession.takeKeyboard()
        return true
    }

    /// The remembered area Capture Previous Area reuses: the one for the display under the pointer.
    func previousArea(settings: AppSettings) -> (rect: CGRect, displayID: CGDirectDisplayID)? {
        guard settings.capture.rememberLastArea,
              let displayID = displayIDForCurrentPointer() ?? lastAreaByDisplay.keys.first,
              let area = lastAreaByDisplay[displayID],
              let displayFrame = Self.displayFrame(of: displayID),
              let rect = CaptureGeometry.globalRect(ofArea: area, inDisplayFrame: displayFrame) else {
            return nil
        }
        return (rect, displayID)
    }

    func capture(_ request: CaptureRequest, settings: AppSettings) async -> CaptureResult {
        let signposter = Log.performance
        let state = signposter.beginInterval("Capture")
        defer { signposter.endInterval("Capture", state) }

        guard CGPreflightScreenCaptureAccess() else {
            Log.permissions.info("Capture blocked because Screen Recording is not granted")
            return .permissionDenied
        }

        switch request {
        case .screenshot:
            return await interactiveCapture(initialMode: .area, settings: settings)
        case .window:
            return await interactiveCapture(initialMode: .window, settings: settings)
        case .fullScreen:
            guard let displayID = displayIDForCurrentPointer() ?? primaryDisplayID() else {
                return .failure("No display available for capture.")
            }
            return await captureDisplay(displayID: displayID)
        case .previousArea:
            guard let previous = previousArea(settings: settings) else {
                return .failure("No previous capture area is available yet.")
            }
            return await captureArea(previous.rect, displayID: previous.displayID, frozenFrame: nil)
        }
    }

    func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    private func interactiveCapture(initialMode: CaptureSelectionMode, settings: AppSettings) async -> CaptureResult {
        let selection = await withCheckedContinuation { continuation in
            let session = RegionSelectionSession(showMeasurements: settings.capture.showMagnifierAndDimensions)
            selectionSession = session
            session.begin(initialMode: initialMode) { [weak self] result in
                self?.selectionSession = nil
                continuation.resume(returning: result)
            }
        }

        switch selection {
        case let .area(rect, displayID, frozenFrame):
            if settings.capture.rememberLastArea, let displayID, let displayFrame = Self.displayFrame(of: displayID) {
                lastAreaByDisplay[displayID] = rect.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY)
            }
            return await captureArea(rect, displayID: displayID, frozenFrame: frozenFrame)
        case let .window(windowID):
            return await captureWindow(windowID: windowID)
        case let .display(displayID):
            return await captureDisplay(displayID: displayID)
        case .cancelled:
            return .cancelled
        }
    }

    private func captureArea(_ rect: CGRect, displayID: CGDirectDisplayID?, frozenFrame: CGImage?) async -> CaptureResult {
        let standardized = rect.standardized.integral
        guard standardized.width > 1, standardized.height > 1 else {
            return .cancelled
        }

        // Crop the exact frame the overlay showed during selection, instead of taking a fresh
        // capture after it closes: live content (video, tooltips, hover highlights) can change
        // between "selection finished" and "capture ran," so the two used to disagree.
        if let displayID, let frozenFrame,
           let image = await croppedImage(frozenFrame, globalRect: standardized, displayID: displayID) {
            return .captured(image, displayID: displayID, rect: standardized)
        }

        if let displayID,
           let image = try? await captureAreaOnDisplay(standardized, displayID: displayID) {
            return .captured(image, displayID: displayID, rect: standardized)
        }

        let topLeftRect = flippedGlobalRect(standardized)
        if let data = try? await LegacyScreenshotCapture.capture(arguments: [
            "-R",
            [
                Int(topLeftRect.origin.x.rounded(.down)),
                Int(topLeftRect.origin.y.rounded(.down)),
                Int(topLeftRect.width.rounded(.up)),
                Int(topLeftRect.height.rounded(.up))
            ].map(String.init).joined(separator: ","),
            "-x"
        ]) {
            return .success(data: data, displayID: displayID, rect: standardized)
        }

        return .failure("Unable to capture the selected area.")
    }

    private func captureWindow(windowID: CGWindowID) async -> CaptureResult {
        do {
            let content = try await SCShareableContent.current
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                return .failure("The selected window is no longer available.")
            }

            let filter = SCContentFilter(desktopIndependentWindow: window)
            let frame = flippedGlobalRect(window.frame)
            let configuration = SCStreamConfiguration()
            configuration.width = max(1, Int(frame.width * pointPixelScale(for: frame).rounded()))
            configuration.height = max(1, Int(frame.height * pointPixelScale(for: frame).rounded()))
            configuration.scalesToFit = false
            configuration.showsCursor = false

            let image = try await Self.captureImage(filter: filter, configuration: configuration, pointSize: frame.size)
            return .captured(image, displayID: displayID(containing: frame.mid), rect: frame)
        } catch {
            Log.capture.error("Window capture failed – \(error.localizedDescription)")
            return .failure("Unable to capture the selected window.")
        }
    }

    private func captureDisplay(displayID: CGDirectDisplayID) async -> CaptureResult {
        do {
            let content = try await SCShareableContent.current
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                return .failure("The selected display is no longer available.")
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            if #available(macOS 14.2, *) {
                filter.includeMenuBar = true
            }

            let configuration = SCStreamConfiguration()
            let scale = Self.pixelScale(of: displayID)
            configuration.width = max(1, Int(CGFloat(display.width) * scale))
            configuration.height = max(1, Int(CGFloat(display.height) * scale))
            configuration.scalesToFit = false
            configuration.showsCursor = false

            let image = try await Self.captureImage(filter: filter, configuration: configuration, pointSize: display.frame.size)
            return .captured(image, displayID: displayID, rect: flippedGlobalRect(display.frame))
        } catch {
            Log.capture.error("Display capture failed – \(error.localizedDescription)")
            return .failure("Unable to capture the current display.")
        }
    }

    private func captureAreaOnDisplay(_ rect: CGRect, displayID: CGDirectDisplayID) async throws -> CapturedImage {
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CocoaError(.fileNoSuchFile)
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        if #available(macOS 14.2, *) {
            filter.includeMenuBar = true
        }

        // SCDisplay.frame and sourceRect use top-left global coordinates; the selection is bottom-left.
        let displayFrame = display.frame
        let topLeftRect = flippedGlobalRect(rect)
        let sourceRect = CGRect(
            x: topLeftRect.minX - displayFrame.minX,
            y: topLeftRect.minY - displayFrame.minY,
            width: rect.width,
            height: rect.height
        )

        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(rect.width * pointPixelScale(for: rect).rounded()))
        configuration.height = max(1, Int(rect.height * pointPixelScale(for: rect).rounded()))
        configuration.sourceRect = sourceRect
        configuration.scalesToFit = false
        configuration.showsCursor = false

        return try await Self.captureImage(filter: filter, configuration: configuration, pointSize: rect.size)
    }

    private func pointPixelScale(for rect: CGRect) -> CGFloat {
        guard let displayID = displayID(containing: rect.mid) else { return 2 }
        return Self.pixelScale(of: displayID)
    }

    /// Backing pixels per point. `CGDisplayPixelsWide` can't be used for this: in a HiDPI (Retina) mode it returns
    /// the width in points, which made every Retina capture 1×.
    private static func pixelScale(of displayID: CGDirectDisplayID) -> CGFloat {
        guard let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0 else { return 2 }
        return max(1, CGFloat(mode.pixelWidth) / CGFloat(mode.width))
    }

    /// Crops `globalRect` (Cocoa bottom-left points, as produced by the selection) out of a
    /// display's frozen frame. `nil` on any failure, so the caller can fall back to a fresh capture.
    private func croppedImage(_ frame: CGImage, globalRect: CGRect, displayID: CGDirectDisplayID) async -> CapturedImage? {
        guard let displayFrame = Self.displayFrame(of: displayID) else { return nil }

        let pixelRect = CaptureGeometry.pixelRect(of: globalRect, inDisplayFrame: displayFrame, imageWidth: frame.width)
        guard let cropped = frame.cropping(to: pixelRect) else { return nil }
        let scale = CGFloat(frame.width) / max(displayFrame.width, 1)
        let pointSize = CGSize(width: CGFloat(cropped.width) / scale, height: CGFloat(cropped.height) / scale)
        return await CapturedImage(copying: cropped, pointSize: pointSize)
    }

    private static func displayFrame(of displayID: CGDirectDisplayID) -> CGRect? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }?.frame
    }

    private func displayID(containing point: CGPoint) -> CGDirectDisplayID? {
        displayIDForCurrentPointer(point: point)
    }

    private func displayIDForCurrentPointer(point: CGPoint = NSEvent.mouseLocation) -> CGDirectDisplayID? {
        for screen in NSScreen.screens where screen.frame.contains(point) {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return CGDirectDisplayID(number.uint32Value)
            }
        }
        return nil
    }

    private func primaryDisplayID() -> CGDirectDisplayID? {
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    private static func captureImage(
        filter: SCContentFilter,
        configuration: SCStreamConfiguration,
        pointSize: CGSize
    ) async throws -> CapturedImage {
        let image: CGImage = try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let image else {
                    continuation.resume(throwing: CocoaError(.fileReadUnknown))
                    return
                }
                continuation.resume(returning: image)
            }
        }
        return await CapturedImage(copying: image, pointSize: pointSize)
    }

}

enum CaptureGeometry {
    /// Where `globalRect` (AppKit bottom-left points) lies in a top-down image of the display at `displayFrame`.
    /// The scale comes from the image itself, so a Retina display's 2× frame is cropped in pixels, not points.
    static func pixelRect(of globalRect: CGRect, inDisplayFrame displayFrame: CGRect, imageWidth: Int) -> CGRect {
        let scale = CGFloat(imageWidth) / max(displayFrame.width, 1)
        return CGRect(
            x: ((globalRect.minX - displayFrame.minX) * scale).rounded(),
            y: ((displayFrame.maxY - globalRect.maxY) * scale).rounded(),
            width: (globalRect.width * scale).rounded(),
            height: (globalRect.height * scale).rounded()
        )
    }

    /// The part of a display-relative `area` that lies on the display now at `displayFrame`; nil when none does.
    static func globalRect(ofArea area: CGRect, inDisplayFrame displayFrame: CGRect) -> CGRect? {
        let rect = area.offsetBy(dx: displayFrame.minX, dy: displayFrame.minY).intersection(displayFrame)
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    /// Converts between bottom-left and top-left global coordinates; its own inverse.
    static func flipped(_ rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Converts between AppKit's bottom-left and Core Graphics' top-left global screen coordinates.
/// Both are anchored to the primary display, so the conversion is its own inverse.
private func flippedGlobalRect(_ rect: CGRect) -> CGRect {
    CaptureGeometry.flipped(rect, primaryDisplayHeight: NSScreen.screens.first?.frame.height ?? 0)
}

struct AreaSelectionModifiers: OptionSet, Hashable {
    let rawValue: UInt8

    static let space = AreaSelectionModifiers(rawValue: 1 << 0)
    static let shift = AreaSelectionModifiers(rawValue: 1 << 1)
    static let option = AreaSelectionModifiers(rawValue: 1 << 2)

    static func from(eventFlags: NSEvent.ModifierFlags, spaceHeld: Bool = false) -> AreaSelectionModifiers {
        var result: AreaSelectionModifiers = []
        if spaceHeld { result.insert(.space) }
        if eventFlags.contains(.shift) { result.insert(.shift) }
        if eventFlags.contains(.option) { result.insert(.option) }
        return result
    }
}

struct AreaSelectionDragState: Equatable {
    let bounds: CGRect
    private(set) var anchor: CGPoint
    private(set) var pointer: CGPoint
    private(set) var modifiers: AreaSelectionModifiers
    private(set) var rect: CGRect

    private var dragSignX: CGFloat = 1
    private var dragSignY: CGFloat = 1
    private var moveOriginRect: CGRect?
    private var moveOriginPointer: CGPoint?

    init(start: CGPoint, bounds: CGRect, modifiers: AreaSelectionModifiers = []) {
        let normalizedBounds = bounds.standardized
        self.bounds = normalizedBounds
        let clampedStart = Self.clamp(start, to: normalizedBounds)
        self.anchor = clampedStart
        self.pointer = clampedStart
        self.modifiers = modifiers
        self.rect = CGRect(origin: clampedStart, size: .zero)
        if modifiers.contains(.space) {
            self.moveOriginRect = self.rect
            self.moveOriginPointer = clampedStart
        }
    }

    var selectionRect: CGRect? {
        rect.width > 1 && rect.height > 1 ? rect : nil
    }

    mutating func updatePointer(_ rawPoint: CGPoint) {
        if modifiers.contains(.space) {
            pointer = rawPoint
            updateMovedRect()
            return
        }

        pointer = Self.clamp(rawPoint, to: bounds)
        updateDragSigns()
        rect = computeResizedRect()
    }

    mutating func setModifiers(_ newModifiers: AreaSelectionModifiers) {
        guard newModifiers != modifiers else { return }
        let wasSpace = modifiers.contains(.space)
        let isSpace = newModifiers.contains(.space)
        let wasOption = modifiers.contains(.option)
        let isOption = newModifiers.contains(.option)
        modifiers = newModifiers

        if !wasSpace && isSpace {
            moveOriginRect = rect
            moveOriginPointer = pointer
            return
        }

        if wasSpace && !isSpace {
            moveOriginRect = nil
            moveOriginPointer = nil
            pointer = Self.clamp(pointer, to: bounds)
            reanchorFromCurrentRect(centered: isOption)
            return
        }

        if isSpace {
            return
        }

        if wasOption != isOption {
            reanchorFromCurrentRect(centered: isOption)
            if !modifiers.contains(.shift) {
                return
            }
        }

        rect = computeResizedRect()
    }

    private mutating func updateMovedRect() {
        guard let originRect = moveOriginRect, let originPointer = moveOriginPointer else { return }
        let dx = pointer.x - originPointer.x
        let dy = pointer.y - originPointer.y
        let maxOriginX = max(bounds.minX, bounds.maxX - originRect.width)
        let maxOriginY = max(bounds.minY, bounds.maxY - originRect.height)
        let clampedX = min(max(originRect.origin.x + dx, bounds.minX), maxOriginX)
        let clampedY = min(max(originRect.origin.y + dy, bounds.minY), maxOriginY)
        rect = CGRect(x: clampedX, y: clampedY, width: originRect.width, height: originRect.height)
    }

    private mutating func reanchorFromCurrentRect(centered: Bool) {
        if centered {
            anchor = CGPoint(x: rect.midX, y: rect.midY)
        } else {
            anchor = CGPoint(
                x: dragSignX >= 0 ? rect.minX : rect.maxX,
                y: dragSignY >= 0 ? rect.minY : rect.maxY
            )
        }
    }

    private mutating func updateDragSigns() {
        let dx = pointer.x - anchor.x
        let dy = pointer.y - anchor.y
        if dx != 0 { dragSignX = dx > 0 ? 1 : -1 }
        if dy != 0 { dragSignY = dy > 0 ? 1 : -1 }
    }

    private func computeResizedRect() -> CGRect {
        let dx = pointer.x - anchor.x
        let dy = pointer.y - anchor.y

        if modifiers.contains(.option) {
            let maxHalfX = max(0, min(anchor.x - bounds.minX, bounds.maxX - anchor.x))
            let maxHalfY = max(0, min(anchor.y - bounds.minY, bounds.maxY - anchor.y))
            if modifiers.contains(.shift) {
                let halfSide = min(max(abs(dx), abs(dy)), min(maxHalfX, maxHalfY))
                return CGRect(
                    x: anchor.x - halfSide,
                    y: anchor.y - halfSide,
                    width: halfSide * 2,
                    height: halfSide * 2
                )
            }
            let halfWidth = min(abs(dx), maxHalfX)
            let halfHeight = min(abs(dy), maxHalfY)
            return CGRect(
                x: anchor.x - halfWidth,
                y: anchor.y - halfHeight,
                width: halfWidth * 2,
                height: halfHeight * 2
            )
        }

        if modifiers.contains(.shift) {
            let signX = Self.resolvedAxisSign(
                delta: dx,
                preferred: dragSignX,
                availablePositive: bounds.maxX - anchor.x,
                availableNegative: anchor.x - bounds.minX
            )
            let signY = Self.resolvedAxisSign(
                delta: dy,
                preferred: dragSignY,
                availablePositive: bounds.maxY - anchor.y,
                availableNegative: anchor.y - bounds.minY
            )
            let maxX = max(0, signX > 0 ? bounds.maxX - anchor.x : anchor.x - bounds.minX)
            let maxY = max(0, signY > 0 ? bounds.maxY - anchor.y : anchor.y - bounds.minY)
            let side = min(max(abs(dx), abs(dy)), min(maxX, maxY))
            let endX = anchor.x + signX * side
            let endY = anchor.y + signY * side
            return CGRect(
                x: min(anchor.x, endX),
                y: min(anchor.y, endY),
                width: side,
                height: side
            )
        }

        return CGRect(
            x: min(anchor.x, pointer.x),
            y: min(anchor.y, pointer.y),
            width: abs(dx),
            height: abs(dy)
        )
    }

    private static func resolvedAxisSign(
        delta: CGFloat,
        preferred: CGFloat,
        availablePositive: CGFloat,
        availableNegative: CGFloat
    ) -> CGFloat {
        if delta != 0 { return delta > 0 ? 1 : -1 }
        if preferred > 0 {
            return availablePositive > 0 ? 1 : (availableNegative > 0 ? -1 : 1)
        }
        return availableNegative > 0 ? -1 : (availablePositive > 0 ? 1 : -1)
    }

    private static func clamp(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }
}

enum CaptureSelectionMode: Equatable {
    case area
    case window
}

struct CaptureMagnifierSample: Equatable {
    let pixelCropRect: CGRect
    let destinationRect: CGRect
}

enum CaptureMagnifierMath {
    static let samplePointSize: CGFloat = 16
    static let canvasSize = CGSize(width: 128, height: 128)
    static let footerHeight: CGFloat = 28
    static let padding: CGFloat = 4
    static let loupeSize = CGSize(
        width: canvasSize.width + padding * 2,
        height: canvasSize.height + footerHeight + padding * 2
    )
    static let cursorOffset: CGFloat = 20
    static let edgeInset: CGFloat = 12

    static func shouldShow(
        showMagnifierAndDimensions: Bool,
        mode: CaptureSelectionMode,
        isPointerInDisplay: Bool
    ) -> Bool {
        showMagnifierAndDimensions && mode == .area && isPointerInDisplay
    }

    static func sample(
        cursorLocalPoint: CGPoint,
        displaySize: CGSize,
        imageSize: CGSize,
        canvasBounds: CGRect = CGRect(origin: .zero, size: canvasSize),
        samplePointSize: CGFloat = samplePointSize
    ) -> CaptureMagnifierSample? {
        guard displaySize.width > 0, displaySize.height > 0,
              imageSize.width > 0, imageSize.height > 0,
              samplePointSize > 0 else {
            return nil
        }

        let scaleX = imageSize.width / displaySize.width
        let scaleY = imageSize.height / displaySize.height
        let clampedX = min(max(cursorLocalPoint.x, 0), displaySize.width)
        let clampedY = min(max(cursorLocalPoint.y, 0), displaySize.height)

        // CGImage uses top-left origin while AppKit view coordinates use bottom-left.
        let pixelX = clampedX * scaleX
        let pixelY = (displaySize.height - clampedY) * scaleY
        let cropWidth = max(1, (samplePointSize * scaleX).rounded())
        let cropHeight = max(1, (samplePointSize * scaleY).rounded())

        let rawRect = CGRect(
            x: (pixelX - cropWidth / 2).rounded(),
            y: (pixelY - cropHeight / 2).rounded(),
            width: cropWidth,
            height: cropHeight
        )
        let clampedRect = rawRect.intersection(CGRect(origin: .zero, size: imageSize))
        guard !clampedRect.isNull, clampedRect.width > 0, clampedRect.height > 0 else {
            return nil
        }

        let xFraction = (clampedRect.minX - rawRect.minX) / rawRect.width
        let topFraction = (clampedRect.minY - rawRect.minY) / rawRect.height
        let widthFraction = clampedRect.width / rawRect.width
        let heightFraction = clampedRect.height / rawRect.height
        let bottomFraction = 1 - topFraction - heightFraction

        let destinationRect = CGRect(
            x: canvasBounds.minX + xFraction * canvasBounds.width,
            y: canvasBounds.minY + bottomFraction * canvasBounds.height,
            width: widthFraction * canvasBounds.width,
            height: heightFraction * canvasBounds.height
        )
        return CaptureMagnifierSample(pixelCropRect: clampedRect, destinationRect: destinationRect)
    }

    static func loupeFrame(
        for cursorPoint: CGPoint,
        in displayBounds: CGRect,
        loupeSize: CGSize = loupeSize,
        cursorOffset: CGFloat = cursorOffset,
        edgeInset: CGFloat = edgeInset
    ) -> CGRect {
        let minX = displayBounds.minX + edgeInset
        let maxX = max(minX, displayBounds.maxX - edgeInset - loupeSize.width)
        var originX = cursorPoint.x + cursorOffset
        if originX + loupeSize.width > displayBounds.maxX - edgeInset {
            originX = cursorPoint.x - cursorOffset - loupeSize.width
        }
        originX = min(max(originX, minX), maxX)

        let minY = displayBounds.minY + edgeInset
        let maxY = max(minY, displayBounds.maxY - edgeInset - loupeSize.height)
        var originY = cursorPoint.y - cursorOffset - loupeSize.height
        if originY < minY {
            originY = cursorPoint.y + cursorOffset
        }
        originY = min(max(originY, minY), maxY)

        return CGRect(origin: CGPoint(x: originX, y: originY), size: loupeSize)
    }

    static func readoutText(
        cursorLocalPoint: CGPoint,
        displaySize: CGSize,
        selectionSize: CGSize?
    ) -> String {
        if let selectionSize, selectionSize.width > 0, selectionSize.height > 0 {
            return "\(Int(selectionSize.width.rounded())) × \(Int(selectionSize.height.rounded()))"
        }
        let x = Int(min(max(cursorLocalPoint.x, 0), displaySize.width).rounded())
        let y = Int(min(max(displaySize.height - cursorLocalPoint.y, 0), displaySize.height).rounded())
        return "\(x), \(y)"
    }
}

@MainActor
final class CaptureMagnifierView: NSView {
    static let canvasRect = CGRect(
        x: CaptureMagnifierMath.padding,
        y: CaptureMagnifierMath.padding + CaptureMagnifierMath.footerHeight,
        width: CaptureMagnifierMath.canvasSize.width,
        height: CaptureMagnifierMath.canvasSize.height
    )

    private(set) var croppedImage: CGImage?
    private(set) var destinationRect: CGRect = .zero
    private(set) var readoutText = ""
    private(set) var pixelScale: CGFloat = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -4)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        croppedImage: CGImage?,
        destinationRect: CGRect,
        readoutText: String,
        pixelScale: CGFloat
    ) {
        self.croppedImage = croppedImage
        self.destinationRect = destinationRect
        self.readoutText = readoutText
        self.pixelScale = max(1, pixelScale)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let containerPath = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        NSColor.black.withAlphaComponent(0.84).setFill()
        containerPath.fill()

        let canvasRect = Self.canvasRect
        let canvasPath = NSBezierPath(roundedRect: canvasRect, xRadius: 8, yRadius: 8)

        NSGraphicsContext.saveGraphicsState()
        canvasPath.addClip()

        NSColor.black.withAlphaComponent(0.94).setFill()
        canvasRect.fill()

        if let croppedImage, let cgContext = NSGraphicsContext.current?.cgContext {
            cgContext.interpolationQuality = .none
            cgContext.draw(croppedImage, in: destinationRect)
        }

        drawReticle(in: canvasRect)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.16).setStroke()
        canvasPath.lineWidth = 1
        canvasPath.stroke()

        drawReadout()

        NSColor.white.withAlphaComponent(0.24).setStroke()
        containerPath.lineWidth = 1
        containerPath.stroke()
    }

    private func drawReticle(in canvasRect: CGRect) {
        let midX = canvasRect.midX
        let midY = canvasRect.midY

        let lines = NSBezierPath()
        lines.move(to: CGPoint(x: canvasRect.minX, y: midY))
        lines.line(to: CGPoint(x: canvasRect.maxX, y: midY))
        lines.move(to: CGPoint(x: midX, y: canvasRect.minY))
        lines.line(to: CGPoint(x: midX, y: canvasRect.maxY))
        NSColor.white.withAlphaComponent(0.32).setStroke()
        lines.lineWidth = 1
        lines.stroke()

        let pixelBoxSide = max(4, canvasRect.width / (CaptureMagnifierMath.samplePointSize * pixelScale))
        let centerRect = CGRect(
            x: midX - pixelBoxSide / 2,
            y: midY - pixelBoxSide / 2,
            width: pixelBoxSide,
            height: pixelBoxSide
        )
        NSColor.black.withAlphaComponent(0.75).setStroke()
        let outerBox = NSBezierPath(rect: centerRect.insetBy(dx: -1, dy: -1))
        outerBox.lineWidth = 1
        outerBox.stroke()

        NSColor.white.withAlphaComponent(0.95).setStroke()
        let innerBox = NSBezierPath(rect: centerRect)
        innerBox.lineWidth = 1
        innerBox.stroke()
    }

    private func drawReadout() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes = CaptureOverlayFonts.attributes(font: CaptureOverlayFonts.readout, [
            .foregroundColor: NSColor.white.withAlphaComponent(0.95),
            .paragraphStyle: paragraph
        ])
        let text = NSAttributedString(string: readoutText, attributes: attributes)
        let textSize = text.size()
        let footerRect = CGRect(
            x: CaptureMagnifierMath.padding,
            y: CaptureMagnifierMath.padding + (CaptureMagnifierMath.footerHeight - textSize.height) / 2,
            width: CaptureMagnifierMath.canvasSize.width,
            height: textSize.height
        )
        text.draw(in: footerRect)
    }
}

/// The overlay redraws on every pointer move, so its fonts are looked up once. AppKit marks these lookups nonnull,
/// yet one returned nil mid-drag, and a nil font in the attributes makes CoreText throw inside
/// `NSAttributedString.size()`. A failed lookup is left out of the attributes, so the text uses the default font.
private enum CaptureOverlayFonts {
    static let readout = checked(NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold))
    static let title = checked(NSFont.systemFont(ofSize: 13, weight: .semibold))
    static let subtitle = checked(NSFont.systemFont(ofSize: 11, weight: .medium))
    static let measurement = checked(NSFont.monospacedSystemFont(ofSize: 11, weight: .medium))

    static func attributes(
        font: NSFont?,
        _ attributes: [NSAttributedString.Key: Any]
    ) -> [NSAttributedString.Key: Any] {
        var attributes = attributes
        if let font {
            attributes[.font] = font
        }
        return attributes
    }

    /// Swift trusts the nonnull annotation and drops `font == nil`, so this tests the pointer itself.
    private static func checked(_ font: NSFont) -> NSFont? {
        unsafeBitCast(font, to: UnsafeRawPointer?.self) == nil ? nil : font
    }
}

private enum SelectionResult {
    case area(CGRect, CGDirectDisplayID?, CGImage?)
    case window(CGWindowID)
    case display(CGDirectDisplayID)
    case cancelled
}

@MainActor
private final class RegionSelectionSession: NSObject {
    private var windows: [NSWindow] = []
    private var overlays: [SelectionOverlayView] = []
    private var eventMonitors: [Any] = []
    private var activationObserver: NSObjectProtocol?
    private let showMeasurements: Bool

    private var dragState: AreaSelectionDragState?
    private var isSpaceHeld = false
    private var mode: CaptureSelectionMode = .area
    private var completion: ((SelectionResult) -> Void)?
    /// The frame each display's overlay froze on at `begin()`, so a finished area selection can be
    /// cropped from exactly what was shown throughout the drag instead of a fresh capture taken
    /// after the overlay windows are already gone.
    private var frozenFrames: [CGDirectDisplayID: CGImage] = [:]

    init(showMeasurements: Bool) {
        self.showMeasurements = showMeasurements
    }

    func begin(initialMode: CaptureSelectionMode, completion: @escaping (SelectionResult) -> Void) {
        self.mode = initialMode
        self.completion = completion

        NSApp.activate(ignoringOtherApps: true)
        createOverlayWindows()
        startEventTracking()
        updateHoverState()
        // Activation can land a moment after the windows are ordered in; make the first overlay key once it has,
        // so the first Esc or Space reaches this session (#116).
        DispatchQueue.main.async { [weak self] in
            self?.takeKeyboard()
        }
        // The system's screen-access prompt hands the keyboard to the previous app when it closes. The prompt itself
        // isn't a regular app, so it keeps the keyboard while it is open.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let app, app != .current, app.activationPolicy == .regular else { return }
            // That app takes the keyboard just after this is posted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.takeKeyboard() }
        }
    }

    /// macOS may refuse to activate Edison over another app; the overlay is a non-activating panel, so it can become
    /// key anyway.
    func takeKeyboard() {
        guard let first = windows.first else { return }
        NSApp.activate(ignoringOtherApps: true)
        first.makeKeyAndOrderFront(nil)
    }

    deinit {
        // W5.4 safety net: if the session is deallocated without finish(with:) having
        // been called (e.g. the parent CaptureEngine is torn down mid-session), remove
        // all event monitors so they do not outlive this object.
        // NSEvent.removeMonitor(_:) is safe to call from any thread.
        eventMonitors.forEach { NSEvent.removeMonitor($0) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    private func createOverlayWindows() {
        for screen in NSScreen.screens {
            let window = CaptureOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            // With an explicit screen, the initializer offsets contentRect by that screen's origin,
            // which pushes overlays for non-primary displays off-screen. Set the global frame directly.
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.hidesOnDeactivate = false
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.animationBehavior = .none
            window.ignoresMouseEvents = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let frozen = displaySnapshot(for: screen)
            if let frozen {
                frozenFrames[frozen.displayID] = frozen.image
            }

            let overlay = SelectionOverlayView(frame: window.contentView?.bounds ?? .zero)
            overlay.autoresizingMask = [.width, .height]
            overlay.snapshot = frozen.map { NSImage(cgImage: $0.image, size: screen.frame.size) }
            overlay.frozenCGImage = frozen?.image
            overlay.showMeasurements = showMeasurements
            overlay.mode = mode
            window.contentView = overlay
            window.makeKeyAndOrderFront(nil)

            windows.append(window)
            overlays.append(overlay)
        }
    }

    // MARK: - Event monitor ownership (W5.4 audit)
    //
    // NSEvent.addLocalMonitorForEvents and addGlobalMonitorForEvents return opaque
    // Any? tokens that AppKit uses to identify the installed handler. Each token MUST
    // be passed to NSEvent.removeMonitor(_:) exactly once to deinstall the handler and
    // release the closure. Failing to remove a monitor leaks the closure and keeps
    // anything captured by it alive.
    //
    // Teardown paths — removeMonitor is called in finish(with:), which is reached via:
    //   • leftMouseUp (area selection complete)
    //   • leftMouseDown in window mode (window selection complete)
    //   • keyDown Escape (user cancelled)
    //   • keyDown Space / F (mode switch / display capture)
    //   • deinit safety net (session deallocated without finish — defensive only)
    //
    // Both closures capture [weak self], so they do not extend the session's lifetime
    // and are safe if called after the session is gone.
    private func startEventTracking() {
        let localMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .keyDown,
            .keyUp,
            .flagsChanged,
            .mouseMoved
        ]
        if let local = NSEvent.addLocalMonitorForEvents(matching: localMask, handler: { [weak self] event in
            guard let self else { return event }
            return handle(event)
        }) {
            eventMonitors.append(local)
        }

        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateHoverState()
            }
        }) {
            eventMonitors.append(global)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            if mode == .window {
                finish(with: currentWindowSelection() ?? .cancelled)
                return nil
            }
            let location = NSEvent.mouseLocation
            let bounds = displayRect(containing: location) ?? CGRect(origin: .zero, size: CGSize(width: 100_000, height: 100_000))
            let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: isSpaceHeld)
            dragState = AreaSelectionDragState(start: location, bounds: bounds, modifiers: modifiers)
            updateSelectionRect()
            updatePointerLocation(location, preferDisplayContaining: location)
            return nil

        case .leftMouseDragged:
            guard mode == .area else { return nil }
            let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: isSpaceHeld)
            dragState?.setModifiers(modifiers)
            dragState?.updatePointer(NSEvent.mouseLocation)
            updateSelectionRect()
            updatePointerLocation(dragState?.pointer ?? NSEvent.mouseLocation, preferDisplayContaining: dragState?.anchor)
            return nil

        case .leftMouseUp:
            guard mode == .area else { return nil }
            let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: isSpaceHeld)
            dragState?.setModifiers(modifiers)
            dragState?.updatePointer(NSEvent.mouseLocation)
            let rect = dragState?.selectionRect
            isSpaceHeld = false
            let resultDisplayID = displayID(containing: rect?.mid)
            finish(with: .area(rect ?? .zero, resultDisplayID, resultDisplayID.flatMap { frozenFrames[$0] }))
            return nil

        case .mouseMoved:
            updateHoverState()
            return nil

        case .flagsChanged:
            guard mode == .area, dragState != nil else { return event }
            let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: isSpaceHeld)
            dragState?.setModifiers(modifiers)
            updateSelectionRect()
            return nil

        case .keyDown:
            switch event.keyCode {
            case 53:
                finish(with: .cancelled)
            case 49:
                if mode == .area, dragState != nil {
                    if !event.isARepeat {
                        isSpaceHeld = true
                        let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: true)
                        dragState?.setModifiers(modifiers)
                        updateSelectionRect()
                    }
                } else {
                    mode = mode == .area ? .window : .area
                    dragState = nil
                    isSpaceHeld = false
                    updateSelectionRect()
                    updateHoverState()
                }
            case 3:
                if let displayID = displayID(containing: NSEvent.mouseLocation) {
                    finish(with: .display(displayID))
                }
            default:
                return event
            }
            return nil

        case .keyUp:
            guard event.keyCode == 49, isSpaceHeld else { return event }
            isSpaceHeld = false
            let modifiers = AreaSelectionModifiers.from(eventFlags: event.modifierFlags, spaceHeld: false)
            dragState?.setModifiers(modifiers)
            updateSelectionRect()
            return nil

        default:
            return event
        }
    }

    private func updateSelectionRect() {
        let rect = dragState?.selectionRect
        overlays.forEach {
            $0.selectionRect = rect
            $0.mode = mode
        }
    }

    private func updateHoverState() {
        let mouseLocation = NSEvent.mouseLocation
        // CGWindowListCopyWindowInfo scans every on-screen window, so only call it in window
        // mode, where the result is actually shown — area mode discarded it every move anyway.
        let windowRect = mode == .window ? currentWindowRect(at: mouseLocation) : nil
        let displayRect = displayRect(containing: mouseLocation)
        overlays.forEach {
            $0.highlightedWindowRect = windowRect
            $0.highlightedDisplayRect = displayRect
            $0.mode = mode
        }
        updatePointerLocation(mouseLocation)
        // Set on every move: macOS resets the cursor as it crosses windows and displays.
        (mode == .area ? NSCursor.crosshair : NSCursor.arrow).set()
    }

    private func updatePointerLocation(_ point: CGPoint, preferDisplayContaining anchor: CGPoint? = nil) {
        let matchPoint = anchor ?? point
        let activeOverlay = overlays.first { overlay in
            overlay.window?.frame.contains(matchPoint) == true
        }
        for overlay in overlays {
            overlay.pointerGlobalPoint = (overlay === activeOverlay) ? point : nil
        }
    }

    private func currentWindowSelection() -> SelectionResult? {
        guard let windowInfo = currentWindowInfo(at: NSEvent.mouseLocation) else { return nil }
        return .window(windowInfo.windowID)
    }

    private func currentWindowRect(at point: CGPoint) -> CGRect? {
        currentWindowInfo(at: point)?.frame
    }

    private func currentWindowInfo(at point: CGPoint) -> WindowSelectionInfo? {
        let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in infoList {
            guard
                let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                ownerPID != ProcessInfo.processInfo.processIdentifier,
                let windowNumber = info[kCGWindowNumber as String] as? UInt32,
                let layer = info[kCGWindowLayer as String] as? Int,
                layer == 0
            else {
                continue
            }

            let rect = flippedGlobalRect(CGRect(
                x: bounds["X"] ?? 0,
                y: bounds["Y"] ?? 0,
                width: bounds["Width"] ?? 0,
                height: bounds["Height"] ?? 0
            ))
            guard rect.contains(point), rect.width > 10, rect.height > 10 else { continue }
            return WindowSelectionInfo(windowID: CGWindowID(windowNumber), frame: rect)
        }
        return nil
    }

    private func displayRect(containing point: CGPoint) -> CGRect? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })?.frame
    }

    private func displayID(containing point: CGPoint?) -> CGDirectDisplayID? {
        guard let point else { return nil }
        for screen in NSScreen.screens where screen.frame.contains(point) {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return CGDirectDisplayID(number.uint32Value)
            }
        }
        return nil
    }

    private func displaySnapshot(for screen: NSScreen) -> (displayID: CGDirectDisplayID, image: CGImage)? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let image = CGDisplayCreateImage(displayID) else { return nil }
        return (displayID, image)
    }

    private func finish(with result: SelectionResult) {
        eventMonitors.forEach { NSEvent.removeMonitor($0) }
        eventMonitors.removeAll()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil

        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        overlays.removeAll()
        NSCursor.arrow.set()

        completion?(result)
        completion = nil
    }
}

private struct WindowSelectionInfo {
    var windowID: CGWindowID
    var frame: CGRect
}

private final class SelectionOverlayView: NSView {
    var snapshot: NSImage? { didSet { needsDisplay = true } }
    var frozenCGImage: CGImage? { didSet { updateMagnifier() } }
    // Every move posts new values to every display's overlay (see updateHoverState), so without
    // an equality guard each one re-blits its full-screen snapshot and redraws its dim/chrome on
    // every mouse pixel moved — including displays the pointer isn't even on.
    var selectionRect: CGRect? {
        didSet {
            if oldValue != selectionRect {
                needsDisplay = true
                updateMagnifier()
            }
        }
    }
    var highlightedWindowRect: CGRect? { didSet { if oldValue != highlightedWindowRect { needsDisplay = true } } }
    var highlightedDisplayRect: CGRect? { didSet { if oldValue != highlightedDisplayRect { needsDisplay = true } } }
    var showMeasurements = true {
        didSet {
            if oldValue != showMeasurements {
                needsDisplay = true
                updateMagnifier()
            }
        }
    }
    var mode: CaptureSelectionMode = .area {
        didSet {
            if oldValue != mode {
                needsDisplay = true
                updateMagnifier()
            }
        }
    }
    var pointerGlobalPoint: CGPoint? {
        didSet {
            if oldValue != pointerGlobalPoint {
                updateMagnifier()
            }
        }
    }

    private let magnifierView = CaptureMagnifierView(frame: CGRect(origin: .zero, size: CaptureMagnifierMath.loupeSize))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        magnifierView.isHidden = true
        addSubview(magnifierView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    private func updateMagnifier() {
        let shouldShow = CaptureMagnifierMath.shouldShow(
            showMagnifierAndDimensions: showMeasurements,
            mode: mode,
            isPointerInDisplay: pointerGlobalPoint != nil
        )
        guard shouldShow,
              let pointerGlobalPoint,
              let frozenCGImage,
              bounds.width > 0,
              bounds.height > 0 else {
            magnifierView.isHidden = true
            return
        }

        let windowPoint = window?.convertPoint(fromScreen: pointerGlobalPoint) ?? pointerGlobalPoint
        let localPoint = convert(windowPoint, from: nil)
        let imageSize = CGSize(width: frozenCGImage.width, height: frozenCGImage.height)
        guard let sample = CaptureMagnifierMath.sample(
            cursorLocalPoint: localPoint,
            displaySize: bounds.size,
            imageSize: imageSize,
            canvasBounds: CaptureMagnifierView.canvasRect
        ) else {
            magnifierView.isHidden = true
            return
        }

        let cropped = frozenCGImage.cropping(to: sample.pixelCropRect)
        let readout = CaptureMagnifierMath.readoutText(
            cursorLocalPoint: localPoint,
            displaySize: bounds.size,
            selectionSize: selectionRect?.size
        )
        let pixelScale = imageSize.width / max(bounds.width, 1)
        magnifierView.update(
            croppedImage: cropped,
            destinationRect: sample.destinationRect,
            readoutText: readout,
            pixelScale: pixelScale
        )
        magnifierView.frame = CaptureMagnifierMath.loupeFrame(for: localPoint, in: bounds)
        magnifierView.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Draw the CGImage straight into the context. NSImage.draw(in:) snaps the destination to integral
        // points, which lands a few backing pixels off on a scaled (@2x) secondary display and misaligns the
        // frozen frame with the live screen inside the selection cutout (GitHub #130).
        if let frozenCGImage, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.interpolationQuality = .high
            context.draw(frozenCGImage, in: bounds)
            context.restoreGState()
        } else if let snapshot {
            snapshot.draw(in: bounds)
        } else {
            NSColor.black.setFill()
            bounds.fill()
        }

        NSColor.black.withAlphaComponent(0.28).setFill()
        dirtyRect.fill()

        if let highlightedDisplayRect {
            let local = convertGlobalRectToLocal(highlightedDisplayRect)
            NSColor.white.withAlphaComponent(0.08).setFill()
            local.fill()
        }

        if mode == .window, let highlightedWindowRect {
            let local = convertGlobalRectToLocal(highlightedWindowRect)
            NSColor.clear.setFill()
            local.fill(using: .copy)
            NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
            let path = NSBezierPath(roundedRect: local, xRadius: 10, yRadius: 10)
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        if let selectionRect {
            let local = convertGlobalRectToLocal(selectionRect)
            NSColor.clear.setFill()
            local.fill(using: .copy)

            NSColor.white.withAlphaComponent(0.92).setStroke()
            let path = NSBezierPath(rect: local)
            path.lineWidth = 2
            path.stroke()

            if showMeasurements {
                drawMeasurementBadge(for: local, globalRect: selectionRect)
            }
        }

        drawInstructions()
    }

    private func drawInstructions() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        let attributes = CaptureOverlayFonts.attributes(font: CaptureOverlayFonts.title, [
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
            .shadow: shadow
        ])
        let subtitleAttributes = CaptureOverlayFonts.attributes(font: CaptureOverlayFonts.subtitle, [
            .foregroundColor: NSColor.white.withAlphaComponent(0.85),
            .paragraphStyle: paragraph,
            .shadow: shadow
        ])

        let title = mode == .area ? "Drag to capture an area" : "Click a window to capture it"
        let subtitle: String
        if mode == .area && selectionRect != nil {
            subtitle = "Hold Space to move, Shift for square, Option from center · Esc cancels"
        } else {
            subtitle = "Space switches area/window, F captures the current display, Esc cancels"
        }
        NSAttributedString(string: title, attributes: attributes)
            .draw(in: CGRect(x: 24, y: bounds.height - 54, width: bounds.width - 48, height: 20))
        NSAttributedString(string: subtitle, attributes: subtitleAttributes)
            .draw(in: CGRect(x: 24, y: bounds.height - 74, width: bounds.width - 48, height: 18))
    }

    private func drawMeasurementBadge(for localRect: CGRect, globalRect: CGRect) {
        let text = "\(Int(globalRect.width)) × \(Int(globalRect.height))"
        let attributes = CaptureOverlayFonts.attributes(font: CaptureOverlayFonts.measurement, [
            .foregroundColor: NSColor.white
        ])
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let badgeRect = CGRect(
            x: localRect.minX,
            y: max(localRect.maxY + 8, 16),
            width: size.width + 16,
            height: size.height + 10
        )
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 10, yRadius: 10).fill()
        string.draw(at: CGPoint(x: badgeRect.minX + 8, y: badgeRect.minY + 5))
    }

    private func convertGlobalRectToLocal(_ rect: CGRect) -> CGRect {
        let windowOrigin = window?.convertPoint(fromScreen: rect.origin) ?? rect.origin
        let localOrigin = convert(windowOrigin, from: nil)
        return CGRect(
            x: localOrigin.x,
            y: localOrigin.y,
            width: rect.width,
            height: rect.height
        )
    }
}

private enum LegacyScreenshotCapture {
    static func capture(arguments: [String]) async throws -> Data {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("edison-screenshot-\(UUID().uuidString).png")

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = arguments + [outputURL.path]
            process.terminationHandler = { process in
                defer { try? FileManager.default.removeItem(at: outputURL) }

                guard process.terminationStatus == 0 else {
                    continuation.resume(throwing: CocoaError(.userCancelled))
                    return
                }

                do {
                    let data = try Data(contentsOf: outputURL)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            do {
                try process.run()
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                continuation.resume(throwing: error)
            }
        }
    }
}

private extension CGRect {
    var mid: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}


/// A borderless window is never key unless it says so; the capture overlay has to be, or the first key press goes
/// to whichever app was in front (#116).
final class CaptureOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
