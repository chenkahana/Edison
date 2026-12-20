import AppKit
import SwiftUI

struct AppearanceSettingsPane: View {
    @EnvironmentObject private var store: AppearanceStore
    @Environment(\.appearanceChrome) private var chrome
    @State private var edit: AppearanceEditorSeed?
    @State private var deletion: LocalAppearanceTheme?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose a theme to preview it in Edison. Apply to keep it, or cancel to return to your current theme.")
                .foregroundStyle(chrome.color(.muted, or: .secondary))
            choice("System", note: "Follows macOS", palette: nil, token: AppearanceStore.system)
            if store.presets.isEmpty {
                Label("Stock themes couldn't load. System appearance is still available.", systemImage: "info.circle")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                    ForEach(store.presets) { preset in
                        choice(preset.name, note: preset.note, palette: preset.palette, token: "preset/\(preset.id)")
                    }
                }
            }
            HStack {
                Text("My Themes").font(.headline)
                Spacer()
                Menu {
                    ForEach(store.presets) { preset in
                        Button("Start with \(preset.name)") {
                            edit = AppearanceEditorSeed(name: "My \(preset.name)", palette: preset.palette)
                        }
                    }
                } label: {
                    Label("New Theme…", systemImage: "plus")
                }
                .fixedSize()
                .disabled(store.presets.isEmpty)
            }
            if store.customThemes.isEmpty {
                Text("Custom themes are saved on this Mac.")
                    .font(.callout)
                    .foregroundStyle(chrome.color(.muted, or: .secondary))
            }
            ForEach(store.customThemes) { theme in
                HStack(spacing: 8) {
                    choice(theme.name, note: "Custom", palette: theme.palette, token: "custom/\(theme.id.uuidString)")
                    Menu {
                        Button("Edit…") { edit = AppearanceEditorSeed(id: theme.id, name: theme.name, palette: theme.palette) }
                        Button("Duplicate…") { edit = AppearanceEditorSeed(name: "\(theme.name.prefix(35)) Copy", palette: theme.palette) }
                        Button("Delete…", role: .destructive) { deletion = theme }
                    } label: {
                        Label("Manage \(theme.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }
                    .fixedSize()
                }
            }
            HStack {
                if store.previewSelection != nil {
                    Label("Previewing", systemImage: "eye")
                        .foregroundStyle(chrome.color(.accent, or: .secondary))
                }
                Spacer()
                Button("Cancel") { store.cancel() }
                    .disabled(store.previewSelection == nil)
                if let fill = chrome.color(.accentFill), let label = chrome.color(.onAccent), store.previewSelection != nil {
                    applyButton.buttonStyle(AppearanceFilledButtonStyle(fill: fill, label: label))
                } else {
                    applyButton.disabled(store.previewSelection == nil)
                }
            }
        }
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

    private var applyButton: some View {
        Button("Apply") { store.apply() }.keyboardShortcut(.defaultAction)
    }

    private func choice(_ name: String, note: String, palette: AppearancePalette?, token: String) -> some View {
        let isSelected = (store.previewSelection ?? store.selection) == token
        let isSaved = store.selection == token
        return Button {
            store.preview(token)
        } label: {
            HStack(spacing: 10) {
                if let palette {
                    AppearanceSwatch(palette: palette)
                } else {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.title2)
                        .frame(width: 52, height: 34)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline).foregroundStyle(chrome.color(.text, or: .primary))
                    Text(note).font(.caption).foregroundStyle(chrome.color(.muted, or: .secondary))
                }
                Spacer(minLength: 4)
                if isSelected || isSaved {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(chrome.color(.accent, or: Color.accentColor))
                        .accessibilityHidden(true)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(chrome.color(.surface, or: Color(nsColor: .controlBackgroundColor)), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(chrome.color(.accent, or: Color.accentColor), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(note)")
        .accessibilityValue(isSaved ? "Applied" : isSelected ? "Previewing" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("appearance-\(token)")
    }
}

private struct AppearanceSwatch: View {
    let palette: AppearancePalette
    var body: some View {
        HStack(spacing: 2) {
            ForEach([AppearanceRole.main, .surface, .accent]) { role in
                Rectangle().fill(palette.rgb(role)?.color ?? Color.clear)
            }
        }
        .frame(width: 52, height: 34)
        .clipShape(.rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.20)))
        .accessibilityHidden(true)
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
            Text("Custom Theme").font(.title2.bold())
            Text("\(seed.palette.scheme == .dark ? "Dark" : "Light") base • Edits preview live when all colors are readable.")
                .foregroundStyle(chrome.color(.muted, or: .secondary))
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
        .frame(width: 510, height: advanced || !checked.problems.isEmpty ? 610 : 316)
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
