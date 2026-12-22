import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case clipboard
    case screenshots
    case shortcuts
    case appearance
    case intelligence

    var id: String { rawValue }

    /// The pane for a saved selection. Settings had eight panes before; the retired ones open where their
    /// controls went.
    init(saved: String) {
        switch saved {
        case "capture", "editor": self = .screenshots
        case "privacy": self = .clipboard
        case "permissions": self = .general
        default: self = SettingsPane(rawValue: saved) ?? .general
        }
    }

    var title: String {
        switch self {
        case .general: return "General"
        case .clipboard: return "Clipboard"
        case .screenshots: return "Screenshots"
        case .shortcuts: return "Shortcuts"
        case .appearance: return "Appearance"
        case .intelligence: return "Intelligence"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .clipboard: return "list.clipboard"
        case .screenshots: return "camera.viewfinder"
        case .shortcuts: return "keyboard"
        case .appearance: return "paintpalette"
        case .intelligence: return "sparkles"
        }
    }
}

/// The Settings window. Inside the `Settings` scene the tabs become the standard Mac preferences toolbar,
/// and the window takes the height of the selected pane.
struct SettingsView: View {
    static let width: CGFloat = 640
    static let maximumHeight: CGFloat = 640

    @AppStorage("edison.settings.lastPane") private var lastPaneRaw = SettingsPane.general.rawValue

    var body: some View {
        TabView(selection: Binding(
            get: { SettingsPane(saved: lastPaneRaw) },
            set: { lastPaneRaw = $0.rawValue }
        )) {
            ForEach(SettingsPane.allCases) { pane in
                SettingsPaneContent(pane: pane)
                    .tabItem {
                        Text(pane.title)
                        // VoiceOver on macOS 27 reads the image's description on a focused toolbar button.
                        Image(nsImage: NSImage(systemSymbolName: pane.icon, accessibilityDescription: pane.title) ?? NSImage())
                    }
                    .tag(pane)
            }
        }
        .frame(width: Self.width)
    }
}

struct SettingsPaneContent: View {
    let pane: SettingsPane

    var body: some View {
        CappedHeightLayout(maximum: SettingsView.maximumHeight) {
            switch pane {
            case .general: GeneralSettingsPane()
            case .clipboard: ClipboardSettingsPane()
            case .screenshots: ScreenshotSettingsPane()
            case .shortcuts: ShortcutSettingsPane()
            case .appearance: AppearanceSettingsPane()
            case .intelligence: IntelligenceSettingsPane()
            }
        }
        .frame(width: SettingsView.width)
    }
}

/// Gives its content the height it asks for, up to `maximum`; past that the content scrolls.
private struct CappedHeightLayout: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maximum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension AppState {
    /// A binding to one setting that saves as it changes.
    func setting<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in
                var updated = self.settings
                updated[keyPath: keyPath] = value
                self.save(settings: updated)
            }
        )
    }
}

/// A symbol on a colored tile, like the rows in System Settings. Decorative.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.54, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Explains the section above it.
struct SettingsFooter: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An icon, a title and a line of detail, with a control on the trailing edge.
struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: HubTheme.Space.x3) {
            SettingsIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: HubTheme.Space.x3)
            trailing
        }
        .padding(.vertical, 2)
    }
}
