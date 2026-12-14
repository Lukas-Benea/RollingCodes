import Foundation
import XCTest
@testable import RollingCodesCore

final class ProjectProvisioningTests: XCTestCase {
    private let manager = FileManager.default

    func testBuiltInTemplatesProduceTheirExpectedStarterFilesAndAssignments() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: ToolLocations(directories: []))
        let entries: [(ProjectTemplate, [String], BuiltInIDE)] = [
            (.java, ["src/Main.java"], .intelliJ),
            (.maven, ["src/main/java/Main.java", "pom.xml"], .intelliJ),
            (.gradle, ["src/main/java/Main.java", "build.gradle", "settings.gradle"], .intelliJ),
            (.swiftPackage, ["Package.swift", "Sources/App/main.swift"], .xcode),
            (.swift, ["main.swift"], .xcode),
            (.html, ["index.html", "styles.css", "script.js"], .vsCode),
            (.node, ["package.json", "src/index.js"], .vsCode),
            (.python, ["main.py"], .pyCharm),
            (.sql, ["queries.sql", "schema.sql"], .dataGrip),
            (.rust, ["Cargo.toml", "src/main.rs"], .vsCode),
            (.empty, [], .vsCode)
        ]
        for (template, files, ide) in entries {
            let target = try await service.create(.template(template, initializeGit: false),
                                                  name: "Übung \(template.rawValue)", parent: root.url)
            let children = try manager.subpathsOfDirectory(atPath: target.path)
            XCTAssertTrue(Set(files).isSubset(of: Set(children)), template.rawValue)
            XCTAssertFalse(children.contains(".git"))
            if template == .empty { XCTAssertTrue(children.isEmpty) }
            var project = try ProjectDetector().analyze(target)
            template.classify(&project)
            XCTAssertEqual(IDEPreferences().assignment(for: project), ide.rawValue)
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path).count, entries.count)
    }

    func testInvalidNamesExistingItemsAndSymlinkTargetsAreRejected() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: ToolLocations(directories: []))
        for value in ["", ".", "..", " X", "X ", "a/b", "a\\b", "a:b", "a\nX", String(repeating: "🧪", count: 40)] {
            await assertError(.invalidName) {
                _ = try await service.create(.template(.empty, initializeGit: false), name: value, parent: root.url)
            }
        }
        let existing = root.url.appendingPathComponent("Existing")
        try manager.createDirectory(at: existing, withIntermediateDirectories: false)
        let sentinel = existing.appendingPathComponent("data.txt")
        try Data("Keep me".utf8).write(to: sentinel)
        let dangling = root.url.appendingPathComponent("Dangling")
        try manager.createSymbolicLink(at: dangling, withDestinationURL: root.url.appendingPathComponent("Missing"))
        let link = root.url.appendingPathComponent("Link")
        try manager.createSymbolicLink(at: link, withDestinationURL: existing)
        for name in ["Existing", "Dangling", "Link"] {
            await assertError(.destinationExists) {
                _ = try await service.create(.template(.empty, initializeGit: false), name: name, parent: root.url)
            }
        }
        await assertError(.invalidLocation) {
            _ = try await service.create(.template(.empty, initializeGit: false), name: "New", parent: link)
        }
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "Keep me")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path).sorted(), ["Dangling", "Existing", "Link"])
    }

    func testFailureAndLateCollisionKeepExistingFilesAndCleanPrivateWork() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let toolDirectory = try tools(["node", "ng"], under: root.url)
        let target = root.url.appendingPathComponent("Conflict")
        let service = ProjectProvisioning(scratchRoot: root.url, tools: toolDirectory) { _, args, _, _, _ in
            let path = URL(fileURLWithPath: args[3])
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            try Data("{}".utf8).write(to: path.appendingPathComponent("angular.json"))
            if args[1] == "project-conflict" {
                let src = path.appendingPathComponent("src")
                try FileManager.default.createDirectory(at: src, withIntermediateDirectories: false)
                try Data("let x = 1".utf8).write(to: src.appendingPathComponent("main.ts"))
                try Data(#"{"dependencies":{"@angular/core":"1"}}"#.utf8).write(to: path.appendingPathComponent("package.json"))
                try Data("New external file".utf8).write(to: target, options: [.withoutOverwriting])
                return ProvisioningProcessResult(status: 0, output: "")
            }
            return ProvisioningProcessResult(status: args[1] == "project-incomplete" ? 0 : 1, output: "generator failed")
        }
        for name in ["Failure", "Incomplete"] {
            await assertError(.generatorFailed("ng")) {
                _ = try await service.create(.template(.angular, initializeGit: false), name: name, parent: root.url)
            }
        }
        await assertError(.destinationExists) {
            _ = try await service.create(.template(.angular, initializeGit: false), name: "Conflict", parent: root.url)
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "New external file")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path).sorted(), ["Conflict", "tools"])
    }

    func testMissingGeneratorsAndUnwritableDestination() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: ToolLocations(directories: []))
        XCTAssertEqual(service.missingTool(for: .angular), "Node.js")
        let nodeOnly = ProjectProvisioning(scratchRoot: root.url, tools: try tools(["node"], under: root.url))
        for (template, missing): (ProjectTemplate, String) in [(.angular, "ng"), (.next, "create-next-app")] {
            XCTAssertEqual(nodeOnly.missingTool(for: template), missing)
            await assertError(.missingTool(missing)) {
                _ = try await nodeOnly.create(.template(template, initializeGit: false), name: "No generator", parent: root.url)
            }
        }
        let readOnly = root.url.appendingPathComponent("read-only")
        try manager.createDirectory(at: readOnly, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnly.path) }
        try XCTSkipIf(manager.isWritableFile(atPath: readOnly.path), "Process can bypass POSIX permissions")
        await assertError(.locationNotWritable) {
            _ = try await service.create(.template(.empty, initializeGit: false), name: "No permission", parent: readOnly)
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path).sorted(), ["read-only", "tools"])
    }

    func testGitURLValidationAndRemoteRedaction() throws {
        let https = try GitRepositoryAddress("https://example.com/team/Example.git")
        XCTAssertEqual(https.suggestedName, "Example")
        let ssh = try GitRepositoryAddress("ssh://git@example.com:22/team/project.git")
        XCTAssertEqual(ssh.url.scheme, "ssh")
        XCTAssertEqual(ssh.url.user, "git")
        let scp = try GitRepositoryAddress("git@example.com:team/project.git")
        XCTAssertEqual(scp.suggestedName, "project")
        XCTAssertTrue(scp.cloneArguments(destination: URL(fileURLWithPath: "/tmp/staged")).contains("git@example.com:team/project.git"))
        for value in ["file:///tmp/repo", "http://example.com/a", "ext::touch /tmp/a", "/tmp/repo",
                      "https://user:secret@example.com/repo", "https://token@example.com/repo",
                      "https://example.com/repo?token=secret", "https://example.com/repo#secret",
                      "ssh://-option@example.com/repo", "ssh://git@-option/repo",
                      "ssh://git@example.com/repo%0a", "ssh://git@example.com:0/repo"] {
            XCTAssertThrowsError(try GitRepositoryAddress(value), value)
        }
        XCTAssertEqual(GitRepositoryAddress.redactedRemote("https://user:secret@example.com/repo?token=secret#data"),
                       "https://example.com/repo")
        XCTAssertEqual(GitRepositoryAddress.redactedRemote("git@example.com:team/project.git"),
                       "ssh://example.com/team/project.git")
        XCTAssertNil(GitRepositoryAddress.redactedRemote("file:///Users/not-for-display"))
    }

    func testGitCloneTransportArgumentsFailureClassificationAndStagedSuccess() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let toolDirectory = try tools(["git"], under: root.url)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: toolDirectory) { git, args, directory, env, progress in
            XCTAssertEqual(git.lastPathComponent, "git")
            XCTAssertEqual(env["GIT_TERMINAL_PROMPT"], "0")
            XCTAssertEqual(env["GIT_SSH"], "/usr/bin/ssh")
            XCTAssertTrue(args.contains("--no-recurse-submodules"))
            XCTAssertTrue(args.contains("protocol.allow=never"))
            XCTAssertEqual(args[args.count - 3], "--")
            let remote = args[args.count - 2]
            let output = URL(fileURLWithPath: try XCTUnwrap(args.last))
            XCTAssertEqual(output.deletingLastPathComponent(), directory)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("partial".utf8).write(to: output.appendingPathComponent("work.txt"))
            if remote.contains("/auth") { return ProvisioningProcessResult(status: 128, output: "Permission denied (publickey)") }
            if remote.contains("/network") { return ProvisioningProcessResult(status: 128, output: "Could not resolve host") }
            if remote.contains("/bad") { return ProvisioningProcessResult(status: 128, output: "Fatal") }
            XCTAssertTrue(remote.hasPrefix("https://") || remote.hasPrefix("ssh://"))
            progress(90)
            try FileManager.default.createDirectory(at: output.appendingPathComponent(".git"), withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(atPath: output.appendingPathComponent("link").path,
                                                       withDestinationPath: "../untouched")
            return ProvisioningProcessResult(status: 0, output: "")
        }
        for (name, issue): (String, ProvisioningError) in [("auth", .authentication), ("network", .network), ("bad", .cloneFailed)] {
            let remote = try GitRepositoryAddress("ssh://git@example.com/\(name).git")
            await assertError(issue) {
                _ = try await service.create(.repository(remote), name: name, parent: root.url)
            }
        }
        for (name, remote) in [("HTTPS", "https://example.com/project.git"), ("SSH", "ssh://git@example.com/project.git")] {
            let target = try await service.create(.repository(try GitRepositoryAddress(remote)), name: name, parent: root.url)
            XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: target.appendingPathComponent("link").path), "../untouched")
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path).sorted(), ["HTTPS", "SSH", "tools"])
    }

    func testCancellationLeavesNoProjectOrStagingFolder() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let toolDirectory = try tools(["git"], under: root.url)
        let ready = expectation(description: "clone has started")
        let service = ProjectProvisioning(scratchRoot: root.url, tools: toolDirectory) { _, args, _, _, _ in
            let path = URL(fileURLWithPath: try XCTUnwrap(args.last))
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            ready.fulfill()
            try await Task.sleep(for: .seconds(30))
            return ProvisioningProcessResult(status: 0, output: "")
        }
        let address = try GitRepositoryAddress("https://example.com/Example.git")
        let task = Task { try await service.create(.repository(address), name: "Stopped", parent: root.url) }
        await fulfillment(of: [ready], timeout: 5)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.url.path), ["tools"])
    }

    func testCancellationStopsARealChildProcess() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let started = ContinuousClock.now
        let task = Task {
            try await ProvisioningProcess.run(URL(fileURLWithPath: "/bin/sleep"), ["15"], root.url, [:], { _ in })
        }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let result = try await task.value
        XCTAssertNotEqual(result.status, 0)
        XCTAssertLessThan(started.duration(to: .now), .seconds(4))
    }

    func testValidNextGeneratorOutputIsPublished() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let toolDirectory = try tools(["node", "create-next-app"], under: root.url)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: toolDirectory) { url, args, _, env, _ in
            XCTAssertEqual(url.lastPathComponent, "create-next-app")
            XCTAssertEqual(env["NEXT_TELEMETRY_DISABLED"], "1")
            XCTAssertTrue(args.contains("--disable-git"))
            XCTAssertTrue(args.contains("--skip-install"))
            let path = URL(fileURLWithPath: args[0])
            let app = path.appendingPathComponent("app")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data("export default function Page() { return null; }".utf8).write(to: app.appendingPathComponent("page.tsx"))
            try Data(#"{"dependencies":{"next":"1"}}"#.utf8).write(to: path.appendingPathComponent("package.json"))
            return ProvisioningProcessResult(status: 0, output: "")
        }
        let result = try await service.create(.template(.next, initializeGit: false), name: "Next", parent: root.url)
        XCTAssertEqual(try ProjectDetector().analyze(result).framework, "Next.js")
    }

    func testRealGitInitializationAndReadOnlyWorkingTreeStatus() async throws {
        try XCTSkipUnless(manager.isExecutableFile(atPath: "/usr/bin/git"))
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: ToolLocations(directories: ["/usr/bin", "/bin"]))
        let project = try await service.create(.template(.empty, initializeGit: true), name: "Git", parent: root.url)
        let marker = project.appendingPathComponent(".git")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: project.path), [".git"])
        let head = try Data(contentsOf: marker.appendingPathComponent("HEAD"))
        let clean = await ProjectGit.inspect(project)
        XCTAssertEqual(clean.repository, .present)
        XCTAssertNotNil(clean.branch)
        XCTAssertEqual(clean.worktree, .clean)
        let sample = project.appendingPathComponent("sample.txt")
        try Data("Hello".utf8).write(to: sample)
        let dirty = await ProjectGit.inspect(project)
        XCTAssertEqual(dirty.worktree, .modified)
        XCTAssertEqual(try Data(contentsOf: marker.appendingPathComponent("HEAD")), head)
        XCTAssertFalse(manager.fileExists(atPath: marker.appendingPathComponent("index").path))
        let config = marker.appendingPathComponent("config")
        let text = try String(contentsOf: config, encoding: .utf8)
        try (text + "\n[remote \"origin\"]\nurl = https://user:secret@example.com/project.git?token=secret\n")
            .write(to: config, atomically: true, encoding: .utf8)
        let remote = await ProjectGit.inspect(project)
        XCTAssertEqual(remote.remote, "https://example.com/project.git")
        XCTAssertEqual(remote.worktree, .modified)
        try (text + "\n[include]\npath = dangerous-file\n").write(to: config, atomically: true, encoding: .utf8)
        let unsupported = await ProjectGit.inspect(project)
        XCTAssertEqual(unsupported.worktree, .unavailable)
    }

    func testProvisionedImportMergesWatcherAndPreservesExistingLibraryData() async throws {
        let root = try ProvisioningScratch(root: manager.temporaryDirectory)
        let db = root.url.appendingPathComponent("library.sqlite")
        let library = try ProjectRepository(url: db)
        let collection = try await library.createCollection(name: "Course", parent: nil)
        let watch = WatchedFolder(path: root.url.path, bookmark: Data([3]))
        try await library.addWatchedFolder(watch)
        let service = ProjectProvisioning(scratchRoot: root.url, tools: ToolLocations(directories: []))
        let output = try await service.create(.template(.swiftPackage, initializeGit: false), name: "Swift", parent: root.url)
        let scan = try ProjectDiscoveryScanner().scan(root: root.url)
        let watcher = try await library.applyDiscovery(folder: watch, resolved: watch, scan: scan, stable: scan.candidates, availability: [])
        XCTAssertEqual(watcher.added, ["Swift"])
        let projects = try await library.all()
        let discovered = try XCTUnwrap(projects.first)
        let opened = Date(timeIntervalSince1970: 1234)
        try await library.update(id: discovered.id) {
            $0.ideOverride = "custom"
            $0.favorite = true
            $0.lastOpened = opened
            $0.name = "User name"
        }
        var project = try ProjectDetector().analyze(output)
        project.bookmark = Data([7])
        let imported = try await library.importProvisioned(project, collectionID: collection)
        XCTAssertEqual(imported.id, discovered.id)
        XCTAssertEqual(imported.bookmark, Data([7]))
        XCTAssertEqual(imported.name, "User name")
        XCTAssertEqual(imported.lastOpened, opened)
        XCTAssertEqual(imported.ideOverride, "custom")
        XCTAssertTrue(imported.favorite)
        let reopened = try ProjectRepository(url: db)
        let persisted = try await reopened.all()
        let collections = try await reopened.collectionSnapshot()
        let watches = try await reopened.watchedFolders()
        XCTAssertEqual(persisted, [imported])
        XCTAssertEqual(collections.members[collection], [discovered.id])
        XCTAssertEqual(watches.first?.id, watch.id)
    }

    private func tools(_ names: [String], under root: URL) throws -> ToolLocations {
        let folder = root.appendingPathComponent("tools", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        for name in names {
            let file = folder.appendingPathComponent(name)
            try Data().write(to: file)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        return ToolLocations(directories: [folder.path])
    }

    private func assertError(_ expected: ProvisioningError, _ action: () async throws -> Void) async {
        do { try await action(); XCTFail("Expected \(expected)") }
        catch { XCTAssertEqual(error as? ProvisioningError, expected) }
    }
}
