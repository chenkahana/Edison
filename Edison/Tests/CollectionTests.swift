import Foundation
#if canImport(AppKit)
import AppKit
#endif
import UniformTypeIdentifiers

#if canImport(Testing)
import Testing
@testable import Edison

struct CollectionTests {
    @MainActor
    private func makeIsolatedAppState() -> (appState: AppState, cleanup: () -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EdisonCollectionTests-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(storageDirectory: dir)
        let appState = AppState(enableRuntimeServices: false, historyStore: store)
        return (appState, { try? FileManager.default.removeItem(at: dir) })
    }

    @MainActor
    @Test("Creating collections trims whitespace, rejects duplicates case-insensitively, and selects new collection")
    func createAndDeduplicateCollections() {
        let (appState, cleanup) = makeIsolatedAppState()
        defer { cleanup() }

        appState.createCollection(named: "   ")
        #expect(appState.collections.isEmpty)

        appState.createCollection(named: "  Work  ")
        #expect(appState.collections.count == 1)
        #expect(appState.collections[0].name == "Work")
        #expect(appState.selectedCollectionID == appState.collections[0].id)

        appState.createCollection(named: "work")
        #expect(appState.collections.count == 1)

        appState.createCollection(named: "Personal")
        #expect(appState.collections.map(\.name) == ["Personal", "Work"])
        #expect(appState.selectedCollectionID == appState.collections[0].id)

        appState.createCollection(named: " WORK ")
        #expect(appState.collections.map(\.name) == ["Personal", "Work"])
        #expect(appState.selectedCollectionID == appState.collections[1].id, "A taken name opens the collection that has it")
    }

    @MainActor
    @Test("Assign, idempotent add, toggle, and indexed keyboard toggle work cleanly")
    func assignAndToggleMembership() {
        let (appState, cleanup) = makeIsolatedAppState()
        defer { cleanup() }

        appState.createCollection(named: "First")
        appState.createCollection(named: "Second")
        let secondID = appState.collections[0].id
        let firstID = appState.collections[1].id
        let itemID = UUID()

        appState.addItem(itemID, toCollection: firstID)
        appState.addItem(itemID, toCollection: firstID)
        #expect(appState.collectionContains(itemID, collectionID: firstID))
        #expect(appState.collections[1].itemIDs == [itemID])

        #expect(appState.toggleItem(itemID, inCollectionAt: 0) == true)
        #expect(appState.collectionContains(itemID, collectionID: secondID))

        #expect(appState.toggleItem(itemID, inCollectionAt: 0) == true)
        #expect(!appState.collectionContains(itemID, collectionID: secondID))

        #expect(appState.toggleItem(itemID, inCollectionAt: -1) == false)
        #expect(appState.toggleItem(itemID, inCollectionAt: 9) == false)
    }

    @MainActor
    @Test("Deleting a selected collection clears the active filter")
    func deleteSelectedCollectionClearsFilter() {
        let (appState, cleanup) = makeIsolatedAppState()
        defer { cleanup() }

        appState.createCollection(named: "Temp")
        let id = appState.collections[0].id
        #expect(appState.selectedCollectionID == id)

        appState.deleteCollection(id: id)
        #expect(appState.collections.isEmpty)
        #expect(appState.selectedCollectionID == nil)
    }

    @MainActor
    @Test("Cycling selected collection steps through All Items and collections with wrap-around")
    func cycleSelectedCollection() {
        let (appState, cleanup) = makeIsolatedAppState()
        defer { cleanup() }

        appState.cycleSelectedCollection(delta: 1)
        #expect(appState.selectedCollectionID == nil)

        appState.createCollection(named: "Alpha")
        appState.createCollection(named: "Beta")
        let betaID = appState.collections[0].id
        let alphaID = appState.collections[1].id

        appState.selectedCollectionID = nil
        appState.cycleSelectedCollection(delta: 1)
        #expect(appState.selectedCollectionID == betaID)

        appState.cycleSelectedCollection(delta: 1)
        #expect(appState.selectedCollectionID == alphaID)

        appState.cycleSelectedCollection(delta: 1)
        #expect(appState.selectedCollectionID == nil)

        appState.cycleSelectedCollection(delta: -1)
        #expect(appState.selectedCollectionID == alphaID)

        appState.cycleSelectedCollection(delta: -1)
        #expect(appState.selectedCollectionID == betaID)
    }

    @Test("ClipboardItemDrag round-trips item UUID through NSItemProvider and rejects unrelated providers")
    func dragPayloadRoundTrip() async {
        let itemID = UUID()
        let provider = NSItemProvider()
        ClipboardItemDrag.attach(itemID: itemID, to: provider)

        let decoded: UUID? = await withCheckedContinuation { continuation in
            let accepted = ClipboardItemDrag.loadItemID(from: [provider]) { loadedID in
                continuation.resume(returning: loadedID)
            }
            #expect(accepted)
        }
        #expect(decoded == itemID)

        let unrelated = NSItemProvider(object: "plain string" as NSString)
        let rejected = ClipboardItemDrag.loadItemID(from: [unrelated]) { _ in }
        #expect(!rejected)

        #expect(ClipboardItemDrag.decode(Data("not-a-uuid".utf8)) == nil)
    }

    @MainActor
    @Test("dragItemProvider preserves external paste representations and attaches internal item ID")
    func dragItemProviderIncludesInternalIdentifier() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EdisonDragProviderTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordinator = ClipboardCoordinator(
            historyStore: HistoryStore(storageDirectory: dir),
            clipboardMonitor: ClipboardMonitor()
        )
        let textItem = makeTextItem("hello collection")
        let textProvider = coordinator.dragItemProvider(for: textItem)
        #expect(textProvider.hasItemConformingToTypeIdentifier(NSPasteboard.PasteboardType.string.rawValue))
        #expect(textProvider.hasItemConformingToTypeIdentifier(ClipboardItemDrag.typeIdentifier))

        let loadedID: UUID? = await withCheckedContinuation { continuation in
            let accepted = ClipboardItemDrag.loadItemID(from: [textProvider]) { id in
                continuation.resume(returning: id)
            }
            #expect(accepted)
        }
        #expect(loadedID == textItem.id)

        let fileItem = ClipboardItem(payload: .fileURL(URL(fileURLWithPath: "/tmp/example.txt")))
        let fileProvider = coordinator.dragItemProvider(for: fileItem)
        #expect(fileProvider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        #expect(fileProvider.hasItemConformingToTypeIdentifier(ClipboardItemDrag.typeIdentifier))
    }

    @Test("HubCollectionBarLayout caps visible pills and keeps an overflow selected collection visible")
    func collectionBarLayoutKeepsSelectedVisible() {
        let items = (1...5).map { ItemCollection(name: "C\($0)") }

        let defaultVisible = HubCollectionBarLayout.visibleCollections(from: items, selectedID: nil, limit: 3)
        #expect(defaultVisible.map(\.name) == ["C1", "C2", "C3"])

        let overflowSelected = HubCollectionBarLayout.visibleCollections(from: items, selectedID: items[4].id, limit: 3)
        #expect(overflowSelected.map(\.name) == ["C1", "C2", "C5"])

        let smallList = HubCollectionBarLayout.visibleCollections(from: Array(items.prefix(2)), selectedID: items[1].id, limit: 3)
        #expect(smallList.map(\.name) == ["C1", "C2"])
    }

    @Test("Collection keyboard shortcuts resolve cleanly without colliding with quick-paste or confirm")
    func collectionKeyboardShortcuts() {
        #expect(HubWindowAccessor.collectionAssignmentIndex(keyCode: 18, modifierFlags: [.command, .option]) == 0)
        #expect(HubWindowAccessor.collectionAssignmentIndex(keyCode: 25, modifierFlags: [.command, .option]) == 8)
        #expect(HubWindowAccessor.collectionAssignmentIndex(keyCode: 18, modifierFlags: [.command]) == nil)
        #expect(HubWindowAccessor.collectionAssignmentIndex(keyCode: 18, modifierFlags: [.command, .shift]) == nil)
        #expect(HubWindowAccessor.collectionAssignmentIndex(keyCode: 0, modifierFlags: [.command, .option]) == nil)

        #expect(HubWindowAccessor.collectionCycleDelta(charactersIgnoringModifiers: "[", modifierFlags: [.command]) == -1)
        #expect(HubWindowAccessor.collectionCycleDelta(charactersIgnoringModifiers: "]", modifierFlags: [.command]) == 1)
        #expect(HubWindowAccessor.collectionCycleDelta(charactersIgnoringModifiers: "[", modifierFlags: []) == nil)

        #expect(HubWindowAccessor.isNewCollectionShortcut(charactersIgnoringModifiers: "N", modifierFlags: [.command, .shift]))
        #expect(!HubWindowAccessor.isNewCollectionShortcut(charactersIgnoringModifiers: "n", modifierFlags: [.command]))
    }
}
#elseif canImport(XCTest)
import XCTest
@testable import Edison

final class CollectionTests: XCTestCase {
    @MainActor
    private func makeIsolatedAppState() -> (appState: AppState, cleanup: () -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EdisonCollectionTests-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(storageDirectory: dir)
        let appState = AppState(enableRuntimeServices: false, historyStore: store)
        return (appState, { try? FileManager.default.removeItem(at: dir) })
    }

    @MainActor
    func testCreateAssignToggleAndCycleCollections() {
        let (appState, cleanup) = makeIsolatedAppState()
        defer { cleanup() }

        appState.createCollection(named: "  Work  ")
        appState.createCollection(named: "work")
        XCTAssertEqual(appState.collections.count, 1)

        appState.createCollection(named: "Personal")
        let itemID = UUID()
        XCTAssertTrue(appState.toggleItem(itemID, inCollectionAt: 0))
        XCTAssertTrue(appState.collectionContains(itemID, collectionID: appState.collections[0].id))
        XCTAssertTrue(appState.toggleItem(itemID, inCollectionAt: 0))
        XCTAssertFalse(appState.collectionContains(itemID, collectionID: appState.collections[0].id))
        XCTAssertFalse(appState.toggleItem(itemID, inCollectionAt: 5))

        appState.selectedCollectionID = nil
        appState.cycleSelectedCollection(delta: 1)
        XCTAssertEqual(appState.selectedCollectionID, appState.collections[0].id)
        appState.cycleSelectedCollection(delta: -1)
        XCTAssertNil(appState.selectedCollectionID)
    }

    func testDragLayoutAndShortcuts() {
        let itemID = UUID()
        let encoded = ClipboardItemDrag.encode(itemID)
        XCTAssertEqual(ClipboardItemDrag.decode(encoded), itemID)

        let items = (1...5).map { ItemCollection(name: "C\($0)") }
        let visible = HubCollectionBarLayout.visibleCollections(from: items, selectedID: items[4].id, limit: 3)
        XCTAssertEqual(visible.map(\.name), ["C1", "C2", "C5"])

        XCTAssertEqual(HubWindowAccessor.collectionAssignmentIndex(keyCode: 18, modifierFlags: [.command, .option]), 0)
        XCTAssertNil(HubWindowAccessor.collectionAssignmentIndex(keyCode: 18, modifierFlags: [.command]))
        XCTAssertEqual(HubWindowAccessor.collectionCycleDelta(charactersIgnoringModifiers: "]", modifierFlags: [.command]), 1)
        XCTAssertTrue(HubWindowAccessor.isNewCollectionShortcut(charactersIgnoringModifiers: "n", modifierFlags: [.command, .shift]))
    }
}
#endif
