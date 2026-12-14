import CSQLite
import Foundation
import XCTest
@testable import RollingCodesCore

final class CollectionAndBrowserTests: XCTestCase {
    func testCollectionLifecycleAndPersistence() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("library.sqlite")
        let repository = try ProjectRepository(url: database)
        let school = try await repository.createCollection(name: " HTL ")
        let personal = try await repository.createCollection(name: "Personal")
        let java = try await repository.createCollection(name: "Java", parent: school)
        let lessons = try await repository.createCollection(name: "Exercises", parent: java)
        try await repository.renameCollection(java, name: "Programming")
        try await repository.moveCollection(java, into: personal)
        try await repository.moveCollection(java, into: personal)
        try await repository.moveCollection(school, into: nil)

        let reopened = try ProjectRepository(url: database)
        var snapshot = try await reopened.collectionSnapshot()
        XCTAssertEqual(snapshot.path(to: lessons).map(\.name), ["Personal", "Programming", "Exercises"])
        XCTAssertEqual(snapshot.children(of: school), [])
        XCTAssertFalse(snapshot.canMove(personal, to: lessons))
        XCTAssertFalse(snapshot.canMove(java, to: java))
        for destination in [lessons, personal] {
            do {
                try await repository.moveCollection(personal, into: destination)
                XCTFail("Expected cycle rejection")
            } catch { XCTAssertEqual(error as? CollectionError, .cycle) }
        }
        do {
            _ = try await repository.createCollection(name: " ", parent: nil)
            XCTFail("Expected an empty name to be rejected")
        } catch { XCTAssertEqual(error as? CollectionError, .emptyName) }

        try await repository.deleteCollection(java)
        snapshot = try await reopened.collectionSnapshot()
        XCTAssertEqual(snapshot.path(to: lessons).map(\.name), ["Personal", "Exercises"])
        XCTAssertEqual(snapshot.children(of: nil).map(\.name), ["HTL", "Personal"])
    }

    func testMultiMembershipAndCollectionChangesNeverMutateProjectFiles() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("Example.swift")
        let expected = Data("let value = 9\n".utf8)
        try expected.write(to: file)
        let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        let project = project(at: folder)
        let repository = try ProjectRepository(url: directory.appendingPathComponent("library.sqlite"))
        try await repository.save(project)
        let first = try await repository.createCollection(name: "School")
        let second = try await repository.createCollection(name: "Swift")
        for destination in [first, first, second] {
            try await repository.setMembership(project: project.id, collection: destination, included: true)
        }
        var snapshot = try await repository.collectionSnapshot()
        XCTAssertEqual(snapshot.members[first], [project.id])
        XCTAssertEqual(snapshot.members[second], [project.id])
        try await repository.setMembership(project: project.id, collection: first, included: false)
        try await repository.renameCollection(first, name: "Renamed")
        try await repository.moveCollection(first, into: second)
        try await repository.deleteCollection(second)
        snapshot = try await repository.collectionSnapshot()
        let persisted = try await repository.all()
        XCTAssertEqual(persisted, [project])
        XCTAssertEqual(snapshot.members, [:])
        XCTAssertEqual(snapshot.children(of: nil).map(\.id), [first])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path), before)
        XCTAssertEqual(try Data(contentsOf: file), expected)
    }

    func testProjectRemovalOnlyCleansItsMemberships() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try ProjectRepository(url: directory.appendingPathComponent("library.sqlite"))
        let project = project(at: directory)
        try await repository.save(project)
        let collection = try await repository.createCollection(name: "School")
        try await repository.setMembership(project: project.id, collection: collection, included: true)
        try await repository.remove(id: project.id)
        let snapshot = try await repository.collectionSnapshot()
        XCTAssertEqual(snapshot.children(of: nil).map(\.id), [collection])
        XCTAssertEqual(snapshot.members, [:])
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testMigrationKeepsOriginalProjectPayloadAndMetadata() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("legacy.sqlite")
        var original = project(at: directory)
        original.favorite = true
        original.ideOverride = BuiltInIDE.xcode.rawValue
        original.xcodeTarget = "Example.xcodeproj"
        original.lastOpened = Date(timeIntervalSince1970: 100)
        let bytes = try JSONEncoder().encode(original)
        try writeLegacyDatabase(url, original: original, data: bytes)

        let repository = try ProjectRepository(url: url)
        let saved = try await repository.all()
        let snapshot = try await repository.collectionSnapshot()
        XCTAssertEqual(saved, [original])
        XCTAssertTrue(snapshot.collections.isEmpty)
        XCTAssertEqual(try readRawProject(url), bytes)
    }

    func testBrowserListsNavigatesAndSearchesWithoutChangingFiles() throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let nested = directory.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let content = Data("sample".utf8)
        let file = nested.appendingPathComponent("Example.txt")
        try content.write(to: file)
        try Data().write(to: directory.appendingPathComponent("another.sql"))
        let before = Set(try FileManager.default.subpathsOfDirectory(atPath: directory.path))

        let browser = ProjectFiles()
        let root = try browser.list(root: directory, folder: [])
        XCTAssertEqual(Set(root.items.map(\.name)), ["Sources", "another.sql"])
        XCTAssertEqual(root.items.first(where: { $0.name == "Sources" })?.kind, .folder)
        let children = try browser.list(root: directory, folder: ["Sources"])
        XCTAssertEqual(children.items.first?.size, content.count)
        XCTAssertNotNil(children.items.first?.modifiedAt)
        XCTAssertEqual(try browser.url(root: directory, components: ["Sources", "Example.txt"]), file)
        XCTAssertEqual(try browser.list(root: directory, folder: [], query: "example").items.map(\.id),
                       ["Sources/Example.txt"])
        XCTAssertTrue(try browser.list(root: directory, folder: ["Sources"], query: "another").items.isEmpty)
        XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: directory.path)), before)
        XCTAssertEqual(try Data(contentsOf: file), content)
    }

    func testBrowserRejectsTraversalAndDoesNotFollowSymlinks() throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Root")
        let outside = directory.appendingPathComponent("Outside")
        for folder in [root, outside] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        try Data("outside".utf8).write(to: outside.appendingPathComponent("Secret.txt"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        let rootLink = directory.appendingPathComponent("RootLink")
        try FileManager.default.createSymbolicLink(at: rootLink, withDestinationURL: root)
        let browser = ProjectFiles()
        XCTAssertEqual(try browser.list(root: root, folder: []).items.map(\.kind), [.link, .link])
        for components in [["escape"], ["escape", "Secret.txt"], ["loop"], ["..", "Outside"], ["escape/Secret.txt"]] {
            XCTAssertThrowsError(try browser.url(root: root, components: components))
        }
        XCTAssertThrowsError(try browser.list(root: rootLink, folder: [])) {
            XCTAssertEqual($0 as? ProjectFileError, .symbolicLink)
        }
        XCTAssertTrue(try browser.list(root: root, folder: [], query: "Secret.txt").items.isEmpty)
    }

    func testBrowserReportsMissingAndUnreadableFolders() throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let browser = ProjectFiles()
        XCTAssertThrowsError(try browser.list(root: directory, folder: ["missing"])) {
            XCTAssertEqual($0 as? ProjectFileError, .missing)
        }
        let denied = directory.appendingPathComponent("Denied")
        try FileManager.default.createDirectory(at: denied, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: denied.path), "Process can bypass POSIX permissions")
        XCTAssertThrowsError(try browser.list(root: directory, folder: ["Denied"])) {
            XCTAssertEqual($0 as? ProjectFileError, .denied)
        }
    }

    private func fixture() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func project(at url: URL) -> LibraryProject {
        LibraryProject(name: "Example", path: url.path, identity: UUID().uuidString,
                       type: "Xcode", language: "Swift", framework: "", ide: "Xcode", confidence: 1)
    }

    private func writeLegacyDatabase(_ url: URL, original: LibraryProject, data: Data) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, identity TEXT NOT NULL UNIQUE, payload BLOB NOT NULL);
            """, nil, nil, nil), SQLITE_OK)
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO projects VALUES (?, ?, ?)", -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, original.id.uuidString, -1, transient)
        sqlite3_bind_text(statement, 2, original.identity, -1, transient)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32(data.count), transient) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    private func readRawProject(_ url: URL) throws -> Data {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT payload FROM projects", -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        let blob = try XCTUnwrap(sqlite3_column_blob(statement, 0))
        return Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0)))
    }
}
