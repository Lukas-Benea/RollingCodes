import Foundation

public struct ProjectCollection: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let parentID: UUID?
    public let sortOrder: Int
    public let createdAt: Date
}

public struct CollectionSnapshot: Sendable, Equatable {
    public let collections: [ProjectCollection]
    public let members: [UUID: Set<UUID>]

    public init(collections: [ProjectCollection] = [], members: [UUID: Set<UUID>] = [:]) {
        self.collections = collections
        self.members = members
    }

    public func children(of parent: UUID?) -> [ProjectCollection] {
        collections.filter { $0.parentID == parent }
    }

    public func path(to id: UUID) -> [ProjectCollection] {
        let byID = Dictionary(uniqueKeysWithValues: collections.map { ($0.id, $0) })
        var cursor = byID[id]
        var visited: Set<UUID> = []
        var path: [ProjectCollection] = []
        while let collection = cursor, visited.insert(collection.id).inserted {
            path.append(collection)
            cursor = collection.parentID.flatMap { byID[$0] }
        }
        return Array(path.reversed())
    }

    public func canMove(_ id: UUID, to parent: UUID?) -> Bool {
        guard collections.contains(where: { $0.id == id }) else { return false }
        guard let parent else { return true }
        let destination = path(to: parent)
        return !destination.isEmpty && !destination.contains { $0.id == id }
    }
}

public enum CollectionError: Error, Equatable {
    case emptyName
    case missing
    case cycle
}
