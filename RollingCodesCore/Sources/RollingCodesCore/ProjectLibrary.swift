import Foundation
import CSQLite

public struct LibraryProject: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var path: String
    public var bookmark: Data?
    public var identity: String
    public var type: String
    public var language: String
    public var framework: String
    public var ide: String
    // nil preserves the legacy suggestion, and an empty override explicitly uses the project-type default.
    public var ideOverride: String?
    public var xcodeTarget: String?
    public var sqlTarget: String?
    public var importedAt: Date = Date()
    public var lastOpened: Date?
    public var favorite = false
    public var reachable = true
    public var git = false
    public var confidence: Double
    public init(name: String, path: String, identity: String, type: String, language: String, framework: String, ide: String, confidence: Double) {
        self.name = name; self.path = path; self.identity = identity; self.type = type
        self.language = language; self.framework = framework; self.ide = ide; self.confidence = confidence
    }
    public func matches(_ query: String) -> Bool {
        query.isEmpty || [name, path, type, language, framework, ide].contains { $0.localizedStandardContains(query) }
    }
}

public enum LibraryError: LocalizedError {
    case database(String), duplicate, unsupportedVersion
    public var errorDescription: String? {
        switch self {
        case .database(let message): return message
        case .duplicate: return "This folder is already in the library."
        case .unsupportedVersion: return "This library was created by a newer version of Rolling Codes."
        }
    }
}

/// Only writes metadata to the supplied SQLite database; never mutates project folders.
public actor ProjectRepository {
    private var database: OpaquePointer?
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open library"
            sqlite3_close(db); throw LibraryError.database(message)
        }
        sqlite3_busy_timeout(db, 2000)
        do {
            try Self.migrate(db)
            database = db
        } catch {
            sqlite3_close(db)
            throw error
        }
    }

    private static func migrate(_ db: OpaquePointer?) throws {
        func execute(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw LibraryError.database(String(cString: sqlite3_errmsg(db)))
            }
        }

        try execute("PRAGMA foreign_keys = ON")
        var versionStatement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &versionStatement, nil) == SQLITE_OK,
              sqlite3_step(versionStatement) == SQLITE_ROW else {
            sqlite3_finalize(versionStatement)
            throw LibraryError.database(String(cString: sqlite3_errmsg(db)))
        }
        let version = sqlite3_column_int(versionStatement, 0)
        sqlite3_finalize(versionStatement)
        if version == 3 { return }
        guard version < 3 else { throw LibraryError.unsupportedVersion }

        try execute("BEGIN IMMEDIATE")
        do {
            try execute("""
                CREATE TABLE IF NOT EXISTS projects (
                    id TEXT PRIMARY KEY, identity TEXT NOT NULL UNIQUE, payload BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS collections (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    parent_id TEXT REFERENCES collections(id),
                    sort_order INTEGER NOT NULL,
                    created_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS collection_children ON collections(parent_id, sort_order);
                CREATE TABLE IF NOT EXISTS collection_members (
                    collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                    project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
                    PRIMARY KEY (collection_id, project_id)
                );
                CREATE INDEX IF NOT EXISTS project_memberships ON collection_members(project_id);
                CREATE TABLE IF NOT EXISTS watched_folders (
                    id TEXT PRIMARY KEY NOT NULL, path TEXT NOT NULL UNIQUE, payload TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS discovery_candidates (
                    folder_id TEXT NOT NULL REFERENCES watched_folders(id) ON DELETE CASCADE,
                    relative_path TEXT NOT NULL,
                    identity TEXT NOT NULL UNIQUE,
                    path TEXT NOT NULL UNIQUE,
                    payload TEXT NOT NULL,
                    PRIMARY KEY (folder_id, relative_path)
                );
                CREATE TABLE IF NOT EXISTS discovery_ignored (
                    path TEXT PRIMARY KEY NOT NULL, identity TEXT NOT NULL
                );
                PRAGMA user_version = 3;
                """)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    deinit { sqlite3_close(database) }
    public func all() throws -> [LibraryProject] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT payload FROM projects", -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        var result: [LibraryProject] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw failure() }
            result.append(try JSONDecoder().decode(LibraryProject.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))))
        }
    }
    public func save(_ project: LibraryProject) throws {
        let data = try JSONEncoder().encode(project)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "INSERT INTO projects(id,identity,payload) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET identity=excluded.identity,payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, project.id.uuidString, -1, transient)
        sqlite3_bind_text(statement, 2, project.identity, -1, transient)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32(data.count), transient) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            if sqlite3_errcode(database) == SQLITE_CONSTRAINT { throw LibraryError.duplicate }
            throw failure()
        }
    }
    public func remove(id: UUID) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "DELETE FROM projects WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }
    public func update(id: UUID, _ change: @Sendable (inout LibraryProject) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT payload FROM projects WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw failure() }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        let current = try JSONDecoder().decode(LibraryProject.self, from: data)
        var project = current
        change(&project)
        if project != current { try save(project) }
    }

    public func recordSuccessfulOpen(id: UUID, at date: Date = Date()) throws {
        try update(id: id) { project in
            project.lastOpened = max(project.lastOpened ?? .distantPast, date)
        }
    }
    private func failure() -> LibraryError { .database(String(cString: sqlite3_errmsg(database))) }
}

public struct LibraryQuery: Equatable, Sendable {
    public var text = ""
    public var language = ""
    public var type = ""
    public var ide = ""
    public var reachable: Bool?
    public var favoritesOnly = false
    public var recentsOnly = false
    public var sort = "name"
    public init() {}
    public func apply(to projects: [LibraryProject]) -> [LibraryProject] {
        projects.filter {
            $0.matches(text) && (!recentsOnly || $0.lastOpened != nil)
            && (!favoritesOnly || $0.favorite)
            && (language.isEmpty || $0.language == language)
            && (type.isEmpty || $0.type == type) && (ide.isEmpty || $0.ide == ide)
            && (reachable == nil || $0.reachable == reachable)
        }.sorted {
            switch sort {
            case "opened": return ($0.lastOpened ?? .distantPast) == ($1.lastOpened ?? .distantPast) ? $0.name < $1.name : ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast)
            case "added": return $0.importedAt == $1.importedAt ? $0.name < $1.name : $0.importedAt > $1.importedAt
            case "type": return $0.type == $1.type ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.type < $1.type
            default: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }
}

extension ProjectRepository {
    public func collectionSnapshot() throws -> CollectionSnapshot {
        var collections: [ProjectCollection] = []
        try metadataStatement("""
            SELECT id, name, parent_id, sort_order, created_at FROM collections ORDER BY sort_order, id
            """) { statement in
            let id = try Self.collectionID(statement, column: 0)
            let name = String(cString: sqlite3_column_text(statement, 1))
            let parent = try sqlite3_column_type(statement, 2) == SQLITE_NULL
                ? nil : Self.collectionID(statement, column: 2)
            collections.append(ProjectCollection(
                id: id, name: name, parentID: parent, sortOrder: Int(sqlite3_column_int64(statement, 3)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
            ))
        }
        var members: [UUID: Set<UUID>] = [:]
        try metadataStatement("SELECT collection_id, project_id FROM collection_members") { statement in
            let collection = try Self.collectionID(statement, column: 0)
            let project = try Self.collectionID(statement, column: 1)
            members[collection, default: []].insert(project)
        }
        return CollectionSnapshot(collections: collections, members: members)
    }

    public func createCollection(name: String, parent: UUID? = nil) throws -> UUID {
        let id = UUID()
        let name = try Self.validCollectionName(name)
        try metadataTransaction {
            try requireCollection(parent)
            try metadataStatement("""
                INSERT INTO collections(id, name, parent_id, sort_order, created_at)
                VALUES (?, ?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM collections), ?)
                """, [id.uuidString, name, parent?.uuidString, String(Date().timeIntervalSince1970)])
        }
        return id
    }

    public func renameCollection(_ id: UUID, name: String) throws {
        let name = try Self.validCollectionName(name)
        try metadataStatement("UPDATE collections SET name = ? WHERE id = ?", [name, id.uuidString])
        guard sqlite3_changes(database) != 0 else { throw CollectionError.missing }
    }

    public func moveCollection(_ id: UUID, into parent: UUID?) throws {
        try metadataTransaction {
            let snapshot = try collectionSnapshot()
            guard let collection = snapshot.collections.first(where: { $0.id == id }),
                  parent == nil || snapshot.collections.contains(where: { $0.id == parent }) else {
                throw CollectionError.missing
            }
            guard snapshot.canMove(id, to: parent) else { throw CollectionError.cycle }
            guard collection.parentID != parent else { return }
            try metadataStatement("""
                UPDATE collections SET parent_id = ?,
                    sort_order = (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM collections)
                WHERE id = ?
                """, [parent?.uuidString, id.uuidString])
        }
    }

    public func deleteCollection(_ id: UUID) throws {
        try metadataTransaction {
            // Promote immediate children to the deleted collection's parent.
            try metadataStatement("""
                UPDATE collections SET parent_id = (SELECT parent_id FROM collections WHERE id = ?)
                WHERE parent_id = ?
                """, [id.uuidString, id.uuidString])
            try metadataStatement("DELETE FROM collections WHERE id = ?", [id.uuidString])
        }
    }

    public func setMembership(project: UUID, collection: UUID, included: Bool) throws {
        let ids = [collection.uuidString, project.uuidString]
        if included {
            try metadataStatement("""
                INSERT INTO collection_members(collection_id, project_id)
                VALUES (?, ?) ON CONFLICT(collection_id, project_id) DO NOTHING
                """, ids)
        } else {
            try metadataStatement("""
                DELETE FROM collection_members WHERE collection_id = ? AND project_id = ?
                """, ids)
        }
    }

    private func requireCollection(_ id: UUID?) throws {
        guard let id else { return }
        var found = false
        try metadataStatement("SELECT 1 FROM collections WHERE id = ?", [id.uuidString]) { _ in
            found = true
        }
        guard found else { throw CollectionError.missing }
    }

    private static func validCollectionName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw CollectionError.emptyName }
        return name
    }

    private static func collectionID(_ statement: OpaquePointer?, column: Int32) throws -> UUID {
        guard let text = sqlite3_column_text(statement, column),
              let id = UUID(uuidString: String(cString: text)) else {
            throw CollectionError.missing
        }
        return id
    }

    private func metadataTransaction<T>(_ operation: () throws -> T) throws -> T {
        try metadataStatement("BEGIN IMMEDIATE")
        do {
            let result = try operation()
            try metadataStatement("COMMIT")
            return result
        } catch {
            try? metadataStatement("ROLLBACK")
            throw error
        }
    }

    private func metadataStatement(
        _ sql: String, _ values: [String?] = [], onRow: (OpaquePointer?) throws -> Void = { _ in }
    ) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status = value.map { sqlite3_bind_text(statement, index, $0, -1, transient) }
                ?? sqlite3_bind_null(statement, index)
            guard status == SQLITE_OK else { throw failure() }
        }
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            try onRow(statement)
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw failure() }
    }
}

extension ProjectRepository {
    public func watchedFolders() throws -> [WatchedFolder] {
        var result: [WatchedFolder] = []
        try metadataStatement("SELECT payload FROM watched_folders ORDER BY path") { row in
            result.append(try Self.decodeMetadata(WatchedFolder.self, row: row, column: 0))
        }
        return result
    }

    public func addWatchedFolder(_ folder: WatchedFolder) throws {
        try metadataTransaction {
            guard try !watchedFolders().contains(where: { $0.path == folder.path }) else {
                throw DiscoveryError.alreadyWatched
            }
            try writeWatchedFolder(folder)
        }
    }

    public func editWatchedFolder(_ id: UUID, _ change: @Sendable (inout WatchedFolder) -> Void) throws {
        guard var current = try watchedFolders().first(where: { $0.id == id }) else { return }
        change(&current)
        try metadataTransaction {
            try writeWatchedFolder(current)
            for pending in try pendingDiscoveries() where pending.folderID == id {
                if DiscoveryPaths.excluded(pending.candidate.relativePath, rules: current.exclusions) {
                    try removePending(pending)
                }
            }
        }
    }

    public func deleteWatchedFolder(_ id: UUID) throws {
        try metadataStatement("DELETE FROM watched_folders WHERE id = ?", [id.uuidString])
    }

    public func reconnectWatchedFolder(_ id: UUID, to replacement: WatchedFolder) throws {
        try metadataTransaction {
            guard var folder = try watchedFolders().first(where: { $0.id == id }) else { return }
            guard try !watchedFolders().contains(where: { $0.id != id && $0.path == replacement.path }) else {
                throw DiscoveryError.alreadyWatched
            }
            if folder.path != replacement.path {
                folder.discoveredPaths.removeAll()
                folder.lastSuccess = nil
                try metadataStatement("DELETE FROM discovery_candidates WHERE folder_id = ?", [id.uuidString])
            }
            folder.path = replacement.path
            folder.bookmark = replacement.bookmark
            folder.status = .waiting
            try writeWatchedFolder(folder)
        }
    }

    public func setDiscoveryFailure(_ previous: WatchedFolder, status: DiscoveryStatus) throws {
        try metadataTransaction {
            guard var folder = try watchedFolders().first(where: { $0.id == previous.id }),
                  !folder.paused, folder.path == previous.path, folder.bookmark == previous.bookmark else { return }
            folder.status = status
            try writeWatchedFolder(folder)
            if status == .unavailable {
                for project in try all() where project.reachable && DiscoveryPaths.contains(folder.path, project.path) {
                    try update(id: project.id) { $0.reachable = false }
                }
            }
        }
    }

    public func pendingDiscoveries() throws -> [PendingDiscovery] {
        var result: [PendingDiscovery] = []
        try metadataStatement("SELECT folder_id, payload FROM discovery_candidates ORDER BY path") { row in
            result.append(PendingDiscovery(folderID: try Self.collectionID(row, column: 0),
                candidate: try Self.decodeMetadata(DiscoveryCandidate.self, row: row, column: 1)))
        }
        return result
    }

    public func ignoredDiscoveries() throws -> [IgnoredDiscovery] {
        var ignored: [IgnoredDiscovery] = []
        try metadataStatement("SELECT path, identity FROM discovery_ignored ORDER BY path") { row in
            ignored.append(IgnoredDiscovery(path: String(cString: sqlite3_column_text(row, 0)),
                                            identity: String(cString: sqlite3_column_text(row, 1))))
        }
        return ignored
    }

    public func ignoreDiscovery(_ project: LibraryProject) throws {
        try metadataTransaction {
            try metadataStatement("""
                INSERT INTO discovery_ignored(path, identity) VALUES (?, ?)
                ON CONFLICT(path) DO UPDATE SET identity = excluded.identity
                """, [project.path, project.identity])
            try discardCandidates(matching: project)
        }
    }

    public func unignoreDiscovery(path: String) throws {
        try metadataStatement("DELETE FROM discovery_ignored WHERE path = ?", [path])
    }

    public func importManually(_ project: LibraryProject) throws {
        try metadataTransaction {
            let known = try all()
            guard !known.contains(where: { $0.identity == project.identity || $0.path == project.path }) else {
                throw LibraryError.duplicate
            }
            try save(project)
            try discardCandidates(matching: project)
        }
    }

    /// Import a completed project atomically with its optional virtual collection.
    /// Discovery may already have registered the same folder between publication and import.
    public func importProvisioned(_ project: LibraryProject, collectionID: UUID?) throws -> LibraryProject {
        try metadataTransaction {
            let known = try all()
            let imported: LibraryProject
            if let existing = known.first(where: { $0.identity == project.identity }) {
                guard !known.contains(where: { $0.path == project.path && $0.id != existing.id }) else {
                    throw LibraryError.duplicate
                }
                var merged = existing
                merged.path = project.path
                merged.bookmark = project.bookmark ?? existing.bookmark
                merged.reachable = true
                merged.git = project.git
                try save(merged)
                imported = merged
            } else {
                guard !known.contains(where: { $0.path == project.path }) else { throw LibraryError.duplicate }
                try save(project)
                imported = project
            }
            if let collectionID {
                try requireCollection(collectionID)
                try setMembership(project: imported.id, collection: collectionID, included: true)
            }
            try discardCandidates(matching: project)
            return imported
        }
    }

    public func approveDiscovery(_ pending: PendingDiscovery, checked: DiscoveryCandidate) throws {
        try metadataTransaction {
            let folder = try watchedFolders().first { $0.id == pending.folderID }
            guard let folder, !DiscoveryPaths.excluded(checked.relativePath, rules: folder.exclusions),
                  try pendingDiscoveries().contains(where: { $0.id == pending.id
                      && $0.candidate.project.identity == checked.project.identity }) else { return }
            let known = try all()
            if let same = known.first(where: { $0.identity == checked.project.identity }) {
                try restoreLocation(of: same, using: checked.project)
            } else if let conflict = known.first(where: { $0.path == checked.project.path }) {
                guard !conflict.reachable else { throw DiscoveryError.projectPathInUse }
                try restoreLocation(of: conflict, using: checked.project, replacingIdentity: true)
            } else {
                try save(checked.project)
            }
            try discardCandidates(matching: checked.project)
        }
    }

    public func applyDiscovery(
        folder previous: WatchedFolder, resolved: WatchedFolder, scan: DiscoveryScan,
        stable: [DiscoveryCandidate], availability: [DiscoveryAvailability], at date: Date = Date()
    ) throws -> DiscoveryCommit {
        var result = DiscoveryCommit()
        try metadataTransaction {
            guard var folder = try watchedFolders().first(where: { $0.id == previous.id }),
                  !folder.paused, folder.mode == previous.mode, folder.exclusions == previous.exclusions,
                  folder.path == previous.path, folder.bookmark == previous.bookmark else { return }

            folder.path = resolved.path
            folder.bookmark = resolved.bookmark
            folder.status = scan.partial ? .partial : .completed
            if !scan.partial { folder.lastSuccess = date }
            let candidatesByPath = Set(scan.candidates.map(\.relativePath))
            if !scan.partial {
                folder.discoveredPaths = folder.discoveredPaths.filter { path in
                    !scan.inspectedPaths.contains(path)
                        && !scan.coverage.contains { DiscoveryPaths.contains($0, path) }
                }
                for pending in try pendingDiscoveries() where pending.folderID == folder.id {
                    let path = pending.candidate.relativePath
                    let wasScanned = scan.inspectedPaths.contains(path)
                        || scan.coverage.contains { DiscoveryPaths.contains($0, path) }
                    if wasScanned && !candidatesByPath.contains(path) { try removePending(pending) }
                }
            }
            folder.discoveredPaths.formUnion(candidatesByPath)
            try writeWatchedFolder(folder)

            for check in availability {
                try update(id: check.project.id) {
                    guard $0.path == check.project.path, $0.identity == check.project.identity,
                          $0.bookmark == check.project.bookmark else { return }
                    $0.reachable = check.reachable
                }
            }

            let projects = try all()
            var byIdentity = Dictionary(uniqueKeysWithValues: projects.map { ($0.identity, $0) })
            var byPath = Dictionary(projects.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            var queued = try pendingDiscoveries()
            let exclusions = try ignoredDiscoveries()
            let ignoredIdentities = Set(exclusions.map(\.identity))
            let ignoredPaths = Set(exclusions.map(\.path))
            for candidate in stable {
                let project = candidate.project
                if let existing = byIdentity[project.identity] {
                    if let previousPath = byPath[project.path], previousPath.id != existing.id { continue }
                    try restoreLocation(of: existing, using: project)
                    byPath.removeValue(forKey: existing.path)
                    var restored = existing
                    restored.path = project.path
                    restored.reachable = true
                    byPath[project.path] = restored
                    byIdentity[project.identity] = restored
                    try discardCandidates(matching: project)
                    continue
                }
                guard !ignoredPaths.contains(project.path), !ignoredIdentities.contains(project.identity) else { continue }
                if folder.mode == .automatic, candidate.reliable, byPath[project.path] == nil {
                    try save(project)
                    byIdentity[project.identity] = project
                    byPath[project.path] = project
                    try discardCandidates(matching: project)
                    result.added.append(project.name)
                } else {
                    let match = queued.firstIndex {
                        $0.candidate.project.identity == project.identity || $0.candidate.project.path == project.path
                            || ($0.folderID == folder.id && $0.candidate.relativePath == candidate.relativePath)
                    }
                    if let match, queued[match].folderID != folder.id { continue }
                    if let match { try removePending(queued.remove(at: match)) }
                    try metadataStatement("""
                        INSERT OR IGNORE INTO discovery_candidates(folder_id, relative_path, identity, path, payload)
                        VALUES (?, ?, ?, ?, ?)
                        """, [folder.id.uuidString, candidate.relativePath, project.identity, project.path,
                              try Self.encodeMetadata(candidate)])
                    if sqlite3_changes(database) != 0 {
                        queued.append(PendingDiscovery(folderID: folder.id, candidate: candidate))
                        if match == nil { result.pending.append(project.name) }
                    }
                }
            }
        }
        return result
    }

    private func writeWatchedFolder(_ folder: WatchedFolder) throws {
        try metadataStatement("""
            INSERT INTO watched_folders(id, path, payload) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET path = excluded.path, payload = excluded.payload
            """, [folder.id.uuidString, folder.path, try Self.encodeMetadata(folder)])
    }

    private func restoreLocation(
        of existing: LibraryProject, using detected: LibraryProject, replacingIdentity: Bool = false
    ) throws {
        var updated = existing
        updated.path = detected.path
        updated.reachable = true
        if replacingIdentity { updated.identity = detected.identity }
        if replacingIdentity || existing.path != detected.path || existing.bookmark == nil {
            updated.bookmark = detected.bookmark ?? existing.bookmark
        }
        if updated != existing { try save(updated) }
    }

    private func removePending(_ pending: PendingDiscovery) throws {
        try metadataStatement("DELETE FROM discovery_candidates WHERE folder_id = ? AND relative_path = ?",
                             [pending.folderID.uuidString, pending.candidate.relativePath])
    }

    private func discardCandidates(matching project: LibraryProject) throws {
        try metadataStatement("DELETE FROM discovery_candidates WHERE identity = ? OR path = ?", [project.identity, project.path])
    }

    private static func encodeMetadata<T: Encodable>(_ value: T) throws -> String {
        try JSONEncoder().encode(value).base64EncodedString()
    }

    private static func decodeMetadata<T: Decodable>(_ type: T.Type, row: OpaquePointer?, column: Int32) throws -> T {
        guard let text = sqlite3_column_text(row, column),
              let bytes = Data(base64Encoded: String(cString: text)) else { throw DiscoveryError.database }
        return try JSONDecoder().decode(type, from: bytes)
    }
}
