import Foundation
import XCTest
@testable import RollingCodesCore

final class ProjectLaunchingTests: XCTestCase {
    func testRequiredDefaultMappingsAndLegacySQLSuggestion() {
        let settings = IDEPreferences()
        let cases: [(String, String, String, BuiltInIDE)] = [
            ("Source exercise", "Java", "", .intelliJ),
            ("Maven", "Java", "Spring Boot", .intelliJ),
            ("Gradle", "Kotlin", "", .intelliJ),
            ("SQL", "SQL", "", .dataGrip),
            ("Swift Package", "Swift", "SwiftUI", .xcode),
            ("Xcode", "Swift", "", .xcode),
            ("Web", "TypeScript", "Angular", .vsCode),
            ("Web", "JavaScript", "Next.js", .vsCode),
            ("Node.js", "JavaScript", "", .vsCode),
            ("Web", "JavaScript", "", .vsCode),
            ("Unknown", "Unknown", "", .vsCode)
        ]
        for (type, language, framework, expected) in cases {
            var project = example()
            project.type = type
            project.language = language
            project.framework = framework
            project.ide = type == "SQL" ? "Visual Studio Code" : ""
            XCTAssertEqual(settings.assignment(for: project), expected.rawValue, type)
        }
    }

    func testAssignmentPrecedenceAndCustomRegistrationRoundTrip() throws {
        var settings = IDEPreferences()
        let custom = IDERegistration(
            id: "editor", name: "Custom Editor", bundleID: "com.example.Editor", path: "/Applications/Editor.app",
            bookmark: Data([1, 2, 3])
        )
        settings.applications = [custom]
        settings.defaults[IDEProjectType.maven.rawValue] = custom.id
        let persisted = try JSONDecoder().decode(IDEPreferences.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(persisted, settings)

        var project = example()
        XCTAssertEqual(persisted.assignment(for: project), custom.id)
        XCTAssertEqual(persisted.name(for: custom.id), "Custom Editor")
        project.ideOverride = BuiltInIDE.xcode.rawValue
        XCTAssertEqual(persisted.assignment(for: project), BuiltInIDE.xcode.rawValue)
        project.ideOverride = ""
        XCTAssertEqual(persisted.assignment(for: project), custom.id)
        project.ideOverride = nil
        project.ide = "Xcode"
        XCTAssertEqual(persisted.assignment(for: project), BuiltInIDE.xcode.rawValue)
    }

    func testReadsMilestoneThreeMetadataWithoutNewFields() throws {
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(example())) as? [String: Any])
        for key in ["ideOverride", "xcodeTarget", "sqlTarget"] { old.removeValue(forKey: key) }
        let project = try JSONDecoder().decode(LibraryProject.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(project.path, example().path)
        XCTAssertNil(project.ideOverride)
        XCTAssertNil(project.xcodeTarget)
        XCTAssertNil(project.sqlTarget)
    }

    func testFolderBasedIDEsAndMissingProject() throws {
        try withFixture { root in
            let resolver = ProjectTargetResolver()
            for ide in [BuiltInIDE.intelliJ, .vsCode, .dataGrip] {
                XCTAssertEqual(try resolver.resolve(root: root, ide: ide), .target(root))
            }
            XCTAssertThrowsError(try resolver.resolve(root: root.appendingPathComponent("missing"), ide: .intelliJ)) {
                XCTAssertEqual($0 as? ProjectLaunchError, .projectUnavailable)
            }
        }
    }

    func testDataGripSelectedSQLStaysInsideProject() throws {
        try withFixture { root in
            let sql = root.appendingPathComponent("query.sql")
            try Data("SELECT 1;".utf8).write(to: sql)
            let resolver = ProjectTargetResolver()
            XCTAssertEqual(try resolver.resolve(root: root, ide: .dataGrip, preferred: "query.sql"), .target(sql))
            XCTAssertThrowsError(try resolver.resolve(root: root, ide: .dataGrip, preferred: "../query.sql")) {
                XCTAssertEqual($0 as? ProjectLaunchError, .invalidTarget)
            }
            let symlink = root.appendingPathComponent("outside.sql")
            try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: root.deletingLastPathComponent())
            XCTAssertThrowsError(try resolver.relativeTarget(symlink, in: root, for: .dataGrip))
        }
    }

    func testXcodePrefersSingleNamedProjectAndSupportsManualOverride() throws {
        try withFixture { root in
            let project = try makeTarget(root: root, name: "\(root.lastPathComponent).xcodeproj", marker: "project.pbxproj")
            let workspace = try makeTarget(root: root, name: "Unrelated.xcworkspace", marker: "contents.xcworkspacedata")
            let resolver = ProjectTargetResolver()
            XCTAssertEqual(try resolver.resolve(root: root, ide: .xcode), .target(project))
            XCTAssertEqual(try resolver.resolve(root: root, ide: .xcode, preferred: workspace.lastPathComponent), .target(workspace))
            XCTAssertThrowsError(try resolver.resolve(root: root, ide: .xcode, preferred: "Missing.xcodeproj"))
        }
    }

    func testXcodeRequestsChoiceForTwoSameNamedContainersAndUsesSwiftPackageFallback() throws {
        try withFixture { root in
            let resolver = ProjectTargetResolver()
            let manifest = root.appendingPathComponent("Package.swift")
            try Data().write(to: manifest)
            XCTAssertEqual(try resolver.resolve(root: root, ide: .xcode), .target(manifest))
            let name = root.lastPathComponent
            let project = try makeTarget(root: root, name: "\(name).xcodeproj", marker: "project.pbxproj")
            let workspace = try makeTarget(root: root, name: "\(name).xcworkspace", marker: "contents.xcworkspacedata")
            guard case .choose(let targets) = try resolver.resolve(root: root, ide: .xcode) else {
                return XCTFail("Expected a choice")
            }
            XCTAssertEqual(Set(targets), Set([project, workspace]))
            try Data().write(to: root.appendingPathComponent("Podfile"))
            try Data("group:\(project.lastPathComponent) group:Pods/Pods.xcodeproj".utf8)
                .write(to: workspace.appendingPathComponent("contents.xcworkspacedata"))
            XCTAssertEqual(try resolver.resolve(root: root, ide: .xcode), .target(workspace))
        }
    }

    func testRecordsOnlySuccessfulLaunchesAndPreservesOtherMetadata() async throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("library.sqlite")
        let repository = try ProjectRepository(url: url)
        let project = example()
        try await repository.save(project)
        let recorder = ProjectLaunchRecorder(repository: repository)
        for failure: ProjectLaunchError in [.applicationUnavailable("Test IDE"), .projectUnavailable, .workspaceRejected] {
            do {
                try await recorder.open(projectID: project.id) { throw failure }
                XCTFail("Expected launch to fail")
            } catch { XCTAssertEqual(error as? ProjectLaunchError, failure) }
        }
        var projects = try await repository.all()
        XCTAssertNil(projects.first?.lastOpened)

        try await recorder.open(projectID: project.id) {
            try await repository.update(id: project.id) { $0.favorite = true }
        }
        try await repository.update(id: project.id) {
            $0.ideOverride = BuiltInIDE.dataGrip.rawValue
            $0.sqlTarget = "sample.sql"
        }
        let reopened = try ProjectRepository(url: url)
        projects = try await reopened.all()
        let persisted = try XCTUnwrap(projects.first)
        XCTAssertNotNil(persisted.lastOpened)
        XCTAssertTrue(persisted.favorite)
        XCTAssertEqual(persisted.ideOverride, BuiltInIDE.dataGrip.rawValue)
        XCTAssertEqual(persisted.sqlTarget, "sample.sql")
        var recents = LibraryQuery()
        recents.recentsOnly = true
        XCTAssertEqual(recents.apply(to: projects), [persisted])
    }

    private func example() -> LibraryProject {
        LibraryProject(name: "Example", path: "/Example", identity: "example", type: "Maven",
                       language: "Java", framework: "", ide: "IntelliJ IDEA", confidence: 1)
    }

    private func makeFixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func withFixture(_ action: (URL) throws -> Void) throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try action(root)
    }

    private func makeTarget(root: URL, name: String, marker: String) throws -> URL {
        let target = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try Data().write(to: target.appendingPathComponent(marker))
        return target
    }
}
