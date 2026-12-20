import AppKit
import Combine
import SwiftUI

extension AppearanceRGB {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

struct AppearanceChrome {
    let palette: AppearancePalette?
    var increasedContrast = false

    func color(_ role: AppearanceRole) -> Color? {
        palette?.rgb(role, increasedContrast: increasedContrast)?.color
    }

    func color(_ role: AppearanceRole, or fallback: Color) -> Color {
        color(role) ?? fallback
    }
}

private struct AppearanceChromeKey: EnvironmentKey {
    static let defaultValue = AppearanceChrome(palette: nil)
}

extension EnvironmentValues {
    var appearanceChrome: AppearanceChrome {
        get { self[AppearanceChromeKey.self] }
        set { self[AppearanceChromeKey.self] = newValue }
    }
}

/// Mounted on existing hosting roots. Changing colors never remounts or reopens a window.
struct AppearanceRoot<Content: View>: View {
    @ObservedObject var store: AppearanceStore
    var cancelPreviewOnClose = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

    var body: some View {
        let palette = store.activePalette
        let chrome = AppearanceChrome(palette: palette, increasedContrast: increaseContrast || contrast == .increased)
        let scheme: ColorScheme? = palette.map { $0.scheme == .dark ? .dark : .light }
        let tinted = content()
            .environmentObject(store)
            .environment(\.appearanceChrome, chrome)
            .tint(chrome.color(.accent))
            .environment(\.colorScheme, scheme ?? systemScheme)
        let probe = AppearanceWindowBridge(scheme: palette?.scheme, onClose: cancelIfSettings)
        return tinted
            .background(probe.frame(width: 0, height: 0).allowsHitTesting(false))
            .onReceive(contrastChanges) { _ in
                increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            }
    }

    private var contrastChanges: NotificationCenter.Publisher {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
    }

    private func cancelIfSettings() {
        if cancelPreviewOnClose { store.cancel() }
    }

}

/// The non-activating Hub and the editor use AppKit-owned windows. Keep their native controls
/// and titlebars in the same scheme as SwiftUI, without changing NSApp.appearance.
private struct AppearanceWindowBridge: NSViewRepresentable {
    var scheme: AppearanceScheme?
    var onClose: (() -> Void)?

    func makeNSView(context: Context) -> WindowProbe { WindowProbe() }

    func updateNSView(_ view: WindowProbe, context: Context) {
        view.scheme = scheme
        view.onClose = onClose
        DispatchQueue.main.async { [weak view] in view?.syncAppearance() }
    }

    final class WindowProbe: NSView {
        var scheme: AppearanceScheme?
        var onClose: (() -> Void)?
        private var oldAppearance: NSAppearance?
        private var ownsOverride = false
        private weak var attached: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let attached, attached !== window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: attached)
                if ownsOverride { attached.appearance = oldAppearance }
                ownsOverride = false
                oldAppearance = nil
            }
            if let window, attached !== window {
                NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)),
                                                       name: NSWindow.willCloseNotification, object: window)
            }
            attached = window
            syncAppearance()
        }

        func syncAppearance() {
            guard let window else { return }
            if let scheme {
                if !ownsOverride { oldAppearance = window.appearance }
                ownsOverride = true
                let increased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                let name: NSAppearance.Name = scheme == .dark
                    ? (increased ? .accessibilityHighContrastDarkAqua : .darkAqua)
                    : (increased ? .accessibilityHighContrastAqua : .aqua)
                if window.appearance?.name != name { window.appearance = NSAppearance(named: name) }
            } else if ownsOverride {
                window.appearance = oldAppearance
                ownsOverride = false
                oldAppearance = nil
            }
        }

        @objc private func closed(_ notification: Notification) { onClose?() }
    }
}

struct AppearanceFilledButtonStyle: ButtonStyle {
    let fill: Color
    let label: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(label)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if configuration.isPressed {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(label, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
    }
}
