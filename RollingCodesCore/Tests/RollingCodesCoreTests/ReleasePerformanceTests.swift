#if !DEBUG
import CSQLite
import Foundation
import XCTest
@testable import RollingCodesCore

final class ReleasePerformanceTests: XCTestCase {
    func testSyntheticReleaseWorkload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rolling-codes-perf-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let projects = (1...10_000).map { number -> LibraryProject in
            let language = number.isMultiple(of: 2) ? "Java" : "Swift"
            var project = LibraryProject(name: "Project \(number)", path: "/fixture/Project \(number)",
                                         identity: String(number), type: "Source exercise",
                                         language: language, framework: "", ide: "", confidence: 1)
            project.favorite = number.isMultiple(of: 25)
            if number.isMultiple(of: 10) { project.lastOpened = Date(timeIntervalSince1970: TimeInterval(number)) }
            return project
        }
        let db = root.appendingPathComponent("library.sqlite")
        let repository = try ProjectRepository(url: db)
        try seed(projects, in: db)

        try await samples("SQLite load 10000", iterations: 12) {
            let rows = try await repository.all()
            XCTAssertEqual(rows.count, 10_000)
        }
        try await samples("SQLite edit one", iterations: 12) {
            try await repository.update(id: projects[0].id) { $0.favorite.toggle() }
        }

        let preferences = IDEPreferences()
        try samples("library query 10000 selective", iterations: 15) {
            var query = LibraryQuery()
            query.text = "Project 999"
            let enriched = projects.map { original in
                var project = original
                project.ide = preferences.name(for: preferences.assignment(for: project))
                return project
            }
            XCTAssertEqual(query.apply(to: enriched).count, 11)
        }
        try samples("library query 10000 broad", iterations: 15) {
            var query = LibraryQuery()
            query.text = "Project"
            let enriched = projects.map { original in
                var project = original
                project.ide = preferences.name(for: preferences.assignment(for: project))
                return project
            }
            XCTAssertEqual(query.apply(to: enriched).count, 10_000)
        }
        let locale = Locale(identifier: "en_US")
        let index = LauncherIndex(projects: projects, preferences: preferences, priority: .favorites, locale: locale)
        try samples("launcher indexing 10000", iterations: 12) {
            let value = LauncherIndex(projects: projects, preferences: preferences, priority: .favorites, locale: locale)
            XCTAssertEqual(value.search("Project 9999").first?.project.name, "Project 9999")
        }
        try samples("launcher query 10000", iterations: 20) {
            XCTAssertEqual(index.search("Project 9999").first?.project.name, "Project 9999")
        }

        let tree = root.appendingPathComponent("projects", isDirectory: true)
        for number in 0..<120 {
            let folder = tree.appendingPathComponent("Group-\(number)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"name":"fixture"}"#.utf8).write(to: folder.appendingPathComponent("package.json"))
            try Data("const entry = 1;".utf8).write(to: folder.appendingPathComponent("index.js"))
            for file in 0..<125 {
                let fileURL = folder.appendingPathComponent("notes-\(file).txt")
                XCTAssertTrue(FileManager.default.createFile(atPath: fileURL.path, contents: Data()))
            }
        }
        let browser = ProjectFiles()
        try samples("browser recursive 15240 files", iterations: 7) {
            let result = try browser.list(root: tree, folder: [], query: "notes-124")
            XCTAssertEqual(result.items.count, 120)
            XCTAssertFalse(result.limited)
        }
        let scanner = ProjectDiscoveryScanner()
        try samples("background scanner 120 roots", iterations: 7) {
            let result = try scanner.scan(root: tree)
            XCTAssertEqual(result.candidates.count, 120)
            XCTAssertFalse(result.partial)
        }
        let changed = tree.appendingPathComponent("Group-119/index.js")
        try Data("const entry = 2;".utf8).write(to: changed)
        try samples("background scanner one changed root", iterations: 7) {
            let result = try scanner.scan(root: tree, paths: ["Group-119"])
            XCTAssertEqual(result.candidates.count, 1)
        }
    }

    private func seed(_ projects: [LibraryProject], in url: URL) throws {
        var database: OpaquePointer?
        try check(sqlite3_open(url.path, &database))
        defer { sqlite3_close(database) }
        try check(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil))
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(database, "INSERT INTO projects(id,identity,payload) VALUES(?,?,?)", -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let encoder = JSONEncoder()
        for project in projects {
            let payload = try encoder.encode(project)
            try check(sqlite3_bind_text(statement, 1, project.id.uuidString, -1, transient))
            try check(sqlite3_bind_text(statement, 2, project.identity, -1, transient))
            try check(payload.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), transient) })
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            try check(sqlite3_reset(statement))
        }
        try check(sqlite3_exec(database, "COMMIT", nil, nil, nil))
    }

    private func check(_ status: Int32) throws {
        if status != SQLITE_OK { throw NSError(domain: "SQLite performance fixture", code: Int(status)) }
    }

    private func samples(_ name: String, iterations: Int, operation: () throws -> Void) throws {
        try operation()
        let times = try (0..<iterations).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            try operation()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
        report(name, times)
    }

    private func samples(_ name: String, iterations: Int, operation: () async throws -> Void) async throws {
        try await operation()
        var times: [Double] = []
        for _ in 0..<iterations {
            let start = DispatchTime.now().uptimeNanoseconds
            try await operation()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        report(name, times)
    }

    private func report(_ name: String, _ times: [Double]) {
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        print(String(format: "RC-PERF %@ | n=%d | p50=%.2f ms | p95=%.2f ms", name, sorted.count, median, p95))
    }
}
#endif
