import AppKit
import SwiftUI

struct ScreenshotSettingsPane: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            AfterCaptureSection(
                opensEditor: appState.setting(\.capture.openEditorAfterCapture),
                result: appState.setting(\.capture.defaultResult)
            )
            Section("While Capturing") {
                Toggle("Show magnifier and dimensions", isOn: appState.setting(\.capture.showMagnifierAndDimensions))
                Toggle("Remember the last area", isOn: appState.setting(\.capture.rememberLastArea))
            }
            SavingSection(
                folder: appState.setting(\.capture.defaultSaveFolderPath),
                template: appState.setting(\.capture.filenameTemplate),
                example: appState.settings.defaultFileName() + ".png"
            )
            EditorSection(editor: appState.setting(\.editor))
        }
        .formStyle(.grouped)
    }
}

/// Two independent choices, shown by what they do: where the screenshot appears, and whether it is copied.
struct AfterCaptureSection: View {
    @Binding var opensEditor: Bool
    @Binding var result: CaptureDefaultResult

    var body: some View {
        let copies = result == .copyAndOpenEditor
        Section {
            HStack(spacing: HubTheme.Space.x4) {
                AfterCaptureChoice(title: "Show a thumbnail", isEditor: false, isSelected: !opensEditor) {
                    opensEditor = false
                }
                AfterCaptureChoice(title: "Open the editor", isEditor: true, isSelected: opensEditor) {
                    opensEditor = true
                }
            }
            .padding(.vertical, HubTheme.Space.x1)
            Toggle("Copy to the clipboard", isOn: Binding(
                get: { copies },
                set: { result = $0 ? .copyAndOpenEditor : .keepInHistory }
            ))
        } header: {
            Text("After a Screenshot")
        } footer: {
            SettingsFooter(text: Self.outcome(opensEditor: opensEditor, copies: copies))
        }
    }

    /// What `CaptureCoordinator.handleCaptureResult` does for each combination.
    static func outcome(opensEditor: Bool, copies: Bool) -> String {
        switch (opensEditor, copies) {
        case (false, true):
            return "Saved to history and copied. The thumbnail stays for 5 seconds: click to annotate, drag it into any app, or swipe it away."
        case (false, false):
            return "Saved to history. The thumbnail stays for 5 seconds: click to annotate, drag it into any app, or swipe it away."
        case (true, true):
            return "Saved to history, copied, and opened in the editor."
        case (true, false):
            return "Opened in the editor only. It isn't in your history until you copy it, save it or add it."
        }
    }
}

private struct AfterCaptureChoice: View {
    let title: String
    let isEditor: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: HubTheme.Space.x2) {
                AfterCaptureIllustration(isEditor: isEditor)
                    .modifier(SelectionRing(isSelected: isSelected, radius: 10))
                Text(title)
                    .fontWeight(isSelected ? .semibold : .regular)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A small Mac desktop with the result on it.
private struct AfterCaptureIllustration: View {
    let isEditor: Bool

    var body: some View {
        ZStack(alignment: isEditor ? .center : .bottomTrailing) {
            LinearGradient(
                colors: [Color(hex: 0x2B5BA8), Color(hex: 0x7A5BB5), Color(hex: 0xE58A5B)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            if isEditor {
                editor.padding(.top, 9)
            } else {
                shot.frame(width: 58, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .padding(8)
            }
        }
        .overlay(alignment: .top) {
            HStack(spacing: 5) {
                Image(systemName: "apple.logo").font(.system(size: 6))
                ForEach([12, 9, 14] as [CGFloat], id: \.self) { Capsule().frame(width: $0, height: 2) }
                Spacer()
                Image(systemName: "clipboard.fill").font(.system(size: 5.5))
                Capsule().frame(width: 14, height: 2)
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 6)
            .frame(height: 10)
            .background(.black.opacity(0.22))
        }
        .frame(height: 124)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    private var editor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 4, height: 4) }
                Spacer()
                ForEach(["arrow.up.right", "rectangle", "textformat", "crop"], id: \.self) {
                    Image(systemName: $0).font(.system(size: 6, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Capsule().fill(HubTheme.accentBrand).frame(width: 15, height: 6)
            }
            .padding(.horizontal, 6)
            .frame(height: 14)
            shot.clipShape(RoundedRectangle(cornerRadius: 2))
                .overlay {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(.red, lineWidth: 1.5)
                        .frame(width: 46, height: 22).offset(x: 20, y: 7)
                }
                .padding([.horizontal, .bottom], 6)
        }
        .frame(width: 142, height: 92)
        .background(Color(hex: 0x2A2D34), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 7, y: 3)
    }

    private var shot: some View {
        Color(hex: 0xF3E6D0)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(Color(hex: 0x3B3026)).frame(width: 26, height: 4)
                    Capsule().fill(Color(hex: 0x3B3026).opacity(0.35)).frame(width: 36, height: 2)
                    Capsule().fill(HubTheme.accentBrand).frame(width: 14, height: 5)
                }
                .padding(6)
            }
    }
}

/// The accent outline macOS draws around the chosen picture in System Settings, with a gap inside it.
struct SelectionRing: ViewModifier {
    let isSelected: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12))
            }
            .padding(4)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                }
            }
    }
}

private struct SavingSection: View {
    @Binding var folder: String?
    @Binding var template: String
    let example: String

    var body: some View {
        Section("Saving") {
            LabeledContent("Start in folder") {
                Menu {
                    if let folder {
                        Toggle(FileManager.default.displayName(atPath: folder), isOn: .constant(true))
                    }
                    Toggle("Last used", isOn: Binding(get: { folder == nil }, set: { _ in folder = nil }))
                    Divider()
                    Button("Choose…", action: chooseFolder)
                } label: {
                    Text(folder.map { FileManager.default.displayName(atPath: $0) } ?? "Last used")
                }
                .fixedSize()
                .help(folder ?? "The save panel opens in the folder you used last.")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("File name", text: $template)
                    Menu("Insert") {
                        Button("Date") { template += template.hasSuffix(" ") || template.isEmpty ? "{date}" : " {date}" }
                        Button("Time") { template += template.hasSuffix(" ") || template.isEmpty ? "{time}" : " {time}" }
                    }
                    .fixedSize()
                }
                Label(example, systemImage: "photo")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel("Example: \(example)")
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK { folder = panel.url?.path }
    }
}

private struct EditorSection: View {
    @Binding var editor: EditorSettings

    var body: some View {
        Section("Editor") {
            Toggle("Close after copying or saving", isOn: $editor.closeAfterCopySave)
            Toggle("Remember window size", isOn: $editor.rememberWindowSize)
            DisclosureGroup("Annotation Defaults") {
                StyleSlider(title: "Stroke width", value: $editor.defaultStyle.lineWidth, range: 1...24)
                StyleSlider(title: "Font size", value: $editor.defaultStyle.fontSize, range: 14...96)
                StyleSlider(title: "Pixelation", value: $editor.defaultStyle.blurRadius, range: 4...40)
            }
        }
    }
}

private struct StyleSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var draft: Double?

    var body: some View {
        let shown = draft ?? value
        LabeledContent(title) {
            HStack {
                // Saves once, when the drag ends.
                Slider(value: Binding(get: { shown }, set: { draft = $0.rounded() }), in: range) {
                    Text(title)
                } onEditingChanged: { isEditing in
                    guard !isEditing, let draft else { return }
                    value = draft
                    self.draft = nil
                }
                .labelsHidden()
                .frame(width: 180)
                Text(Int(shown.rounded()), format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)
            }
        }
    }
}
