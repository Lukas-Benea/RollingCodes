import XCTest
@testable import RollingCodesCore

final class ProjectLibraryTests: XCTestCase {
    private func fixture(_ files: [String: String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        for (path, contents) in files {
            let url = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        return directory
    }
    func testDetectionFixtures() throws {
        let cases: [([String: String], String, String)] = [
            (["pom.xml": "<project/>", "Main.java": "class Main {}"], "Maven", "Java"),
            (["build.gradle.kts": "", "src/Main.java": ""], "Gradle", "Java"),
            (["Demo.xcodeproj/project.pbxproj": "", "App.swift": "import SwiftUI"], "Xcode", "Swift"),
            (["angular.json": "{}", "app.ts": ""], "Web", "TypeScript"),
            (["package.json": "{\"dependencies\":{\"next\":\"1\"}}"], "Web", "JavaScript"),
            (["package.json": "{}"], "Node.js", "JavaScript"),
            (["main.py": "print(1)"], "Source exercise", "Python"),
            (["Cargo.toml": ""], "Cargo", "Rust"),
            (["App.csproj": ""], ".NET", "C#"),
            (["exercise.sql": "SELECT 1"], "SQL", "SQL"),
            (["Main.java": "class Main {}"], "Source exercise", "Java"),
            ([".idea/misc.xml": "", "Main.java": ""], "IntelliJ", "Java")
        ]
        for (files, type, language) in cases {
            let root = try fixture(files)
            let project = try ProjectDetector().analyze(root)
            XCTAssertEqual(project.type, type); XCTAssertEqual(project.language, language)
            XCTAssertGreaterThan(project.confidence, 0)
            for (path, content) in files { XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path)), content) }
            if language == "Swift" { XCTAssertEqual(project.framework, "SwiftUI") }
        }
    }
    func testGitAloneAndMixedSourcesAreNotOverclassified() throws {
        let git = try ProjectDetector().analyze(fixture([".git/HEAD": "ref: refs/heads/main"]))
        XCTAssertTrue(git.git); XCTAssertEqual(git.type, "Unknown"); XCTAssertEqual(git.confidence, 0)
        let mixed = try ProjectDetector().analyze(fixture(["a.java": "", "b.py": ""]))
        XCTAssertEqual(mixed.type, "Mixed sources"); XCTAssertLessThan(mixed.confidence, 0.8)
    }
    func testIgnoredDependenciesAndSymlinkDuplicateIdentity() throws {
        let root = try fixture(["exercise.sql": "", "node_modules/a.java": ""])
        let alias = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: alias) }
        let original = try ProjectDetector().analyze(root)
        XCTAssertEqual(original.type, "SQL")
        XCTAssertEqual(try ProjectDetector().analyze(alias).identity, original.identity)
    }
    func testPersistenceFavoritesRenameRemovalAndRecents() async throws {
        let root = try fixture(["exercise.sql": "SELECT 1;"])
        let db = root.appendingPathComponent("metadata/library.sqlite")
        let repository = try ProjectRepository(url: db)
        var project = try ProjectDetector().analyze(root)
        XCTAssertNil(project.lastOpened)
        try await repository.save(project)
        var duplicate = project; duplicate.id = UUID()
        do { try await repository.save(duplicate); XCTFail("Expected duplicate rejection") } catch LibraryError.duplicate {} 
        project.favorite = true; project.name = "Display only"
        try await repository.save(project)
        let reopened = try ProjectRepository(url: db)
        let loaded = try await reopened.all()
        XCTAssertEqual(loaded, [project]); XCTAssertNil(loaded.first?.lastOpened)
        XCTAssertTrue(project.matches("SELECT") == false)
        XCTAssertTrue(project.matches("SQL")); XCTAssertTrue(project.matches("display")); XCTAssertTrue(project.matches(root.path))
        let date = Date(timeIntervalSince1970: 12345)
        try await reopened.recordSuccessfulOpen(id: project.id, at: date)
        let recents = try await reopened.all()
        XCTAssertEqual(recents.first?.lastOpened, date)
        try await reopened.remove(id: project.id)
        let empty = try await reopened.all(); XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("exercise.sql")), "SELECT 1;")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }
    func testMissingFolderFails() throws {
        XCTAssertThrowsError(try ProjectDetector().analyze(URL(fileURLWithPath: "/tmp/rollingcodes-missing-\(UUID())")))
    }
}

extension ProjectLibraryTests {
    func testSearchFiltersSortAndActualRecents() {
        var a = LibraryProject(name: "Alpha", path: "/a", identity: "a", type: "SQL", language: "SQL", framework: "", ide: "Code", confidence: 0.65)
        var b = LibraryProject(name: "Beta", path: "/b", identity: "b", type: "Maven", language: "Java", framework: "Spring", ide: "IDEA", confidence: 0.99)
        a.favorite = true; b.reachable = false
        b.importedAt = a.importedAt.addingTimeInterval(1)
        var query = LibraryQuery()
        XCTAssertEqual(query.apply(to: [b,a]).map(\.name), ["Alpha", "Beta"])
        query.sort = "added"; XCTAssertEqual(query.apply(to: [a,b]).first?.id, b.id)
        query.recentsOnly = true; XCTAssertTrue(query.apply(to: [a,b]).isEmpty)
        a.lastOpened = Date(); XCTAssertEqual(query.apply(to: [a,b]), [a])
        query.recentsOnly = false; query.favoritesOnly = true; XCTAssertEqual(query.apply(to: [a,b]), [a])
        query.favoritesOnly = false; query.reachable = false; XCTAssertEqual(query.apply(to: [a,b]), [b])
        query.reachable = nil; query.language = "Java"; query.type = "Maven"; query.ide = "IDEA"; query.text = "spring"
        XCTAssertEqual(query.apply(to: [a,b]), [b])
        query.text = "missing"; XCTAssertTrue(query.apply(to: [a,b]).isEmpty)
    }
}
