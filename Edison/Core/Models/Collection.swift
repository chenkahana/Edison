import Foundation
import UniformTypeIdentifiers

struct ItemCollection: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var accentHex: String?
    var itemIDs: [UUID]
    let createdAt: Date

    init(id: UUID = UUID(), name: String, accentHex: String? = nil, itemIDs: [UUID] = [], createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.accentHex = accentHex
        self.itemIDs = itemIDs
        self.createdAt = createdAt
    }
}

enum ClipboardItemDrag {
    static let typeIdentifier = "com.chenkahana.edison.clipboard-item-id"
    static let contentType = UTType(exportedAs: typeIdentifier, conformingTo: .data)

    static func encode(_ itemID: UUID) -> Data {
        Data(itemID.uuidString.utf8)
    }

    static func decode(_ data: Data) -> UUID? {
        guard let string = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func attach(itemID: UUID, to provider: NSItemProvider) {
        let data = encode(itemID)
        // Own-process visibility keeps external drag-out pasteboard types unchanged.
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
    }

    @discardableResult
    static func loadItemID(
        from providers: [NSItemProvider],
        completion: @escaping @Sendable (UUID?) -> Void
    ) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeIdentifier) }) else {
            return false
        }
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
            completion(data.flatMap(decode))
        }
        return true
    }
}

enum HubCollectionBarLayout {
    static let maxVisiblePills = 3

    static func visibleCollections(
        from collections: [ItemCollection],
        selectedID: UUID?,
        limit: Int = maxVisiblePills
    ) -> [ItemCollection] {
        guard limit > 0, !collections.isEmpty else { return [] }
        guard collections.count > limit else { return collections }

        var visible = Array(collections.prefix(limit))
        if let selectedID,
           !visible.contains(where: { $0.id == selectedID }),
           let selected = collections.first(where: { $0.id == selectedID }) {
            visible[limit - 1] = selected
        }
        return visible
    }
}
