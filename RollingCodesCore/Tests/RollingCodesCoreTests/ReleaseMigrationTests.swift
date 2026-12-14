import CSQLite
import Foundation
import XCTest
@testable import RollingCodesCore

final class ReleaseMigrationTests: XCTestCase {
    func testSchemaOnePayloadWithoutLaterIDEFieldsMigratesWithoutRewriting() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("schema1.sqlite")
        var legacy = sampleProject()
        legacy.ide = "Xcode"
        let original = try JSONEncoder().encode(legacy)
        let hex = original.map { String(format: "%02x", $0) }.joined()
        try execute(db, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, identity TEXT NOT NULL UNIQUE, payload BLOB NOT NULL);
            INSERT INTO projects(id, identity, payload) VALUES ('\(legacy.id.uuidString)', 'example', X'\(hex)');
            PRAGMA user_version = 1;
            """)
        let before = try rows(db, "SELECT hex(payload) FROM projects")
        let migrated = try await ProjectRepository(url: db).all()
        XCTAssertEqual(migrated, [legacy])
        XCTAssertNil(migrated.first?.ideOverride)
        XCTAssertNil(migrated.first?.xcodeTarget)
        XCTAssertEqual(try rows(db, "PRAGMA user_version"), ["3"])
        XCTAssertEqual(try rows(db, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(try rows(db, "SELECT hex(payload) FROM projects"), before)
    }

    func testSchemaThreeReopenPreservesNestedCollectionsProjectSettingsAndWatchState() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("schema3.sqlite")
        let initial = try ProjectRepository(url: db)
        var project = sampleProject()
        project.ideOverride = "custom-editor"
        project.xcodeTarget = "Course.xcodeproj"
        project.sqlTarget = "queries.sql"
        try await initial.save(project)
        let parent = try await initial.createCollection(name: "School")
        let child = try await initial.createCollection(name: "SQL", parent: parent)
        try await initial.setMembership(project: project.id, collection: parent, included: true)
        try await initial.setMembership(project: project.id, collection: child, included: true)
        var watch = WatchedFolder(path: "/fixture", bookmark: Data([4, 9]))
        watch.paused = true
        watch.mode = .review
        watch.exclusions = ["build", "Other"]
        watch.lastSuccess = Date(timeIntervalSince1970: 500)
        watch.discoveredPaths = ["Exercise"]
        try await initial.addWatchedFolder(watch)
        var ignored = sampleProject()
        ignored.path = "/fixture/Skipped"
        ignored.identity = "skipped"
        try await initial.ignoreDiscovery(ignored)

        let reopened = try ProjectRepository(url: db)
        let projects = try await reopened.all()
        let collections = try await reopened.collectionSnapshot()
        let watches = try await reopened.watchedFolders()
        let ignoredPaths = try await reopened.ignoredDiscoveries().map(\.path)
        XCTAssertEqual(projects, [project])
        XCTAssertEqual(collections.path(to: child).map(\.name), ["School", "SQL"])
        XCTAssertEqual(collections.members, [parent: [project.id], child: [project.id]])
        XCTAssertEqual(watches, [watch])
        XCTAssertEqual(ignoredPaths, ["/fixture/Skipped"])
        XCTAssertEqual(try rows(db, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(try rows(db, "PRAGMA foreign_key_check"), [])
    }

    func testMigrationFailureRollsBackVersionAndCreatedTables() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("invalid.sqlite")
        try execute(db, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, identity TEXT NOT NULL UNIQUE, payload BLOB NOT NULL);
            CREATE TABLE collection_members (unrelated TEXT);
            INSERT INTO projects VALUES ('old', 'old', X'00');
            PRAGMA user_version = 1;
            """)
        XCTAssertThrowsError(try ProjectRepository(url: db))
        XCTAssertEqual(try rows(db, "PRAGMA user_version"), ["1"])
        XCTAssertEqual(try rows(db, "SELECT hex(payload) FROM projects"), ["00"])
        XCTAssertEqual(try rows(db, "SELECT name FROM sqlite_master WHERE name = 'collections'"), [])
    }

    func testFutureSchemaIsRejectedWithoutChangingDatabase() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("future.sqlite")
        try execute(db, "CREATE TABLE future (data TEXT); INSERT INTO future VALUES ('keep'); PRAGMA user_version = 4;")
        let original = try Data(contentsOf: db)
        XCTAssertThrowsError(try ProjectRepository(url: db)) {
            guard case .unsupportedVersion? = $0 as? LibraryError else { return XCTFail("Wrong error: \($0)") }
        }
        XCTAssertEqual(try Data(contentsOf: db), original)
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rolling-codes-release-migration-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func sampleProject() -> LibraryProject {
        var project = LibraryProject(name: "Exercise", path: "/fixture/Exercise", identity: "example",
                                     type: "Source exercise", language: "Swift", framework: "", ide: "", confidence: 0.65)
        project.favorite = true
        project.lastOpened = Date(timeIntervalSince1970: 200)
        project.bookmark = Data([1, 3, 8])
        return project
    }

    private func execute(_ url: URL, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try verify(sqlite3_open(url.path, &database), database)
        try verify(sqlite3_exec(database, sql, nil, nil, nil), database)
    }

    private func rows(_ url: URL, _ sql: String) throws -> [String] {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try verify(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil), database)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try verify(sqlite3_prepare_v2(database, sql, -1, &statement, nil), database)
        var values: [String] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            values.append(String(cString: sqlite3_column_text(statement, 0)))
            status = sqlite3_step(statement)
        }
        if status != SQLITE_DONE { try verify(status, database) }
        return values
    }

    private func verify(_ status: Int32, _ database: OpaquePointer?) throws {
        if status != SQLITE_OK { throw NSError(domain: String(cString: sqlite3_errmsg(database)), code: Int(status)) }
    }
}
