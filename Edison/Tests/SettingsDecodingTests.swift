import Foundation
#if canImport(Testing)
import Testing
@testable import Edison

/// A saved blob from an older build must keep loading after a newer build adds stored
/// properties. Before field-by-field decoding, one missing key failed the whole decode and
/// SettingsStore silently returned defaults: the user's settings never loaded.
struct SettingsDecodingTests {
    /// The shape `edison.settings.v1` had before `IntelligenceSettings.isEnabled` (#82) and
    /// `CaptureSettings.showMagnifierAndDimensions` (#25) existed.
    private func legacyBlob() throws -> Data {
        Data("""
        {
            "schemaVersion": 1,
            "general": {"launchAtLogin": true},
            "capture": {
                "openEditorAfterCapture": true,
                "rememberLastArea": false,
                "defaultResult": "keepInHistory",
                "filenameTemplate": "Shot {date}"
            },
            "editor": {
                "closeAfterCopySave": true,
                "rememberWindowSize": false,
                "defaultStyle": {"color": {"red": 0.1, "green": 0.2, "blue": 0.3, "alpha": 1},
                                 "lineWidth": 4, "fontSize": 20, "blurRadius": 10}
            },
            "privacy": {"historyLimit": 42},
            "intelligence": {}
        }
        """.utf8)
    }

    @Test func legacyBlobKeepsSavedValues() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: legacyBlob())
        #expect(settings.general.launchAtLogin)
        #expect(settings.capture.openEditorAfterCapture)
        #expect(!settings.capture.rememberLastArea)
        #expect(settings.capture.defaultResult == .keepInHistory)
        #expect(settings.capture.filenameTemplate == "Shot {date}")
        #expect(settings.editor.closeAfterCopySave)
        #expect(settings.privacy.historyLimit == 42)
    }

    @Test func legacyBlobFillsNewFieldsWithDefaults() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: legacyBlob())
        let defaults = AppSettings.default
        #expect(settings.capture.showMagnifierAndDimensions == defaults.capture.showMagnifierAndDimensions)
        #expect(settings.intelligence.isEnabled == defaults.intelligence.isEnabled)
        #expect(settings.privacy.retentionDays == nil)
    }

    @Test func storeReturnsSavedSettingsNotDefaultsForLegacyBlob() throws {
        let suite = "SettingsDecodingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try legacyBlob(), forKey: "edison.settings.v1")

        let store = SettingsStore(defaults: defaults)
        #expect(store.current.privacy.historyLimit == 42)
        #expect(store.current.general.launchAtLogin)
    }

    @Test func unknownEnumCaseFallsBackToDefault() throws {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings.default)) as! [String: Any]
        var capture = object["capture"] as! [String: Any]
        capture["defaultResult"] = "somethingFromTheFuture"
        object["capture"] = capture
        let data = try JSONSerialization.data(withJSONObject: object)

        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.capture.defaultResult == AppSettings.default.capture.defaultResult)
    }

    @Test func roundTripStillWorks() throws {
        var settings = AppSettings.default
        settings.privacy.historyLimit = 77
        settings.capture.rememberLastArea = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}
#endif
