import Foundation

#if canImport(Testing)
import Testing
@testable import Edison

/// Searching prepared text is only a shortcut: it has to find exactly what `localizedStandardContains` finds.
struct PreparedSearchTests {
    @Test("Prepared text matches exactly what localizedStandardContains matches")
    func matchesLikeFoundation() {
        let texts = [
            "", "a", "Invoice Total", "INVOICE", "line one\r\nline two", "tab\tseparated", "[brackets] {and} `ticks` @ZZ",
            "https://example.com/Path?q=1", "naïve café", "cafe\u{301}", "STRASSE", "straße", "ﬁle", "file",
            "שלום עולם", "שָׁלוֹם", "Hello שלום", "Привет", "日本語 text", "ｆｕｌｌ", "İstanbul", "ISTANBUL", "ıstanbul",
            "“quoted” invoice — total", "👩‍👩‍👧 family", "K kelvin", "aª", "\u{1B}[31mred\u{1B}[0m"
        ]
        let terms = [
            "a", "invoice", "INVOICE", "total", "cafe", "café", "CAFÉ", "strasse", "straße", "file", "ﬁ", "שלום", "שָׁלוֹם",
            "привет", "日本", "full", "ｆ", "istanbul", "İ", "I", "ı", "@", "`", "[", "{", "zz", "—", "👩", "👧", "k", "K",
            "ª", "red", "one", "e\u{301}", "line", "?q=1"
        ]
        for text in texts {
            let prepared = PreparedSearchText(text)
            for term in terms {
                #expect(
                    prepared.contains(PreparedSearchTerm(term)) == text.localizedStandardContains(term),
                    "\"\(term)\" in \"\(text)\""
                )
            }
        }
    }

    @Test("Languages with their own rules for the letter i don't compare bytes")
    func turkishUsesFoundation() {
        let text = "ISTANBUL"
        let term = PreparedSearchTerm("istanbul", locale: Locale(identifier: "tr_TR"))
        #expect(PreparedSearchText(text).contains(term) == text.localizedStandardContains("istanbul"))
    }

    @Test("Words found by analysis after the first search are found by the next one")
    func laterAnalysisIsSearched() {
        let engine = HistorySearchEngine()
        var image = ClipboardItem(payload: .image(ClipboardImageData(imagePath: "a.png", thumbnailPath: "a-thumb.png")))
        var note = ClipboardItem(payload: .text("Lunch at noon"))
        #expect(engine.filter(query: "receipt", in: [image, note]).isEmpty)

        var read = ClipboardIntelligence()
        read.recognizedText = "Receipt 42"
        image.intelligence = read
        var tagged = ClipboardIntelligence()
        tagged.topics = ["receipts"]
        note.intelligence = tagged
        #expect(engine.filter(query: "receipt", in: [note, image]).map(\.id) == [image.id, note.id])
    }

    @Test("Text of deleted items, and of finished searches, isn't kept")
    func dropsOldText() {
        let engine = HistorySearchEngine()
        let items = ["one", "two", "three"].map { ClipboardItem(payload: .text($0)) }
        _ = engine.filter(query: "o", in: items)
        #expect(engine.prepared.count == 3)
        _ = engine.filter(query: "o", in: Array(items.dropFirst()))
        #expect(engine.prepared.count == 2)
        #expect(engine.filter(query: "", in: items).map(\.id) == items.map(\.id))
        #expect(engine.prepared.count == 0)
    }
}
#endif
