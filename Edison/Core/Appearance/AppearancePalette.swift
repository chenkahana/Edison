import Foundation

enum AppearanceScheme: String, Codable {
    case light, dark
}

enum AppearanceRole: String, CaseIterable, Identifiable {
    case main, accent, background, surface, text, muted, accentFill, onAccent, outline

    var id: String { rawValue }
    var title: String {
        switch self {
        case .main: return "Main"
        case .accent: return "Accent"
        case .background: return "Background"
        case .surface: return "Surface"
        case .text: return "Text"
        case .muted: return "Secondary text"
        case .accentFill: return "Button fill"
        case .onAccent: return "Button label"
        case .outline: return "Outline"
        }
    }
    static let bases: [Self] = [.background, .surface, .main]
    static let inks: [Self] = [.text, .muted, .accent, .accentFill, .onAccent, .outline]
}

struct AppearanceRGB: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    init?(hex: String) {
        let bytes = Array(hex.utf8)
        guard bytes.count == 7, bytes[0] == 35,
              bytes.dropFirst().allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    var hex: String {
        let values = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", values[0], values[1], values[2])
    }

    static let black = Self(red: 0, green: 0, blue: 0)
    static let white = Self(red: 1, green: 1, blue: 1)

    private var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: Self) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(with other: Self, fraction: Double) -> Self {
        Self(red: red + fraction * (other.red - red),
             green: green + fraction * (other.green - green),
             blue: blue + fraction * (other.blue - blue))
    }

    func nearestReadable(against bases: [Self], minimum: Double) -> Self? {
        if bases.allSatisfy({ contrast(with: $0) >= minimum }) { return self }
        for step in 1...255 {
            for target in [Self.black, Self.white] {
                // Quantize before checking since the value will be persisted in 8-bit sRGB.
                let sample = Self(hex: mixed(with: target, fraction: Double(step) / 255).hex) ?? target
                if bases.allSatisfy({ sample.contrast(with: $0) >= minimum }) { return sample }
            }
        }
        return nil
    }
}

struct AppearancePalette: Codable, Equatable {
    let scheme: AppearanceScheme
    var normal: [String: String]
    var increased: [String: String]

    func rgb(_ role: AppearanceRole, increasedContrast: Bool = false) -> AppearanceRGB? {
        let hex = increasedContrast ? (increased[role.rawValue] ?? normal[role.rawValue]) : normal[role.rawValue]
        return hex.flatMap(AppearanceRGB.init(hex:))
    }

    func problems(increasedContrast: Bool) -> [String] {
        guard Set(normal.keys) == Set(AppearanceRole.allCases.map(\.rawValue)),
              !increasedContrast || Set(increased.keys) == Set(AppearanceRole.inks.map(\.rawValue)),
              AppearanceRole.allCases.allSatisfy({ rgb($0, increasedContrast: increasedContrast) != nil }) else {
            return ["Enter every color as opaque #RRGGBB."]
        }
        let prefix = increasedContrast ? "Increase Contrast: " : ""
        let anchors = AppearanceRole.bases.compactMap { role in rgb(role).map { (role, $0) } }
        var failures: [String] = []
        let nativeInk: AppearanceRGB = scheme == .dark ? .white : .black
        for (role, color) in anchors where nativeInk.contrast(with: color) < 7 {
            failures.append("\(role.title) must be \(scheme == .dark ? "darker" : "lighter") for native \(scheme.rawValue) controls.")
        }
        for (role, threshold) in [(.text, 7.0), (.muted, increasedContrast ? 7 : 4.5),
                                  (.accent, increasedContrast ? 7 : 4.5),
                                  (.outline, increasedContrast ? 4.5 : 3), (.accentFill, 3)] as [(AppearanceRole, Double)] {
            guard let ink = rgb(role, increasedContrast: increasedContrast) else { continue }
            for (base, color) in anchors where ink.contrast(with: color) < threshold {
                failures.append("\(prefix)\(role.title) needs more contrast against \(base.title.lowercased()).")
            }
        }
        if let fill = rgb(.accentFill, increasedContrast: increasedContrast),
           let label = rgb(.onAccent, increasedContrast: increasedContrast),
           fill.contrast(with: label) < (increasedContrast ? 7 : 4.5) {
            failures.append("\(prefix)Button label needs more contrast against the button fill.")
        }
        return failures
    }

    static func custom(scheme: AppearanceScheme, colors: [String: String]) -> (palette: Self?, problems: [String]) {
        var candidate = Self(scheme: scheme, normal: colors, increased: [:])
        let problems = candidate.problems(increasedContrast: false)
        guard problems.isEmpty else { return (nil, problems) }
        let bases = AppearanceRole.bases.compactMap { candidate.rgb($0) }
        for role in AppearanceRole.inks where role != .onAccent {
            let floor = role == .outline ? 4.5 : 7.0
            guard let high = candidate.rgb(role)?.nearestReadable(against: bases, minimum: floor) else {
                return (nil, ["No Increase Contrast color works for \(role.title.lowercased())."])
            }
            candidate.increased[role.rawValue] = high.hex
        }
        guard let fill = candidate.rgb(.accentFill, increasedContrast: true),
              let label = candidate.rgb(.onAccent)?.nearestReadable(against: [fill], minimum: 7) else {
            return (nil, ["No Increase Contrast button label works against its fill."])
        }
        candidate.increased[AppearanceRole.onAccent.rawValue] = label.hex
        candidate.normal = colors.compactMapValues { AppearanceRGB(hex: $0)?.hex }
        let highProblems = candidate.problems(increasedContrast: true)
        return highProblems.isEmpty ? (candidate, []) : (nil, highProblems)
    }
}

struct AppearancePreset: Decodable, Identifiable {
    let id: String
    let name: String
    let note: String
    let palette: AppearancePalette

    private enum CodingKeys: String, CodingKey { case id, name, note }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(String.self, forKey: .id)
        name = try data.decode(String.self, forKey: .name)
        note = try data.decode(String.self, forKey: .note)
        palette = try AppearancePalette(from: decoder)
    }
}

struct AppearanceCatalog: Decodable {
    let schemaVersion: Int
    let catalogVersion: String
    let sourceSHA256: String
    let colorSpace: String
    let presets: [AppearancePreset]

    static let bundled: Self? = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let name = "catalog.generated"
        guard let url = bundle.url(forResource: name, withExtension: "json")
            ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "Resources"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Self.self, from: data),
              catalog.schemaVersion == 1, catalog.colorSpace == "sRGB",
              catalog.presets.count >= 6, Set(catalog.presets.map(\.id)).count == catalog.presets.count,
              catalog.presets.allSatisfy({ $0.palette.problems(increasedContrast: false).isEmpty
                  && $0.palette.problems(increasedContrast: true).isEmpty }) else { return nil }
        return catalog
    }()
}
