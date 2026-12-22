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
    var keepsSystemChrome = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

    var body: some View {
        let palette = keepsSystemChrome ? nil : store.activePalette
        let chrome = AppearanceChrome(palette: palette, increasedContrast: increaseContrast || contrast == .increased)
        let scheme: ColorScheme? = palette.map { $0.scheme == .dark ? .dark : .light }
        let tinted = content()
            .environmentObject(store)
            .environment(\.appearanceChrome, chrome)
            .tint(chrome.color(.accent))
            .environment(\.colorScheme, scheme ?? systemScheme)
        let probe = AppearanceWindowBridge(store: store, cancelPreviewOnClose: cancelPreviewOnClose,
                                           increasedContrast: increaseContrast, appliesTheme: !keepsSystemChrome)
        return tinted
            .background(probe.frame(width: 0, height: 0).allowsHitTesting(false))
            .onReceive(contrastChanges) { _ in
                increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            }
    }

    private var contrastChanges: NotificationCenter.Publisher {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
    }

}

/// The non-activating Hub and the editor use AppKit-owned windows. Keep their native controls
/// and titlebars in the same scheme as SwiftUI, without changing NSApp.appearance.
private struct AppearanceWindowBridge: NSViewRepresentable {
    let store: AppearanceStore
    let cancelPreviewOnClose: Bool
    let increasedContrast: Bool
    let appliesTheme: Bool

    func makeNSView(context: Context) -> WindowProbe { WindowProbe() }

    func updateNSView(_ view: WindowProbe, context: Context) {
        view.bind(store, cancelPreviewOnClose: cancelPreviewOnClose, increasedContrast: increasedContrast,
                  appliesTheme: appliesTheme)
    }

    final class WindowProbe: NSView {
        private weak var store: AppearanceStore?
        private var observation: AnyCancellable?
        private var cancelPreviewOnClose = false
        private var increasedContrast = false
        private var appliesTheme = true
        private var oldAppearance: NSAppearance?
        private var ownsOverride = false
        private weak var attached: NSWindow?

        func bind(_ store: AppearanceStore, cancelPreviewOnClose: Bool, increasedContrast: Bool, appliesTheme: Bool) {
            self.cancelPreviewOnClose = cancelPreviewOnClose
            self.increasedContrast = increasedContrast
            self.appliesTheme = appliesTheme
            if self.store !== store {
                self.store = store
                // Native windows observe the shared store directly. Do not depend on SwiftUI
                // diffing a zero-size background to deliver a chrome change to an existing window.
                observation = store.objectWillChange.sink { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.syncAppearance() }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.syncAppearance() }
        }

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

        private func syncAppearance() {
            guard let window else { return }
            if appliesTheme, let scheme = store?.activePalette?.scheme {
                if !ownsOverride { oldAppearance = window.appearance }
                ownsOverride = true
                let name: NSAppearance.Name = scheme == .dark
                    ? (increasedContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
                    : (increasedContrast ? .accessibilityHighContrastAqua : .aqua)
                if window.appearance?.name != name { window.appearance = NSAppearance(named: name) }
            } else if ownsOverride {
                window.appearance = oldAppearance
                ownsOverride = false
                oldAppearance = nil
            }
        }

        @objc private func closed(_ notification: Notification) {
            if cancelPreviewOnClose { store?.cancel() }
        }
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
