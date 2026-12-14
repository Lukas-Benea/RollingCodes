import CSQLite
import Foundation
import XCTest
@testable import RollingCodesCore

final class ProjectDiscoveryTests: XCTestCase {
    func testFindsNestedRootsWithoutImportingSourceContainersOrDependencies() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try web(at: "Course/Web", in: root)
        try write("<project><artifactId>sample</artifactId></project>", at: "Course/Web/backend/pom.xml", in: root)
        try write("class Example {}", at: "Course/Web/backend/src/main/java/Example.java", in: root)
        try web(at: "Course/Web/node_modules/dependency", in: root)
        try web(at: "Course/Excluded/Inner", in: root)
        try web(at: "Elsewhere", in: root)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Link"),
            withDestinationURL: root.appendingPathComponent("Elsewhere"))

        let scan = try ProjectDiscoveryScanner().scan(root: root, excluding: ["Course/Excluded"])
        XCTAssertEqual(Set(scan.candidates.map(\.relativePath)), ["Course/Web", "Course/Web/backend", "Elsewhere"])
        XCTAssertTrue(scan.candidates.allSatisfy(\.reliable))
    }

    func testIncompleteManifestAndChangedEvidenceRequireAnotherPass() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let scanner = ProjectDiscoveryScanner()
        try write("{\"name\":", at: "Work/package.json", in: root)
        try write("// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: \"Work\")",
                  at: "Swift/Package.swift", in: root)
        XCTAssertTrue(try scanner.scan(root: root).candidates.isEmpty)
        try write("{\"name\":\"work\"}", at: "Work/package.json", in: root)
        XCTAssertTrue(try scanner.scan(root: root).candidates.isEmpty)
        try write("export const value = 1", at: "Work/src/index.js", in: root)
        let snapshot = try scanner.scan(root: root)
        let candidate = try XCTUnwrap(snapshot.candidates.first)
        XCTAssertEqual(candidate.relativePath, "Work")
        XCTAssertTrue(candidate.reliable)
        XCTAssertNotNil(try scanner.confirm(candidate, root: root, excluding: []))

        try write("export const changedValue = 2", at: "Work/src/index.js", in: root)
        XCTAssertNil(try scanner.confirm(candidate, root: root, excluding: []))
        XCTAssertNil(try scanner.confirm(candidate, root: root, excluding: ["Work"]))
    }

    func testAnIncrementalScanRechecksAnAncestorWithNewSources() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try web(at: "Unrelated", in: root)
        try web(at: "Work", in: root)
        let scan = try ProjectDiscoveryScanner().scan(root: root, paths: ["Work/src", "Work/src/nested"])
        XCTAssertEqual(scan.coverage, ["Work/src"])
        XCTAssertEqual(scan.candidates.map(\.relativePath), ["Work"])
        XCTAssertTrue(scan.inspectedPaths.contains("Work"))
    }

    func testScanLimitAndUnreadableRoot() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try web(at: "A", in: root)
        try web(at: "B", in: root)
        let limited = try ProjectDiscoveryScanner(limit: 1).scan(root: root)
        XCTAssertTrue(limited.partial)
        XCTAssertThrowsError(try ProjectDiscoveryScanner().scan(root: root.appendingPathComponent("Missing"))) {
            XCTAssertEqual($0 as? DiscoveryError, .missing)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: root.path), "Process can bypass POSIX permissions")
        XCTAssertThrowsError(try ProjectDiscoveryScanner().scan(root: root)) {
            XCTAssertEqual($0 as? DiscoveryError, .permission)
        }
    }

    func testAutomaticAndUncertainCandidatesPersistAcrossRestartWithoutFileWrites() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Development")
        try web(at: "Web", in: root)
        try write("SELECT 42;", at: "School/Exercise/query.sql", in: root)
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        let original = try Data(contentsOf: root.appendingPathComponent("Web/src/index.js"))
        let database = directory.appendingPathComponent("library.sqlite")
        let repo = try ProjectRepository(url: database)
        let folder = WatchedFolder(path: root.path, bookmark: Data([9]))
        try await repo.addWatchedFolder(folder)
        let scan = try ProjectDiscoveryScanner().scan(root: root)
        let unconfirmed = try await repo.applyDiscovery(folder: folder, resolved: folder, scan: scan, stable: [], availability: [])
        XCTAssertTrue(unconfirmed.added.isEmpty)
        let commit = try await repo.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                   stable: scan.candidates, availability: [])
        XCTAssertEqual(commit.added, ["Web"])
        XCTAssertEqual(commit.pending, ["Exercise"])
        let repeated = try await repo.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                     stable: scan.candidates, availability: [])
        XCTAssertTrue(repeated.added.isEmpty)
        XCTAssertTrue(repeated.pending.isEmpty)
        let second = try ProjectRepository(url: database)
        let restored = try await second.watchedFolders()
        let known = try await second.all()
        let pending = try await second.pendingDiscoveries()
        XCTAssertEqual(restored.first?.bookmark, Data([9]))
        XCTAssertEqual(restored.first?.discoveredPaths, ["Web", "School/Exercise"])
        XCTAssertNotNil(restored.first?.lastSuccess)
        XCTAssertEqual(known.count, 1)
        XCTAssertEqual(pending.first?.candidate.project.name, "Exercise")
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: root.path), files)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Web/src/index.js")), original)

        try await repo.deleteWatchedFolder(folder.id)
        let retained = try await second.all()
        let cleared = try await second.pendingDiscoveries()
        XCTAssertEqual(retained, known)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testCancellationStopsRecursiveTraversal() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try web(at: "A/B", in: root)
        let scan = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return try ProjectDiscoveryScanner().scan(root: root)
        }
        scan.cancel()
        do {
            _ = try await scan.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testReviewNotifyExclusionIgnoreAndPause() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Development")
        try web(at: "Web", in: root)
        let database = directory.appendingPathComponent("library.sqlite")
        let store = try ProjectRepository(url: database)
        var folder = WatchedFolder(path: root.path, bookmark: Data([9]))
        folder.mode = .review
        try await store.addWatchedFolder(folder)
        do {
            try await store.addWatchedFolder(WatchedFolder(path: root.path, bookmark: Data([8])))
            XCTFail("Expected duplicate watch to be rejected")
        } catch { XCTAssertEqual(error as? DiscoveryError, .alreadyWatched) }

        let scan = try ProjectDiscoveryScanner().scan(root: root)
        var result = try await store.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                   stable: scan.candidates, availability: [])
        XCTAssertEqual(result.pending, ["Web"])
        XCTAssertTrue(result.added.isEmpty)
        var pending = try await store.pendingDiscoveries()
        let review = try XCTUnwrap(pending.first)
        try await store.approveDiscovery(review, checked: review.candidate)
        let reviewed = try await store.all()
        XCTAssertEqual(reviewed.count, 1)
        try await store.remove(id: try XCTUnwrap(reviewed.first).id)

        try await store.editWatchedFolder(folder.id) { $0.mode = .notify }
        folder.mode = .notify
        result = try await store.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                  stable: scan.candidates, availability: [])
        XCTAssertEqual(result.pending, ["Web"])
        XCTAssertTrue(result.added.isEmpty)
        pending = try await store.pendingDiscoveries()
        try await store.ignoreDiscovery(try XCTUnwrap(pending.first).candidate.project)
        result = try await store.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                 stable: scan.candidates, availability: [])
        XCTAssertTrue(result.pending.isEmpty)
        let reopened = try ProjectRepository(url: database)
        let ignored = try await reopened.ignoredDiscoveries()
        XCTAssertEqual(ignored.first?.name, "Web")
        try await store.unignoreDiscovery(path: try XCTUnwrap(ignored.first).path)
        try await store.editWatchedFolder(folder.id) { $0.exclusions = ["Web"]; $0.paused = true }
        result = try await store.applyDiscovery(folder: folder, resolved: folder, scan: scan,
                                                stable: scan.candidates, availability: [])
        XCTAssertTrue(result.added.isEmpty)
        XCTAssertTrue(result.pending.isEmpty)
        let saved = try await reopened.watchedFolders()
        XCTAssertEqual(saved.first?.exclusions, ["Web"])
        XCTAssertEqual(saved.first?.paused, true)
        try await store.deleteWatchedFolder(folder.id)
        let empty = try await reopened.watchedFolders()
        XCTAssertTrue(empty.isEmpty)
    }

    func testMovedAndDeletedProjectsKeepTheirIdentityAndUserMetadata() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Development")
        try web(at: "Old", in: root)
        let store = try ProjectRepository(url: directory.appendingPathComponent("library.sqlite"))
        let folder = WatchedFolder(path: root.path, bookmark: Data([9]))
        try await store.addWatchedFolder(folder)
        let scanner = ProjectDiscoveryScanner()
        let first = try scanner.scan(root: root)
        _ = try await store.applyDiscovery(folder: folder, resolved: folder, scan: first,
                                           stable: first.candidates, availability: [])
        var projects = try await store.all()
        let original = try XCTUnwrap(projects.first)
        try await store.update(id: original.id) {
            $0.name = "Custom Name"
            $0.favorite = true
            $0.ideOverride = "custom-editor"
            $0.lastOpened = Date(timeIntervalSince1970: 100)
        }
        let group = try await store.createCollection(name: "Keep")
        try await store.setMembership(project: original.id, collection: group, included: true)

        let old = root.appendingPathComponent("Old")
        let new = root.appendingPathComponent("New")
        try FileManager.default.moveItem(at: old, to: new)
        let renamed = try scanner.scan(root: root, paths: ["Old", "New"])
        let renamedProject = try XCTUnwrap(renamed.candidates.first?.project)
        XCTAssertEqual(renamedProject.identity, original.identity)
        _ = try await store.applyDiscovery(folder: folder, resolved: folder, scan: renamed,
            stable: renamed.candidates, availability: [.init(project: original, reachable: false)])
        projects = try await store.all()
        let moved = try XCTUnwrap(projects.first)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(moved.id, original.id)
        XCTAssertEqual(moved.name, "Custom Name")
        XCTAssertEqual(moved.path, new.path)
        XCTAssertTrue(moved.favorite)
        XCTAssertEqual(moved.ideOverride, "custom-editor")
        XCTAssertEqual(moved.lastOpened, Date(timeIntervalSince1970: 100))

        try FileManager.default.removeItem(at: new)
        let deleted = try scanner.scan(root: root, paths: ["New"])
        _ = try await store.applyDiscovery(folder: folder, resolved: folder, scan: deleted,
            stable: [], availability: [.init(project: moved, reachable: false)])
        projects = try await store.all()
        let collections = try await store.collectionSnapshot()
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects.first?.reachable, false)
        XCTAssertEqual(collections.members[group], [original.id])
    }

    func testUpgradeFromVersionTwoKeepsProjectsAndCollections() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("version-two.sqlite")
        let seeded = try ProjectRepository(url: url)
        var project = LibraryProject(name: "Original", path: "/Original", identity: "original",
            type: "Maven", language: "Java", framework: "", ide: "IntelliJ IDEA", confidence: 1)
        project.favorite = true
        project.ideOverride = "custom-ide"
        project.lastOpened = Date(timeIntervalSince1970: 100)
        try await seeded.save(project)
        let collection = try await seeded.createCollection(name: "Archive")
        try await seeded.setMembership(project: project.id, collection: collection, included: true)

        // Turn the disposable fixture into the schema shipped in milestone 5.
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &connection), SQLITE_OK)
        defer { sqlite3_close(connection) }
        XCTAssertEqual(sqlite3_exec(connection, """
            DROP TABLE discovery_candidates;
            DROP TABLE discovery_ignored;
            DROP TABLE watched_folders;
            PRAGMA user_version = 2;
            """, nil, nil, nil), SQLITE_OK)

        let migrated = try ProjectRepository(url: url)
        let projects = try await migrated.all()
        let snapshot = try await migrated.collectionSnapshot()
        let watches = try await migrated.watchedFolders()
        XCTAssertEqual(projects, [project])
        XCTAssertEqual(snapshot.members[collection], [project.id])
        XCTAssertEqual(snapshot.collections.first?.name, "Archive")
        XCTAssertTrue(watches.isEmpty)
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func web(at path: String, in folder: URL) throws {
        try write("{\"name\":\"example\"}", at: path + "/package.json", in: folder)
        try write("export const example = 1;", at: path + "/src/index.js", in: folder)
    }

    private func write(_ text: String, at relative: String, in folder: URL) throws {
        let file = folder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
}
