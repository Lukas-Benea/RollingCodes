import Foundation
import Darwin
import CProjectFilesystem

public enum ProvisioningError: Error, Equatable, Sendable {
    case invalidName, invalidRepository, invalidLocation, destinationExists, locationNotWritable
    case missingTool(String), generatorFailed(String), gitUnavailable, gitInitialization
    case authentication, network, cloneFailed, filesystem
}

public enum ProvisioningProgress: Equatable, Sendable {
    case preparing, generating, cloning(Int?), initializingGit, publishing
}

public struct ProjectProvisioning: Sendable {
    public enum Source: Sendable {
        case template(ProjectTemplate, initializeGit: Bool)
        case repository(GitRepositoryAddress)
    }

    private let scratchRoot: URL
    private let tools: ToolLocations
    private let run: ProvisioningProcess.Runner

    public init() {
        self.init(scratchRoot: FileManager.default.temporaryDirectory, tools: ToolLocations(), run: ProvisioningProcess.run)
    }

    init(scratchRoot: URL, tools: ToolLocations, run: @escaping ProvisioningProcess.Runner = ProvisioningProcess.run) {
        self.scratchRoot = scratchRoot
        self.tools = tools
        self.run = run
    }

    public static func validName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 150 && !value.hasPrefix(".")
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/\\:"))) == nil
    }

    public func missingTool(for template: ProjectTemplate) -> String? {
        guard let generator = template.generatorName else { return nil }
        if tools.executable("node") == nil { return "Node.js" }
        return tools.executable(generator) == nil ? generator : nil
    }

    public func create(
        _ source: Source, name: String, parent: URL,
        progress: @escaping @Sendable (ProvisioningProgress) -> Void = { _ in }
    ) async throws -> URL {
        guard Self.validName(name) else { throw ProvisioningError.invalidName }
        do {
            try Task.checkCancellation()
            progress(.preparing)
            let destination = try PublicationDirectory(parent)
            try destination.checkName(name)
            if case .template(let template, _) = source, let missing = missingTool(for: template) {
                throw ProvisioningError.missingTool(missing)
            }
            let temporary = try ProvisioningScratch(root: scratchRoot)
            defer { withExtendedLifetime(temporary) {} }
            let slug = Self.slug(name)
            let content = temporary.url.appendingPathComponent(slug, isDirectory: true)
            switch source {
            case .template(let template, let initializeGit):
                progress(.generating)
                if let generator = template.generatorName {
                    try await generate(template, with: generator, slug: slug, into: content)
                } else {
                    try write(template, slug: slug, into: content)
                }
                try Task.checkCancellation()
                if initializeGit {
                    progress(.initializingGit)
                    try await executeGit(["init", "--quiet", "--template="], in: content, home: temporary.url,
                                         failure: .gitInitialization)
                    guard LocalGitMetadata.isDirectory(content.appendingPathComponent(".git")) else {
                        throw ProvisioningError.gitInitialization
                    }
                }
            case .repository(let address):
                progress(.cloning(nil))
                try await executeGit(address.cloneArguments(destination: content), in: temporary.url, home: temporary.url,
                                     failure: .cloneFailed, progress: { progress(.cloning($0)) })
                guard LocalGitMetadata.isDirectory(content.appendingPathComponent(".git")) else {
                    throw ProvisioningError.cloneFailed
                }
            }
            try Task.checkCancellation()
            guard LocalGitMetadata.isDirectory(content) else { throw ProvisioningError.filesystem }
            progress(.publishing)
            return try destination.publish(content, named: name)
        } catch let error as ProvisioningError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw ProvisioningError.filesystem }
    }

    private static func slug(_ name: String) -> String {
        let ascii = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "project-" + (ascii.isEmpty ? "starter" : String(ascii.prefix(60)))
    }

    private func write(_ template: ProjectTemplate, slug: String, into root: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        for (path, text) in template.files(slug: slug) {
            try Task.checkCancellation()
            let file = root.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((text + "\n").utf8).write(to: file, options: [.withoutOverwriting])
        }
    }

    private func generate(_ template: ProjectTemplate, with generator: String, slug: String, into root: URL) async throws {
        guard let executable = tools.executable(generator) else { throw ProvisioningError.missingTool(generator) }
        let directory = root.deletingLastPathComponent()
        let arguments = template == .angular
            ? ["new", slug, "--directory", root.path, "--defaults", "--skip-install", "--skip-git", "--interactive=false"]
            : [root.path, "--yes", "--ts", "--app", "--use-npm", "--skip-install", "--disable-git"]
        let environment = tools.environment(home: directory).merging([
            "CI": "1", "NG_CLI_ANALYTICS": "false", "NEXT_TELEMETRY_DISABLED": "1"
        ]) { _, value in value }
        let failure = ProvisioningError.generatorFailed(generator)
        let result: ProvisioningProcessResult
        do { result = try await run(executable, arguments, directory, environment, { _ in }) }
        catch is CancellationError { throw CancellationError() }
        catch { throw failure }
        try Task.checkCancellation()
        let dependencies = LocalGitMetadata.read(root.appendingPathComponent("package.json")).flatMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }?["dependencies"] as? [String: Any] ?? [:]
        let sources = template == .angular ? ["src/main.ts"] : ["app/page.tsx", "src/app/page.tsx"]
        let required = template == .angular ? "@angular/core" : "next"
        guard result.status == 0, LocalGitMetadata.isDirectory(root), dependencies[required] is String,
              sources.contains(where: { LocalGitMetadata.read(root.appendingPathComponent($0))?.isEmpty == false }),
              let project = try? ProjectDetector().analyze(root), project.framework == template.title,
              !LocalGitMetadata.exists(root.appendingPathComponent(".git")) else { throw failure }
    }

    private func executeGit(
        _ arguments: [String], in directory: URL, home: URL, failure: ProvisioningError,
        progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws {
        guard let git = tools.executable("git") else { throw ProvisioningError.gitUnavailable }
        let credentialOptions = failure == .cloneFailed ? ["-c", "credential.helper=osxkeychain"] : []
        let result: ProvisioningProcessResult
        do {
            result = try await run(git, GitRepositoryAddress.safeGitOptions + credentialOptions + arguments, directory,
                                   tools.gitEnvironment(home: home, useCredentials: failure == .cloneFailed), progress)
        } catch is CancellationError { throw CancellationError() }
        catch { throw ProvisioningError.gitUnavailable }
        try Task.checkCancellation()
        if result.status != 0 {
            let output = result.output.lowercased()
            if output.contains("xcode-select:") || output.contains("unable to find utility") { throw ProvisioningError.gitUnavailable }
            guard failure == .cloneFailed else { throw failure }
            throw GitRepositoryAddress.cloneError(output)
        }
    }
}

struct ToolLocations: Sendable {
    let directories: [String]

    init(directories: [String]? = nil) {
        let defaults = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        self.directories = directories ?? (defaults + (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init).filter { $0.hasPrefix("/") })
    }

    func executable(_ name: String) -> URL? {
        if name == "git", directories.contains("/usr/bin") {
            for path in ["/Library/Developer/CommandLineTools/usr/bin/git",
                         "/Applications/Xcode.app/Contents/Developer/usr/bin/git", "/usr/bin/git"] {
                if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
            }
        }
        return directories.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func environment(home: URL) -> [String: String] {
        ["PATH": directories.joined(separator: ":"), "HOME": home.path, "LC_ALL": "C",
         "TMPDIR": home.path, "XDG_CONFIG_HOME": home.path]
    }

    func gitEnvironment(home: URL, useCredentials: Bool) -> [String: String] {
        var values = environment(home: home)
        values["GIT_TERMINAL_PROMPT"] = "0"
        values["GIT_CONFIG_NOSYSTEM"] = "1"
        values["GIT_CONFIG_GLOBAL"] = "/dev/null"
        values["GIT_OPTIONAL_LOCKS"] = "0"
        if useCredentials {
            values["GIT_SSH"] = "/usr/bin/ssh"
            values["SSH_ASKPASS_REQUIRE"] = "never"
            values["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]
        }
        return values
    }
}

struct ProvisioningScratch {
    let owner: ScratchOwner
    var url: URL { owner.url }

    init(root: URL) throws {
        var pattern = Array(root.appendingPathComponent("rollingcodes-XXXXXX", isDirectory: true).path.utf8CString)
        guard let path = pattern.withUnsafeMutableBufferPointer({ pointer in
            mkdtemp(pointer.baseAddress!).map { String(cString: $0) }
        }) else { throw ProvisioningError.filesystem }
        owner = ScratchOwner(url: URL(fileURLWithPath: path, isDirectory: true))
    }
}

final class ScratchOwner {
    let url: URL
    private let identity: FileIdentity?

    init(url: URL) {
        self.url = url
        identity = FileIdentity(path: url.path)
    }

    deinit {
        if let identity, FileIdentity(path: url.path) == identity {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t

    init?(path: String) {
        var data = stat()
        guard lstat(path, &data) == 0, data.st_mode & S_IFMT == S_IFDIR else { return nil }
        device = data.st_dev
        inode = data.st_ino
    }

    init?(descriptor: Int32) {
        var data = stat()
        guard fstat(descriptor, &data) == 0, data.st_mode & S_IFMT == S_IFDIR else { return nil }
        device = data.st_dev
        inode = data.st_ino
    }
}

private final class PublicationDirectory {
    private let url: URL
    private let descriptor: Int32
    private let identity: FileIdentity

    init(_ selected: URL) throws {
        guard selected.isFileURL, FileIdentity(path: selected.path) != nil else {
            throw ProvisioningError.invalidLocation
        }
        let path = selected.resolvingSymlinksInPath().standardizedFileURL
        let fd = open(path.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ProvisioningError.locationNotWritable }
        guard let identity = FileIdentity(descriptor: fd), FileIdentity(path: selected.path) == identity else {
            close(fd)
            throw ProvisioningError.invalidLocation
        }
        self.url = path
        self.descriptor = fd
        self.identity = identity
    }

    deinit { close(descriptor) }

    func checkName(_ name: String) throws {
        guard FileIdentity(path: url.path) == identity else { throw ProvisioningError.invalidLocation }
        var file = stat()
        if fstatat(descriptor, name, &file, AT_SYMLINK_NOFOLLOW) == 0 { throw ProvisioningError.destinationExists }
        guard errno == ENOENT, faccessat(descriptor, ".", W_OK | X_OK, 0) == 0 else {
            throw ProvisioningError.locationNotWritable
        }
    }

    func publish(_ source: URL, named name: String) throws -> URL {
        try checkName(name)
        let temporaryName = ".rollingcodes-staging-" + UUID().uuidString
        guard mkdirat(descriptor, temporaryName, S_IRWXU) == 0 else { throw ProvisioningError.locationNotWritable }
        let staging = url.appendingPathComponent(temporaryName, isDirectory: true)
        let fd = openat(descriptor, temporaryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ProvisioningError.locationNotWritable }
        defer { close(fd) }
        guard let stagingIdentity = FileIdentity(descriptor: fd),
              let item = StagedItem(name: temporaryName, descriptor: fd) else { throw ProvisioningError.invalidLocation }
        defer { item.remove(from: descriptor) }
        guard FileIdentity(path: staging.path) == stagingIdentity else { throw ProvisioningError.invalidLocation }
        try copyTree(source, into: fd, name: "content", under: item)
        try Task.checkCancellation()
        try checkName(name)
        guard FileIdentity(path: staging.path) == stagingIdentity else { throw ProvisioningError.invalidLocation }
        guard renameatx_np(fd, "content", descriptor, name, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST || errno == ENOTEMPTY ? ProvisioningError.destinationExists : ProvisioningError.locationNotWritable
        }
        return url.appendingPathComponent(name, isDirectory: true)
    }

    private func copyTree(_ source: URL, into parent: Int32, name: String, under owner: StagedItem) throws {
        try Task.checkCancellation()
        var metadata = stat()
        guard lstat(source.path, &metadata) == 0 else { throw ProvisioningError.filesystem }
        switch metadata.st_mode & S_IFMT {
        case S_IFDIR:
            guard mkdirat(parent, name, S_IRWXU) == 0 else { throw ProvisioningError.filesystem }
            let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw ProvisioningError.filesystem }
            defer { close(fd) }
            let item = try owner.register(name: name, descriptor: fd)
            for child in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                try copyTree(child, into: fd, name: child.lastPathComponent, under: item)
            }
        case S_IFREG:
            let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard input >= 0 else { throw ProvisioningError.filesystem }
            let reader = FileHandle(fileDescriptor: input, closeOnDealloc: true)
            var opened = stat()
            guard fstat(input, &opened) == 0, opened.st_dev == metadata.st_dev, opened.st_ino == metadata.st_ino else {
                throw ProvisioningError.filesystem
            }
            let mode = mode_t(S_IRUSR | S_IWUSR) | (metadata.st_mode & mode_t(S_IXUSR))
            let output = rc_open_new_file_at(parent, name, mode)
            guard output >= 0 else { throw ProvisioningError.filesystem }
            let writer = FileHandle(fileDescriptor: output, closeOnDealloc: true)
            _ = try owner.register(name: name, descriptor: output)
            while let block = try reader.read(upToCount: 1_048_576), !block.isEmpty {
                try Task.checkCancellation()
                try writer.write(contentsOf: block)
            }
            try writer.close()
        case S_IFLNK:
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: source.path)
            guard symlinkat(target, parent, name) == 0 else { throw ProvisioningError.filesystem }
            try owner.registerLink(name: name, in: parent)
        default:
            throw ProvisioningError.filesystem
        }
    }
}


/// Tracks only entries created by this publication. Cleanup never sweeps the staging directory.
private final class StagedItem {
    private let name: String
    private let device: dev_t
    private let inode: ino_t
    private let directory: Bool
    private var children: [StagedItem] = []

    init?(name: String, descriptor: Int32) {
        var node = stat()
        guard fstat(descriptor, &node) == 0 else { return nil }
        self.name = name
        device = node.st_dev
        inode = node.st_ino
        directory = node.st_mode & S_IFMT == S_IFDIR
    }

    private init(name: String, link: stat) {
        self.name = name
        device = link.st_dev
        inode = link.st_ino
        directory = false
    }

    func register(name: String, descriptor: Int32) throws -> StagedItem {
        guard let child = StagedItem(name: name, descriptor: descriptor) else { throw ProvisioningError.filesystem }
        children.append(child)
        return child
    }

    func registerLink(name: String, in parent: Int32) throws {
        var link = stat()
        guard fstatat(parent, name, &link, AT_SYMLINK_NOFOLLOW) == 0,
              link.st_mode & S_IFMT == S_IFLNK else { throw ProvisioningError.filesystem }
        children.append(StagedItem(name: name, link: link))
    }

    func remove(from parent: Int32) {
        guard stillExists(in: parent) else { return }
        if directory, !children.isEmpty {
            let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return }
            defer { close(fd) }
            var node = stat()
            guard fstat(fd, &node) == 0, node.st_dev == device, node.st_ino == inode else { return }
            for child in children.reversed() { child.remove(from: fd) }
        }
        guard stillExists(in: parent) else { return }
        _ = unlinkat(parent, name, directory ? AT_REMOVEDIR : 0)
    }

    private func stillExists(in parent: Int32) -> Bool {
        var node = stat()
        return fstatat(parent, name, &node, AT_SYMLINK_NOFOLLOW) == 0
            && node.st_dev == device && node.st_ino == inode
    }
}
