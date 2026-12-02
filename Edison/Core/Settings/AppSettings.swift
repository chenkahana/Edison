import Foundation

enum CaptureDefaultResult: String, Codable, CaseIterable, Hashable, Identifiable {
    case copyAndOpenEditor
    case openEditorOnly
    case saveAndOpenEditor
    case keepInHistory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .copyAndOpenEditor:
            return "Copy to Clipboard"
        case .openEditorOnly, .saveAndOpenEditor, .keepInHistory:
            return "Don't Copy"
        }
    }
}

struct AnnotationStyleSettings: Codable, Hashable {
    var color: CodableColor
    var lineWidth: Double
    var fontSize: Double
    var blurRadius: Double

    static let `default` = AnnotationStyleSettings(
        color: .systemRed,
        lineWidth: 6,
        fontSize: 34,
        blurRadius: 18
    )
}

struct GeneralSettings: Codable, Hashable {
    var launchAtLogin = false
}

struct CaptureSettings: Codable, Hashable {
    var openEditorAfterCapture = false
    var rememberLastArea = true
    var showMagnifierAndDimensions = true
    var defaultResult: CaptureDefaultResult = .copyAndOpenEditor
    var defaultSaveFolderPath: String?
    var filenameTemplate = "Edison Screenshot {date} {time}"
}

struct EditorSettings: Codable, Hashable {
    var closeAfterCopySave = false
    var rememberWindowSize = true
    var defaultStyle = AnnotationStyleSettings.default
}

struct PrivacySettings: Codable, Hashable {
    var historyLimit = 250
    /// Drops non-favorite items older than this many days. `nil` keeps history forever (until the
    /// count limit trims it). Missing from settings saved before this existed, which decodes as `nil`.
    var retentionDays: Int?
}

struct IntelligenceSettings: Codable, Hashable {
    /// Labels, tags and (on newer macOS) captions worked out on this Mac. On by default.
    var isEnabled = true
}

struct AppSettings: Codable, Hashable {
    static let currentSchemaVersion = 1

    var schemaVersion = AppSettings.currentSchemaVersion
    var general = GeneralSettings()
    var capture = CaptureSettings()
    var editor = EditorSettings()
    var privacy = PrivacySettings()
    var intelligence = IntelligenceSettings()

    static let `default` = AppSettings()

    func defaultFileName(at date: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = "yyyy-MM-dd"

        let timeFormatter = DateFormatter()
        timeFormatter.locale = .current
        timeFormatter.dateFormat = "HH.mm.ss"

        let raw = capture.filenameTemplate
            .replacingOccurrences(of: "{date}", with: formatter.string(from: date))
            .replacingOccurrences(of: "{time}", with: timeFormatter.string(from: date))

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Edison Screenshot \(formatter.string(from: date)) \(timeFormatter.string(from: date))" : trimmed
    }
}

extension AppSettings {
    /// Settings saved before a section existed lack its key; that section takes its defaults
    /// instead of the whole decode failing and every setting resetting.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? defaults.schemaVersion
        general = try container.decodeIfPresent(GeneralSettings.self, forKey: .general) ?? defaults.general
        capture = try container.decodeIfPresent(CaptureSettings.self, forKey: .capture) ?? defaults.capture
        editor = try container.decodeIfPresent(EditorSettings.self, forKey: .editor) ?? defaults.editor
        privacy = try container.decodeIfPresent(PrivacySettings.self, forKey: .privacy) ?? defaults.privacy
        intelligence = try container.decodeIfPresent(IntelligenceSettings.self, forKey: .intelligence)
            ?? defaults.intelligence
    }
}
// MARK: - Tolerant decoding

/* Every section decodes field by field, falling back to that field's default. Synthesized
   Codable requires every non-optional key to be present, so a build that adds a stored
   property (say `IntelligenceSettings.isEnabled` in #82, `showMagnifierAndDimensions` in
   #25) made every older saved blob fail to decode, and SettingsStore silently returned
   `.default`: the user's settings never loaded. `decodeIfPresent` only covers a missing
   section, not a new field inside an existing one. */

private extension KeyedDecodingContainer {
    func decode<T: Decodable>(_: T.Type, forKey key: Key, default defaultValue: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? defaultValue
    }
}

extension AnnotationStyleSettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AnnotationStyleSettings.default
        color = container.decode(CodableColor.self, forKey: .color, default: defaults.color)
        lineWidth = container.decode(Double.self, forKey: .lineWidth, default: defaults.lineWidth)
        fontSize = container.decode(Double.self, forKey: .fontSize, default: defaults.fontSize)
        blurRadius = container.decode(Double.self, forKey: .blurRadius, default: defaults.blurRadius)
    }
}

extension GeneralSettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = GeneralSettings()
        launchAtLogin = container.decode(Bool.self, forKey: .launchAtLogin, default: defaults.launchAtLogin)
    }
}

extension CaptureSettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CaptureSettings()
        openEditorAfterCapture = container.decode(Bool.self, forKey: .openEditorAfterCapture, default: defaults.openEditorAfterCapture)
        rememberLastArea = container.decode(Bool.self, forKey: .rememberLastArea, default: defaults.rememberLastArea)
        showMagnifierAndDimensions = container.decode(Bool.self, forKey: .showMagnifierAndDimensions, default: defaults.showMagnifierAndDimensions)
        defaultResult = container.decode(CaptureDefaultResult.self, forKey: .defaultResult, default: defaults.defaultResult)
        defaultSaveFolderPath = try container.decodeIfPresent(String.self, forKey: .defaultSaveFolderPath)
        filenameTemplate = container.decode(String.self, forKey: .filenameTemplate, default: defaults.filenameTemplate)
    }
}

extension EditorSettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EditorSettings()
        closeAfterCopySave = container.decode(Bool.self, forKey: .closeAfterCopySave, default: defaults.closeAfterCopySave)
        rememberWindowSize = container.decode(Bool.self, forKey: .rememberWindowSize, default: defaults.rememberWindowSize)
        defaultStyle = container.decode(AnnotationStyleSettings.self, forKey: .defaultStyle, default: defaults.defaultStyle)
    }
}

extension PrivacySettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PrivacySettings()
        historyLimit = container.decode(Int.self, forKey: .historyLimit, default: defaults.historyLimit)
        retentionDays = try container.decodeIfPresent(Int.self, forKey: .retentionDays)
    }
}

extension IntelligenceSettings {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = IntelligenceSettings()
        isEnabled = container.decode(Bool.self, forKey: .isEnabled, default: defaults.isEnabled)
    }
}
