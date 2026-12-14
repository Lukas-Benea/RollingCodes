import Foundation
import Darwin

public struct GitRepositoryAddress: Equatable, Sendable {
    public let url: URL
    private let gitArgument: String

    public init(_ input: String) throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 4096,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            throw ProvisioningError.invalidRepository
        }
        let value: String
        let scpStyle: Bool
        if let separator = trimmed.firstIndex(of: ":"), !trimmed.contains("://"),
           trimmed[..<separator].contains("@"), !trimmed[..<separator].contains("/") {
            let path = trimmed[trimmed.index(after: separator)...]
            value = "ssh://" + trimmed[..<separator] + (path.hasPrefix("/") ? "" : "/") + path
            scpStyle = true
        } else {
            value = trimmed
            scpStyle = false
        }
        guard var parts = URLComponents(string: value),
              let scheme = parts.scheme, ["https", "ssh"].contains(scheme.lowercased()),
              let host = parts.host, Self.isIdentifier(host, also: ".:-"),
              !host.hasPrefix("-"), parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65_535).contains($0) }) ?? true,
              parts.path.count > 1, parts.path.hasPrefix("/"),
              parts.path.rangeOfCharacter(from: .controlCharacters) == nil,
              !parts.path.contains("\\") else { throw ProvisioningError.invalidRepository }
        if let user = parts.user,
           scheme.lowercased() != "ssh" || !Self.isIdentifier(user, also: "-_.") || user.hasPrefix("-") {
            throw ProvisioningError.invalidRepository
        }
        parts.scheme = scheme.lowercased()
        guard let url = parts.url else { throw ProvisioningError.invalidRepository }
        self.url = url
        self.gitArgument = scpStyle ? trimmed : url.absoluteString
    }

    public var suggestedName: String {
        let basename = url.lastPathComponent
        return basename.lowercased().hasSuffix(".git") ? String(basename.dropLast(4)) : basename
    }

    func cloneArguments(destination: URL) -> [String] {
        ["clone", "--progress", "--no-recurse-submodules", "--template=", "--", gitArgument, destination.path]
    }

    static let safeGitOptions = [
        "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
        "-c", "protocol.allow=never", "-c", "protocol.https.allow=always", "-c", "protocol.ssh.allow=always",
        "-c", "submodule.recurse=false"
    ]

    static func cloneError(_ output: String) -> ProvisioningError {
        if ["authentication", "permission denied", "could not read username", "could not read password",
            "publickey", "access denied", "403", "401", "host key", "repository not found"].contains(where: output.contains) {
            return .authentication
        }
        if ["could not resolve", "couldn't connect", "failed to connect", "connection refused", "timed out",
            "proxy", "network is unreachable", "ssl", "tls", "network", "connection reset",
            "remote end hung up", "early eof", "could not resolve hostname"].contains(where: output.contains) {
            return .network
        }
        return .cloneFailed
    }

    static func redactedRemote(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("://"), var parts = URLComponents(string: trimmed) {
            parts.user = nil
            parts.password = nil
            parts.query = nil
            parts.fragment = nil
            guard let clean = parts.string, let address = try? Self(clean) else { return nil }
            return address.url.absoluteString
        }
        guard let address = try? Self(trimmed), var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        parts.user = nil
        return parts.string
    }

    private static func isIdentifier(_ value: String, also: String) -> Bool {
        let allowed = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" + also).map(\.asciiValue!)
        return !value.isEmpty && value.utf8.allSatisfy { allowed.contains($0) }
    }
}

public struct ProjectGit: Sendable {
    public enum Worktree: Equatable, Sendable { case clean, modified, unavailable }
    public enum Repository: Equatable, Sendable { case present, absent, unavailable }
    public let repository: Repository
    public let branch: String?
    public let detached: Bool
    public let remote: String?
    public let worktree: Worktree

    public static let unavailable = Self(repository: .unavailable, branch: nil, detached: false, remote: nil, worktree: .unavailable)

    public static func inspect(_ root: URL) async -> Self {
        let marker = root.appendingPathComponent(".git")
        guard FileManager.default.isReadableFile(atPath: root.path) else { return .unavailable }
        guard LocalGitMetadata.isDirectory(marker) else {
            let descriptor = LocalGitMetadata.read(marker)?.hasPrefix("gitdir: ") == true
            let state: Repository = descriptor ? .present : LocalGitMetadata.exists(marker) ? .unavailable : .absent
            return Self(repository: state, branch: nil, detached: false, remote: nil, worktree: .unavailable)
        }
        let head = LocalGitMetadata.read(marker.appendingPathComponent("HEAD"))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: refs/heads/"
        let branch = head.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
        let detached = head.map { [40, 64].contains($0.count) && $0.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        } } ?? false
        guard branch != nil || detached else { return .unavailable }
        let config = LocalGitMetadata.read(marker.appendingPathComponent("config"))
        let remote = config.flatMap(LocalGitMetadata.origin).flatMap(GitRepositoryAddress.redactedRemote)
        let status = await WorktreeSnapshot.status(root: root, marker: marker, config: config)
        return Self(repository: .present, branch: branch, detached: detached, remote: remote, worktree: status)
    }
}

enum LocalGitMetadata {
    static func isDirectory(_ url: URL) -> Bool {
        var data = stat()
        return lstat(url.path, &data) == 0 && data.st_mode & S_IFMT == S_IFDIR
    }

    static func exists(_ url: URL) -> Bool {
        var data = stat()
        return lstat(url.path, &data) == 0
    }

    static func read(_ url: URL) -> String? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 131_072,
              let data = try? handle.read(upToCount: 131_073) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func origin(_ config: String) -> String? {
        var inOrigin = false
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inOrigin = ["[remote \"origin\"]", "[remote.origin]"].contains(line.lowercased()) }
            if inOrigin, let (key, value) = setting(line), key == "url" {
                return value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        return nil
    }

    static func setting(_ line: String) -> (String, String)? {
        let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        return (parts[0].trimmingCharacters(in: .whitespaces).lowercased(), parts[1].trimmingCharacters(in: .whitespaces))
    }
}

/// Git only sees a bounded, private copy. A read grant may be unavailable to subprocesses,
/// and local Git configuration can instruct Git to execute programs.
private struct WorktreeSnapshot {
    var entries = 0
    var bytes: Int64 = 0

    static func status(root: URL, marker: URL, config: String?) async -> ProjectGit.Worktree {
        let tools = ToolLocations()
        guard let config, let core = safeCore(config), let git = tools.executable("git") else { return .unavailable }
        do {
            let scratch = try ProvisioningScratch(root: FileManager.default.temporaryDirectory)
            let rootCopy = scratch.url.appendingPathComponent("worktree", isDirectory: true)
            let gitCopy = rootCopy.appendingPathComponent(".git", isDirectory: true)
            let manager = FileManager.default
            try manager.createDirectory(at: gitCopy, withIntermediateDirectories: true)
            var snapshot = Self()
            for child in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where child.lastPathComponent != ".git" {
                try snapshot.copy(child, to: rootCopy.appendingPathComponent(child.lastPathComponent), allowLinks: true)
            }
            for name in ["HEAD", "index", "objects", "refs", "packed-refs", "shallow", "info/exclude", "info/attributes"] {
                let source = marker.appendingPathComponent(name)
                if name.contains("/"), LocalGitMetadata.exists(source.deletingLastPathComponent()),
                   !LocalGitMetadata.isDirectory(source.deletingLastPathComponent()) { return .unavailable }
                if name == "objects" {
                    guard LocalGitMetadata.isDirectory(source) else { return .unavailable }
                    let info = source.appendingPathComponent("info")
                    if LocalGitMetadata.exists(info), !LocalGitMetadata.isDirectory(info) { return .unavailable }
                    if LocalGitMetadata.exists(info.appendingPathComponent("alternates"))
                        || LocalGitMetadata.exists(info.appendingPathComponent("http-alternates")) { return .unavailable }
                }
                guard LocalGitMetadata.exists(source) else { continue }
                let destination = gitCopy.appendingPathComponent(name)
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try snapshot.copy(source, to: destination, allowLinks: false)
            }
            try Data(core.utf8).write(to: gitCopy.appendingPathComponent("config"), options: [.withoutOverwriting])
            let result = try await ProvisioningProcess.status(
                git, GitRepositoryAddress.safeGitOptions + ["--no-optional-locks", "status", "--porcelain=v1", "-z",
                    "--untracked-files=normal", "--ignore-submodules=none"],
                rootCopy, tools.gitEnvironment(home: scratch.url, useCredentials: false), { _ in }
            )
            try Task.checkCancellation()
            withExtendedLifetime(scratch) {}
            guard result.status == 0 else { return .unavailable }
            return result.output.contains("\0") ? .modified : result.output.isEmpty ? .clean : .unavailable
        } catch {
            return .unavailable
        }
    }

    private static func safeCore(_ config: String) -> String? {
        var section = ""
        var settings = ["[core]"]
        let flags = ["filemode", "ignorecase", "precomposeunicode", "symlinks", "logallrefupdates", "autocrlf", "safecrlf"]
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") {
                guard line.hasSuffix("]") else { return nil }
                section = String(line.dropFirst().dropLast().prefix(while: { !$0.isWhitespace && $0 != "." })).lowercased()
                if !["core", "remote", "branch", "user"].contains(section) { return nil }
            } else if section == "core" {
                guard let (key, value) = LocalGitMetadata.setting(line) else { return nil }
                if (key == "repositoryformatversion" && value == "0") || (key == "bare" && value == "false") {
                    settings.append("\(key) = \(value)")
                } else if flags.contains(key), ["true", "false", "input", "warn"].contains(value) {
                    settings.append("\(key) = \(value)")
                } else { return nil }
            } else if section.isEmpty { return nil }
        }
        return settings.joined(separator: "\n") + "\n"
    }

    private mutating func copy(_ source: URL, to destination: URL, allowLinks: Bool) throws {
        try Task.checkCancellation()
        entries += 1
        var info = stat()
        guard entries <= 5_000, lstat(source.path, &info) == 0 else { throw ProvisioningError.filesystem }
        let manager = FileManager.default
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            if source.lastPathComponent == ".git" { throw ProvisioningError.filesystem }
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            for child in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                try copy(child, to: destination.appendingPathComponent(child.lastPathComponent), allowLinks: allowLinks)
            }
        case S_IFREG:
            if source.lastPathComponent == ".git" || source.lastPathComponent == ".gitmodules" {
                throw ProvisioningError.filesystem
            }
            let fd = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw ProvisioningError.filesystem }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var current = stat()
            let limit: Int64 = 64 * 1_024 * 1_024
            guard fstat(fd, &current) == 0, current.st_mode & S_IFMT == S_IFREG,
                  current.st_dev == info.st_dev, current.st_ino == info.st_ino,
                  current.st_size >= 0, current.st_size <= limit - bytes else { throw ProvisioningError.filesystem }
            let data = try handle.read(upToCount: Int(current.st_size) + 1) ?? Data()
            guard data.count == current.st_size else { throw ProvisioningError.filesystem }
            if [".gitattributes", "attributes"].contains(source.lastPathComponent),
               String(decoding: data, as: UTF8.self).contains("filter") { throw ProvisioningError.filesystem }
            bytes += Int64(data.count)
            try data.write(to: destination, options: [.withoutOverwriting])
            let mode = NSNumber(value: UInt16(S_IRUSR | S_IWUSR) | (current.st_mode & mode_t(S_IXUSR)))
            try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: destination.path)
        case S_IFLNK where allowLinks:
            let target = try manager.destinationOfSymbolicLink(atPath: source.path)
            try manager.createSymbolicLink(atPath: destination.path, withDestinationPath: target)
        default:
            throw ProvisioningError.filesystem
        }
    }
}
