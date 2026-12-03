import Foundation

/// One place that turns a base name into "name.png", so a name that already ends in ".png" is not
/// given a second one ("Shot.png.png"), and "/" and ":" can't break the path.
enum PNGFileName {
    static func make(from base: String, fallback: String = "Edison Screenshot") -> String {
        stem(from: base, fallback: fallback) + ".png"
    }

    /// The name without ".png". `NSItemProvider.suggestedName` takes this form: the receiving app adds the
    /// extension of the registered type itself, so a suggested "Shot.png" lands as "Shot.png.png".
    static func stem(from base: String, fallback: String = "Edison Screenshot") -> String {
        var name = base
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.lowercased().hasSuffix(".png") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? fallback : name
    }
}
