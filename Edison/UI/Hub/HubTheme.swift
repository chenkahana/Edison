import AppKit
import CoreText
import SwiftUI

enum HubTheme {
    enum Radius {
        static let window: CGFloat = 28
        // Concentric with `window`: the card sits `Space.x5` (20 pt) inside it (HubView's
        // `mainContent`), and `window - Space.x5` = 8 — this used to be 18, with no such relation
        // to the window around it.
        static let card: CGFloat = 8
        static let menu: CGFloat = 12
        static let pill: CGFloat = 999
    }

    enum Space {
        static let x1: CGFloat = 4
        static let x2: CGFloat = 8
        static let x3: CGFloat = 12
        static let x4: CGFloat = 16
        static let x5: CGFloat = 20
        static let x6: CGFloat = 24
    }

    // MARK: - Type ramp
    //
    // One type voice (P38): 7 size steps (≤ 8), each the nearest built-in system text style's
    // size class. Every `.system(size:...)` literal in the Hub and editor snaps to the step
    // nearest its old size — all but two sites were already exactly on a step. The two that
    // moved (both ≤ 1pt) are called out below; everything else is pixel-identical to before.
    // Two call sites stay parameterized (`HubItemIconView`'s `size:`, `HubClipboardTextView`'s
    // `fontSize:`/`fontWeight:`) since they're already flexible, reusable APIs, not magic
    // numbers — nothing to snap there.
    enum Step {
        /// Nearest: .caption2.
        static let s10: CGFloat = 10
        /// Nearest: .subheadline. Absorbs the old 11.5pt monospaced code-preview size (-0.5pt).
        static let s11: CGFloat = 11
        /// Nearest: .callout. The most common size in the Hub.
        static let s12: CGFloat = 12
        /// Nearest: .body.
        static let s13: CGFloat = 13
        /// Nearest: .headline. Card body text — stays exactly as shipped.
        static let s14: CGFloat = 14
        /// Nearest: .title3. List row primary text, colour-swatch hex.
        static let s15: CGFloat = 15
        /// Nearest: .title2. Empty-state title and (snapped, +1pt) the link-preview host title.
        static let s18: CGFloat = 18
    }

    enum TypeRamp {
        /// Favorite star glyph.
        static let size10Bold = Font.system(size: Step.s10, weight: .bold)
        /// Small accessory label.
        static let size10Semibold = Font.system(size: Step.s10, weight: .semibold)
        /// Secondary line, regular weight.
        static let size11Regular = Font.system(size: Step.s11)
        /// Card header symbol.
        static let size11Bold = Font.system(size: Step.s11, weight: .bold)
        /// Counter/digit readout.
        static let size11MediumMonoDigit = Font.system(size: Step.s11, weight: .medium).monospacedDigit()
        /// Counter/digit readout, heavier.
        static let size11SemiboldMonoDigit = Font.system(size: Step.s11, weight: .semibold).monospacedDigit()
        /// Code preview continuation line.
        static let size11Monospaced = Font.system(size: Step.s11, design: .monospaced)
        /// Code previews request the alternate zero glyph without touching copied text.
        static let codePreview: Font = {
            let base = NSFont.monospacedSystemFont(ofSize: Step.s11, weight: .regular) as CTFont
            let features: [[String: Int]] = [[
                kCTFontFeatureTypeIdentifierKey as String: Int(kTypographicExtrasType),
                kCTFontFeatureSelectorIdentifierKey as String: Int(kSlashedZeroOnSelector)
            ]]
            let descriptor = CTFontDescriptorCreateWithAttributes([
                kCTFontFeatureSettingsAttribute as String: features
            ] as CFDictionary)
            return Font(CTFontCreateCopyWithAttributes(base, Step.s11, nil, descriptor))
        }()
        /// Secondary/path text.
        static let size12Regular = Font.system(size: Step.s12)
        /// Label text.
        static let size12Medium = Font.system(size: Step.s12, weight: .medium)
        /// The most common header/title weight in the Hub.
        static let size12Semibold = Font.system(size: Step.s12, weight: .semibold)
        /// Counter/digit readout, medium weight.
        static let size12MediumMonoDigit = Font.system(size: Step.s12, weight: .medium).monospacedDigit()
        /// Quick-paste number badge.
        static let size12BoldRoundedMonoDigit = Font.system(size: Step.s12, weight: .bold, design: .rounded).monospacedDigit()
        /// Body text, regular weight.
        static let size13Regular = Font.system(size: Step.s13)
        /// Toolbar label.
        static let size13Semibold = Font.system(size: Step.s13, weight: .semibold)
        /// Search field text.
        static let size14Medium = Font.system(size: Step.s14, weight: .medium)
        /// Section title.
        static let size14Semibold = Font.system(size: Step.s14, weight: .semibold)
        /// List row primary text.
        static let size15Semibold = Font.system(size: Step.s15, weight: .semibold)
        /// Colour swatch hex code.
        static let size15BoldMonospaced = Font.system(size: Step.s15, weight: .bold, design: .monospaced)
        /// Link preview host title. Snapped from 17pt to the s18 step (+1pt).
        static let size17Bold = Font.system(size: Step.s18, weight: .bold)
        /// Empty-state title, the largest text in the Hub.
        static let size18Semibold = Font.system(size: Step.s18, weight: .semibold)
    }

    static let shelfWindowSize = CGSize(width: 1440, height: 278)
    static let searchPillHeight: CGFloat = 36
    static let minimumCardSide: CGFloat = 148
    static let maximumCardSide: CGFloat = 220

    enum Anim {
        static let fast: Double = 0.12
        static let standard: Double = 0.20
        static let emphasis: Double = 0.28
        /// Window slide-out and scroll-to-selection run slightly faster than `standard`/`fast` call
        /// for; named rather than left as bare numbers at each call site (matches the slide-in/out
        /// pair in WindowRouter and the scroll-to-selection calls in HubView).
        static let windowSlideIn: Double = 0.20
        static let windowSlideOut: Double = 0.18
        static let scrollToSelection: Double = 0.16
        static let spring = Animation.spring(response: 0.32, dampingFraction: 0.82, blendDuration: 0)
        static let fastSpring = Animation.spring(response: 0.22, dampingFraction: 0.80, blendDuration: 0)
        static let toast = Animation.spring(response: 0.3, dampingFraction: 0.8)

        static var reduceMotion: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }

        /// `nil` disables the animation entirely (the value still changes, just without a
        /// transition), which is what Reduce Motion asks for.
        static func motion(_ animation: Animation) -> Animation? {
            reduceMotion ? nil : animation
        }

        /// For AppKit `NSAnimationContext` durations, which take a plain `TimeInterval` rather
        /// than an `Animation`.
        static func duration(_ seconds: Double) -> Double {
            reduceMotion ? 0 : seconds
        }
    }

    static func cardSide(for availableHeight: CGFloat) -> CGFloat {
        let target = floor(availableHeight - (Space.x2 + Space.x1))
        return min(maximumCardSide, max(minimumCardSide, target))
    }

    /// The horizontal Shelf cannot scroll vertically. On a narrow screen the header wraps,
    /// so the available rail height beats the grid's preferred minimum card size.
    static func shelfCardSide(for availableHeight: CGFloat) -> CGFloat {
        min(maximumCardSide, max(0, floor(availableHeight - Space.x2 - Space.x1)))
    }

    /// The real line height for a system font at this size/weight (ascender − descender + leading),
    /// for callers that divide an available height by a line's height to get a line count — so that
    /// number tracks the font actually drawn instead of a constant that drifts from it.
    static func lineHeight(size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.ascender - font.descender + font.leading
    }

    static func accentColor(for item: ClipboardItem) -> Color {
        switch item.contentKind {
        case .text: return Color(hex: 0x34C759)
        case .link: return Color(hex: 0x0A84FF)
        case .code: return Color(hex: 0xBF5AF2)
        case .terminal: return Color(hex: 0x5E5CE6)
        case .image: return Color(hex: 0xFF375F)
        case .file: return Color(hex: 0x8E8E93)
        case .color:
            guard let value = item.colorValue else { return Color(hex: 0xFF9F0A) }
            return Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: 1)
        }
    }

    static let accentBrand = Color(hex: 0xFF9400)
    static let accentBrandAlt = Color(hex: 0xFFB250)

    static let textPrimary = Color(nsColor: dynamicColor(
        light: NSColor(white: 0, alpha: 0.90),
        dark: NSColor(white: 1, alpha: 0.92)
    ))
    static let textSecondary = Color(nsColor: dynamicColor(
        light: NSColor(white: 0, alpha: 0.60),
        dark: NSColor(white: 1, alpha: 0.70)
    ))
    static let textTertiary = Color(nsColor: dynamicColor(
        light: NSColor(white: 0, alpha: 0.38),
        dark: NSColor(white: 1, alpha: 0.45)
    ))
    static let glassBase = Color(nsColor: dynamicColor(
        light: NSColor(calibratedWhite: 1, alpha: 0.52),
        dark: NSColor(calibratedWhite: 0.13, alpha: 0.58)
    ))
    static let glassTintWarm = Color(nsColor: dynamicColor(
        light: NSColor(calibratedRed: 1, green: 180 / 255, blue: 90 / 255, alpha: 0.10),
        dark: NSColor(calibratedRed: 1, green: 148 / 255, blue: 0, alpha: 0.10)
    ))
    static let glassStroke = glassStroke(strength: 1)
    static let cardStroke = glassStroke(strength: 0.55)
    static let cardStrokeHovered = glassStroke(strength: 0.9)

    /// `strength` softens the standard stroke only; Increase Contrast always draws the full one.
    private static func glassStroke(strength: CGFloat) -> Color {
        Color(nsColor: dynamicColor(
            light: NSColor(calibratedWhite: 1, alpha: 0.26 * strength),
            dark: NSColor(calibratedWhite: 1, alpha: 0.08 * strength),
            lightHighContrast: NSColor(calibratedWhite: 0, alpha: 0.55),
            darkHighContrast: NSColor(calibratedWhite: 1, alpha: 0.45)
        ))
    }
    static let dividerOnGlass = Color(nsColor: dynamicColor(
        light: NSColor(calibratedWhite: 0, alpha: 0.10),
        dark: NSColor(calibratedWhite: 1, alpha: 0.10),
        lightHighContrast: NSColor(calibratedWhite: 0, alpha: 0.45),
        darkHighContrast: NSColor(calibratedWhite: 1, alpha: 0.45)
    ))
    static let selectionFill = Color(nsColor: dynamicColor(
        light: NSColor(calibratedRed: 0, green: 122 / 255, blue: 1, alpha: 0.18),
        dark: NSColor(calibratedRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 0.28)
    ))
    /// The one selection ring every card and row uses, whatever the item's type colour.
    static let selectionStroke = Color(nsColor: dynamicColor(
        light: NSColor(calibratedRed: 0, green: 122 / 255, blue: 1, alpha: 1),
        dark: NSColor(calibratedRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)
    ))
    static let cardFill = Color(nsColor: dynamicColor(
        light: NSColor(calibratedWhite: 1, alpha: 0.18),
        dark: NSColor(calibratedWhite: 0.16, alpha: 0.22),
        lightHighContrast: NSColor(calibratedWhite: 1, alpha: 0.65),
        darkHighContrast: NSColor(calibratedWhite: 0.10, alpha: 0.75)
    ))
    static let cardFillMuted = Color(nsColor: dynamicColor(
        light: NSColor(calibratedWhite: 1, alpha: 0.10),
        dark: NSColor(calibratedWhite: 0.14, alpha: 0.14),
        lightHighContrast: NSColor(calibratedWhite: 1, alpha: 0.55),
        darkHighContrast: NSColor(calibratedWhite: 0.08, alpha: 0.65)
    ))
    static let opaqueFallback = Color(nsColor: dynamicColor(
        light: NSColor(calibratedWhite: 0.95, alpha: 1),
        dark: NSColor(calibratedWhite: 0.11, alpha: 1)
    ))

    static func cardShadows(colorScheme: ColorScheme, background: AppearanceRGB?) -> (ambient: Color, key: Color) {
        // Darken the surrounding surface rather than casting gray over it. System glass
        // has a warm wash; a custom palette supplies its actual background instead.
        let surface = background ?? AppearanceRGB(red: 1, green: 0.63, blue: 0.30)
        let ink = surface.mixed(with: .black, fraction: colorScheme == .dark ? 0.62 : 0.72).color
        return (ink.opacity(colorScheme == .dark ? 0.30 : 0.08),
                ink.opacity(colorScheme == .dark ? 0.55 : 0.18))
    }

    static let keyboardFocusInk = Color(nsColor: .keyboardFocusIndicatorColor)

    /// Keep the outer selection stroke and the inset keyboard outline independent.
    /// The backing stroke keeps the focus outline readable over arbitrary palette colors.
    static func cardFocusOutline(_ shape: RoundedRectangle) -> some View {
        let inset = shape.inset(by: 3)
        return inset.strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 4)
            .overlay(inset.strokeBorder(keyboardFocusInk, lineWidth: 2))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Sample smoothstep so the glass sheen comes in and out softly rather than meeting the
    /// clear material at a hard slope. Keep its original start and end opacity.
    static func glassSheenStops(colorScheme: ColorScheme) -> [Gradient.Stop] {
        let peak: Double = colorScheme == .dark ? 0.06 : 0.14
        return (0...8).map { index in
            let t = Double(index) / 8
            let fade = 1 - t * t * (3 - 2 * t)
            return .init(color: .white.opacity(peak * fade), location: CGFloat(t))
        }
    }

    private static func dynamicColor(
        light: NSColor,
        dark: NSColor,
        lightHighContrast: NSColor? = nil,
        darkHighContrast: NSColor? = nil
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Matches the Reduce Motion check elsewhere (CaptureThumbnail.swift): this NSWorkspace
            // flag is the live system Increase Contrast state, unlike NSAppearance.bestMatch(from:),
            // which collapses the accessibility appearance names back to plain aqua/darkAqua.
            if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                if isDark, let darkHighContrast { return darkHighContrast }
                if !isDark, let lightHighContrast { return lightHighContrast }
            }
            return isDark ? dark : light
        }
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

struct HubGlassBackground: View {
    /// Glass draws its own edge. The opaque shell has none, so the Hub asks for one under Increase
    /// Contrast; the editor doesn't, since its window has a frame.
    var outlinesOpaqueShell = false
    @Environment(\.appearanceChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if let background = chrome.color(.background) {
                RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous)
                    .fill(background)
            } else if reduceTransparency {
                RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous)
                    .fill(HubTheme.opaqueFallback)
            } else {
                HubTheme.glassBase
                    .clipShape(RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous))

                VisualEffectView(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous))

                RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous)
                    .fill(HubTheme.glassTintWarm)

                RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous)
                    .strokeBorder(HubTheme.glassStroke, lineWidth: 1)

                LinearGradient(
                    stops: HubTheme.glassSheenStops(colorScheme: colorScheme),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous))
            }

            if outlinesOpaqueShell, chrome.increasedContrast, chrome.palette != nil || reduceTransparency {
                RoundedRectangle(cornerRadius: HubTheme.Radius.window, style: .continuous)
                    .strokeBorder(HubTheme.glassStroke, lineWidth: 1)
            }
        }
    }
}

enum HubShelfWindowStyle {
    static func apply(to window: NSWindow) {
        window.identifier = NSUserInterfaceItemIdentifier("hub-window")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.styleMask.insert(.fullSizeContentView)
        window.styleMask.remove(.resizable)
        window.toolbar = nil
        window.isExcludedFromWindowsMenu = true
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        // Open on the display with the pointer, not the one the shelf was last on. An open Hub stays where it is.
        let mouseLocation = NSEvent.mouseLocation
        let openScreen = window.isVisible ? window.screen : nil
        let pointerScreen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
        guard let screen = openScreen ?? pointerScreen ?? window.screen ?? NSScreen.main else { return }
        let visibleFrame = screen.visibleFrame
        let width = visibleFrame.width
        let height = min(HubTheme.shelfWindowSize.height, visibleFrame.height)
        let frame = NSRect(
            x: visibleFrame.minX,
            y: visibleFrame.minY,
            width: width,
            height: height
        )

        if window.frame != frame {
            window.setFrame(frame, display: true, animate: false)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}
