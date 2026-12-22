import AppKit
import SwiftUI

struct AppearanceSettingsPane: View {
    @EnvironmentObject private var store: AppearanceStore
    @State private var edit: AppearanceEditorSeed?
    @State private var deletion: LocalAppearanceTheme?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: HubTheme.Space.x3), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: HubTheme.Space.x4) {
                    LazyVGrid(columns: columns, spacing: HubTheme.Space.x5) {
                        tile("System", note: "Follows macOS", palette: nil, token: AppearanceStore.system)
                        ForEach(store.presets) { preset in
                            tile(preset.name, note: preset.note, palette: preset.palette, token: "preset/\(preset.id)")
                        }
                        ForEach(store.customThemes) { theme in
                            tile(theme.name, note: "Custom", palette: theme.palette, token: "custom/\(theme.id.uuidString)")
                                .contextMenu { manageButtons(for: theme) }
                                .overlay(alignment: .topTrailing) {
                                    Menu { manageButtons(for: theme) } label: {
                                        Image(systemName: "ellipsis.circle.fill")
                                            .font(.title3)
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.55))
                                    }
                                    .menuStyle(.button)
                                    .buttonStyle(.plain)
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                    .padding(8)
                                    .accessibilityLabel("Manage \(theme.name)")
                                }
                        }
                        NewThemeTile(presets: store.presets) { edit = $0 }
                    }
                    SettingsFooter(text: store.presets.isEmpty
                        ? "Stock themes couldn't load. System appearance is still available."
                        : "Themes color the Hub and the editor. Your screenshots and exports don't change.")
                }
                .padding(HubTheme.Space.x5)
            }
            if store.previewSelection != nil {
                PreviewBar(cancel: store.cancel, apply: store.apply)
            }
        }
        .animation(HubTheme.Anim.motion(.easeOut(duration: HubTheme.Anim.standard)), value: store.previewSelection)
        .sheet(item: $edit, onDismiss: { store.previewDraft(nil) }) { seed in
            AppearanceThemeEditor(seed: seed, store: store)
        }
        .confirmationDialog("Delete theme?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { theme in
            Button("Delete", role: .destructive) { store.delete(theme.id) }
        } message: { theme in
            Text(store.selection == "custom/\(theme.id.uuidString)"
                 ? "Edison will return to System appearance."
                 : "This removes the theme from this Mac.")
        }
        .onDisappear { store.cancel() }
    }

    private func tile(_ name: String, note: String, palette: AppearancePalette?, token: String) -> some View {
        AppearanceTile(
            name: name, note: note, palette: palette, token: token,
            isSelected: (store.previewSelection ?? store.selection) == token,
            isApplied: store.selection == token
        ) { store.preview(token) }
    }

    @ViewBuilder
    private func manageButtons(for theme: LocalAppearanceTheme) -> some View {
        Button("Edit…") { edit = AppearanceEditorSeed(id: theme.id, name: theme.name, palette: theme.palette) }
        Button("Duplicate…") { edit = AppearanceEditorSeed(name: "\(theme.name.prefix(35)) Copy", palette: theme.palette) }
        Divider()
        Button("Delete…", role: .destructive) { deletion = theme }
    }
}

private struct AppearanceTile: View {
    let name: String
    let note: String
    let palette: AppearancePalette?
    let token: String
    let isSelected: Bool
    let isApplied: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                AppearanceMiniature(palette: palette)
                    .frame(height: 88)
                    .modifier(SelectionRing(isSelected: isSelected, radius: 10))
                HStack(spacing: 4) {
                    Text(name).fontWeight(isSelected ? .semibold : .regular)
                    if isApplied {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    }
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(note)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(note)")
        .accessibilityValue(isApplied ? "Applied" : isSelected ? "Previewing" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .accessibilityIdentifier("appearance-\(token)")
    }
}

private struct NewThemeTile: View {
    let presets: [AppearancePreset]
    let start: (AppearanceEditorSeed) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Menu {
                Section("Start With") {
                    ForEach(presets) { preset in
                        Button(preset.name) { start(AppearanceEditorSeed(name: "My \(preset.name)", palette: preset.palette)) }
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 88)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .padding(4)
            .accessibilityLabel("New theme")
            Text("New Theme…")
                .accessibilityHidden(true)
        }
        .disabled(presets.isEmpty)
    }
}

/// Appears while a theme is being tried out in Edison's own windows.
private struct PreviewBar: View {
    let cancel: () -> Void
    let apply: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Label("Previewing in the Hub and editor", systemImage: "eye")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                Button("Apply", action: apply).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, HubTheme.Space.x5)
            .padding(.vertical, HubTheme.Space.x3)
        }
        .background(.bar)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// The Hub shelf in a theme's own colors. Without a palette it shows macOS light and dark, split.
struct AppearanceMiniature: View {
    let palette: AppearancePalette?

    var body: some View {
        Group {
            if let palette {
                MiniatureShelf(
                    main: color(palette, .main), surface: color(palette, .surface),
                    text: color(palette, .text), muted: color(palette, .muted), accent: color(palette, .accent)
                )
            } else {
                ZStack {
                    MiniatureShelf(main: Color(hex: 0xE9E9EC), surface: .white, text: Color(hex: 0x1D1D1F),
                                   muted: Color(hex: 0x86868B), accent: HubTheme.accentBrand)
                    MiniatureShelf(main: Color(hex: 0x242426), surface: Color(hex: 0x3A3A3C), text: .white,
                                   muted: Color(hex: 0x98989D), accent: HubTheme.accentBrand)
                        .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    private func color(_ palette: AppearancePalette, _ role: AppearanceRole) -> Color {
        palette.rgb(role)?.color ?? .clear
    }
}

private struct MiniatureShelf: View {
    let main: Color
    let surface: Color
    let text: Color
    let muted: Color
    let accent: Color

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Capsule().fill(accent).frame(width: 18, height: 7)
                Capsule().fill(muted.opacity(0.55)).frame(width: 12, height: 4)
                Capsule().fill(muted.opacity(0.55)).frame(width: 12, height: 4)
                Spacer(minLength: 0)
                Capsule().fill(surface).frame(width: 34, height: 10)
                    .overlay(alignment: .leading) {
                        Circle().strokeBorder(muted, lineWidth: 1).frame(width: 5, height: 5).padding(.leading, 4)
                    }
            }
            HStack(spacing: 6) {
                card(lines: [0.8, 0.55, 0.7], isSelected: true)
                card(lines: [0.6, 0.85], isSelected: false)
                card(lines: [0.75, 0.5, 0.35], isSelected: false)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(main)
    }

    private func card(lines: [CGFloat], isSelected: Bool) -> some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == 0 ? text : muted)
                        .frame(width: (proxy.size.width - 10) * lines[index], height: index == 0 ? 4 : 3)
                }
            }
            .padding(5)
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(isSelected ? accent : muted.opacity(0.25), lineWidth: isSelected ? 1.5 : 0.5)
        }
    }
}

struct AppearanceEditorSeed: Identifiable {
    var id = UUID()
    let name: String
    let palette: AppearancePalette
}

struct AppearanceThemeEditor: View {
    let seed: AppearanceEditorSeed
    @ObservedObject var store: AppearanceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appearanceChrome) private var chrome
    @State private var name: String
    @State private var colors: [String: String]
    @State private var syncFill = true
    @State private var advanced = false

    init(seed: AppearanceEditorSeed, store: AppearanceStore) {
        self.seed = seed
        self.store = store
        _name = State(initialValue: seed.name)
        _colors = State(initialValue: seed.palette.normal)
    }

    private var validation: (palette: AppearancePalette?, problems: [String]) {
        AppearancePalette.custom(scheme: seed.palette.scheme, colors: colors)
    }

    var body: some View {
        let checked = validation
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Custom Theme").font(.title2.bold())
                    Text("\(seed.palette.scheme == .dark ? "Dark" : "Light") base. Edits preview live when all colors are readable.")
                        .foregroundStyle(chrome.color(.muted, or: .secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                AppearanceMiniature(palette: checked.palette ?? seed.palette)
                    .frame(width: 160, height: 90)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Name", text: $name)
                    if LocalAppearanceTheme.cleanName(name) == nil {
                        Text("Use a name between 1 and 40 characters.").foregroundStyle(.secondary)
                    }
                    colorRow(.main)
                    colorRow(.accent)
                    DisclosureGroup("Advanced colors", isExpanded: $advanced) {
                        VStack(spacing: 10) {
                            ForEach(AppearanceRole.allCases.filter { $0 != .main && $0 != .accent }) { role in
                                colorRow(role)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    if !checked.problems.isEmpty {
                        Label("Fix these colors before saving", systemImage: "exclamationmark.triangle")
                            .font(.headline)
                        ForEach(checked.problems, id: \.self) { problem in
                            Text(problem).font(.callout)
                        }
                        Text("Until then, Edison keeps the appearance you had before editing.")
                            .foregroundStyle(chrome.color(.muted, or: .secondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save and Apply") {
                    guard let palette = checked.palette else { return }
                    if store.save(LocalAppearanceTheme(id: seed.id, name: name, palette: palette)) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(checked.palette == nil || LocalAppearanceTheme.cleanName(name) == nil)
            }
        }
        .padding(20)
        .frame(width: 510, height: advanced || !checked.problems.isEmpty ? 640 : 346)
        .background(chrome.color(.background, or: Color(nsColor: .windowBackgroundColor)))
        .onAppear { store.previewDraft(checked.palette) }
        .onChange(of: colors) { _, _ in store.previewDraft(validation.palette) }
    }

    private func colorRow(_ role: AppearanceRole) -> some View {
        let hex = Binding(
            get: { colors[role.rawValue] ?? "" },
            set: { update(role: role, hex: $0) }
        )
        let color = Binding<Color>(
            get: { AppearanceRGB(hex: hex.wrappedValue)?.color ?? seed.palette.rgb(role)?.color ?? .clear },
            set: { color in
                guard let sRGB = NSColor(color).usingColorSpace(.sRGB) else { return }
                hex.wrappedValue = AppearanceRGB(red: sRGB.redComponent, green: sRGB.greenComponent, blue: sRGB.blueComponent).hex
            }
        )
        return HStack {
            ColorPicker(role.title, selection: color, supportsOpacity: false)
            TextField("#RRGGBB", text: hex)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .frame(width: 100)
                .accessibilityLabel("\(role.title) hex color")
        }
    }

    private func update(role: AppearanceRole, hex: String) {
        colors[role.rawValue] = hex
        if role == .accentFill || role == .onAccent { syncFill = false }
        // A normal accent edit carries along the companion pair, unless the user has taken
        // control of it explicitly. Never rewrite their main or accent.
        if role == .accent, syncFill, let ink = AppearanceRGB(hex: hex) {
            colors[AppearanceRole.accentFill.rawValue] = ink.hex
            let black = ink.contrast(with: .black)
            let white = ink.contrast(with: .white)
            colors[AppearanceRole.onAccent.rawValue] = black > white ? AppearanceRGB.black.hex : AppearanceRGB.white.hex
        }
    }
}
