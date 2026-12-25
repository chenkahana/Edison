import AppKit
import SwiftUI
import Testing
@testable import Edison

@MainActor
@Suite("Hub shortcuts, selection and search")
struct HubBehaviorTests {
    private func action(
        _ keyCode: UInt16,
        _ modifiers: NSEvent.ModifierFlags = [.command],
        typed: String,
        ignoringModifiers: String
    ) -> HubKeyAction {
        HubKeyInterception.route(HubKeyEventContext(
            keyCode: keyCode,
            modifierFlags: modifiers,
            characters: typed,
            charactersIgnoringModifiers: HubKeyInterception.shortcutCharacters(
                modifierFlags: modifiers, characters: typed, charactersIgnoringModifiers: ignoringModifiers
            )
        ))
    }

    @Test("⌘ shortcuts work on layouts that type Latin letters only with ⌘ held")
    func nonLatinLayouts() {
        #expect(action(3, typed: "f", ignoringModifiers: "כ") == .focusSearch)
        #expect(action(14, typed: "e", ignoringModifiers: "ק") == .editItem)
        #expect(action(31, typed: "o", ignoringModifiers: "щ") == .openItem)
        #expect(action(6, typed: "z", ignoringModifiers: "я") == .undo)
        #expect(action(45, [.command, .shift], typed: "n", ignoringModifiers: "מ") == .newCollection)
        // Hebrew swaps the brackets when ⌘ isn't counted.
        #expect(action(33, typed: "[", ignoringModifiers: "]") == .cycleCollection(-1))
        #expect(action(30, typed: "]", ignoringModifiers: "[") == .cycleCollection(1))
    }

    @Test("Without ⌘ the typed letter is untouched")
    func plainLetters() {
        #expect(HubKeyInterception.shortcutCharacters(
            modifierFlags: [], characters: "x", charactersIgnoringModifiers: "כ") == "כ")
        #expect(HubKeyInterception.shortcutCharacters(
            modifierFlags: [.command], characters: "", charactersIgnoringModifiers: "e") == "e")
    }

    @Test("Deleting selects the item that moved into place, or the last one")
    func selectionAfterRemoval() {
        #expect(HubFocusTarget.indexAfterRemoval(at: 0, remainingCount: 5) == 0)
        #expect(HubFocusTarget.indexAfterRemoval(at: 3, remainingCount: 5) == 3)
        #expect(HubFocusTarget.indexAfterRemoval(at: 5, remainingCount: 5) == 4)
    }

    @Test("Search ignores accents and vowel marks in both directions", arguments: [
        ("Meet at the café", "cafe"), ("Meet at the cafe", "café"), ("שָׁלוֹם", "שלום"), ("Ñandú", "nandu")
    ])
    func accents(text: String, query: String) {
        let items = [makeTextItem(text), makeTextItem("something else")]
        #expect(HistorySearchEngine().filter(query: query, in: items).map(\.id) == [items[0].id])
    }

    @Test("The match is highlighted by the same rule")
    func highlighting() {
        for (text, term, match) in [("a café b", "cafe", "café"), ("x שָׁלוֹם y", "שלום", "שָׁלוֹם")] {
            let highlighted = HubClipboardTextView.highlighted(text, matching: [term])
            let marked = highlighted.runs.filter { $0.backgroundColor != nil }.map { String(highlighted[$0.range].characters) }
            #expect(marked == [match])
        }
    }

    @Test("Every topic is found through its own menu entry", arguments: ["e-commerce", "version control", "git", "e-mail setup"])
    func topics(topic: String) {
        var item = makeTextItem("tagged")
        var intelligence = ClipboardIntelligence()
        intelligence.topics = [topic]
        item.intelligence = intelligence
        let results = HistorySearchEngine().filter(
            query: HistorySearchQuery.token(forTopic: topic), in: [item, makeTextItem("untagged")]
        )
        #expect(results.map(\.id) == [item.id])
    }
}
