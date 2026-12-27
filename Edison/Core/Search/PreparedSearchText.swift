import Foundation

/// A search word, checked once per search instead of once per item.
struct PreparedSearchTerm {
    fileprivate let text: String
    /// Lowercased bytes, when comparing bytes gives the same answer as `localizedStandardContains`.
    fileprivate let ascii: [UInt8]?
    /// The word has a letter that no ASCII text can match, such as a Hebrew or Chinese one.
    fileprivate let neverInASCII: Bool

    init(_ text: String, locale: Locale = .current) {
        self.text = text
        // These languages have their own rules for the letter i, so "I" and "i" may not match.
        let hasOwnCaseRules = ["tr", "az", "lt"].contains(locale.language.languageCode?.identifier ?? "")
        ascii = hasOwnCaseRules ? nil : PreparedSearchText.lowercasedASCII(text)
        // Letters without upper and lower case. The few below U+0590, such as ª, can match a plain letter.
        neverInASCII = text.unicodeScalars.contains {
            $0.value >= 0x590 && $0.properties.generalCategory == .otherLetter
        }
    }
}

/// Text ready to be searched many times. ASCII text, which is most of what people copy, is lowercased once and
/// then compared byte by byte. Everything else is still searched with `localizedStandardContains`, so results
/// are the same either way.
struct PreparedSearchText {
    private let text: String
    private let ascii: [UInt8]?

    init(_ text: String) {
        self.text = text
        ascii = Self.lowercasedASCII(text)
    }

    func contains(_ term: PreparedSearchTerm) -> Bool {
        guard let ascii else { return text.localizedStandardContains(term.text) }
        if term.neverInASCII { return false }
        guard let word = term.ascii else { return text.localizedStandardContains(term.text) }
        return ascii.withUnsafeBytes { bytes in
            word.withUnsafeBytes { wordBytes in
                guard let start = bytes.baseAddress, let wordStart = wordBytes.baseAddress else { return false }
                return memmem(start, bytes.count, wordStart, wordBytes.count) != nil
            }
        }
    }

    /// Nil if the text has any other character.
    fileprivate static func lowercasedASCII(_ text: String) -> [UInt8]? {
        var bytes = Array(text.utf8)
        let isASCII = bytes.withUnsafeMutableBufferPointer { buffer in
            var seen: UInt8 = 0
            for index in buffer.indices {
                let byte = buffer[index]
                seen |= byte
                buffer[index] = byte &- 65 < 26 ? byte | 0x20 : byte
            }
            return seen < 0x80
        }
        return isASCII ? bytes : nil
    }
}

/// The prepared text of the items in the current search. It is a second copy of that text, so it only holds items the
/// last search looked at, and nothing once the search has no words.
final class PreparedSearchCache {
    struct Entry {
        fileprivate let payload: ClipboardPayload
        fileprivate let intelligence: ClipboardIntelligence?
        let content: [PreparedSearchText]
        let topics: [PreparedSearchText]

        fileprivate init(_ item: ClipboardItem) {
            payload = item.payload
            intelligence = item.intelligence
            topics = item.topics.map(PreparedSearchText.init)
            switch item.payload {
            case let .text(text):
                content = [PreparedSearchText(text)]
            case .fileURL:
                content = item.fileURLs.map { PreparedSearchText($0.lastPathComponent) }
            case .image:
                content = (["image screenshot"] + item.imageSearchText).map(PreparedSearchText.init)
            }
        }

        /// Analysis adds topics and recognised text to an item later, and an edited screenshot keeps its item.
        fileprivate func isCurrent(for item: ClipboardItem) -> Bool {
            payload == item.payload && intelligence == item.intelligence
        }
    }

    private var entries: [UUID: Entry] = [:]
    var count: Int { entries.count }

    /// One entry per item, in order. Entries of any other item are dropped.
    func prepare(_ items: [ClipboardItem]) -> [Entry] {
        var kept: [UUID: Entry] = [:]
        kept.reserveCapacity(items.count)
        let prepared = items.map { item in
            var entry = entries[item.id] ?? Entry(item)
            if !entry.isCurrent(for: item) { entry = Entry(item) }
            kept[item.id] = entry
            return entry
        }
        entries = kept
        return prepared
    }

    func removeAll() {
        entries = [:]
    }
}
