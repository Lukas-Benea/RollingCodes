import Foundation

public enum DiscoveryMode: String, CaseIterable, Codable, Sendable {
    case automatic, review, notify
}

public enum DiscoveryStatus: String, Codable, Sendable {
    case waiting, completed, partial, unavailable, permission, monitoringFailed, cancelled
}

public struct WatchedFolder: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var path: String
    public var bookmark: Data
    public var mode: DiscoveryMode = .automatic
    public var paused = false
    public var exclusions: Set<String> = []
    public var lastSuccess: Date?
    public var status: DiscoveryStatus = .waiting
    public var discoveredPaths: Set<String> = []
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }

    public init(path: String, bookmark: Data, id: UUID = UUID()) {
        self.path = path
        self.bookmark = bookmark
        self.id = id
    }
}

public struct DiscoveryCandidate: Identifiable, Codable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public var project: LibraryProject
    public let signature: [String]
    public let reliable: Bool

    public init(relativePath: String, project: LibraryProject, signature: [String], reliable: Bool) {
        self.relativePath = relativePath
        self.project = project
        self.signature = signature
        self.reliable = reliable
    }
}

public enum DiscoveryPaths {
    public static func contains(_ root: String, _ path: String) -> Bool {
        path == root || root.isEmpty || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    public static func relative(_ url: URL, to root: URL) -> String? {
        let base = root.standardizedFileURL.pathComponents
        let path = url.standardizedFileURL.pathComponents
        guard path.starts(with: base) else { return nil }
        return path.dropFirst(base.count).joined(separator: "/")
    }

    public static func excluded(_ relative: String, rules: Set<String>) -> Bool {
        let generated = relative.split(separator: "/").contains {
            $0.hasPrefix(".") || ProjectDetector.ignoredFolders.contains(String($0).lowercased())
        }
        return generated || rules.contains { contains($0, relative) }
    }

    public static func collapse(_ paths: Set<String>) -> [String] {
        var result: [String] = []
        for path in paths.sorted(by: { ($0.count, $0) < ($1.count, $1) }) {
            if !result.contains(where: { contains($0, path) }) { result.append(path) }
        }
        return result
    }
}

public struct DiscoveryScan: Sendable {
    public let coverage: [String]
    public var candidates: [DiscoveryCandidate] = []
    public var inspectedPaths: Set<String> = []
    public var partial = false
}

public enum DiscoveryError: Error, Equatable {
    case missing, permission, alreadyWatched, projectPathInUse, changed, outsideFolder, database
}

public struct ProjectDiscoveryScanner: Sendable {
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey,
        .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
    private static let sourceTypes: Set<String> = [
        "java", "kt", "swift", "sql", "py", "rs", "cs", "fs", "ts", "tsx", "js", "jsx", "html", "vue"
    ]
    private let limit: Int

    public init(limit: Int = 25_000) { self.limit = limit }

    public static func affectsDiscovery(file: URL) -> Bool {
        let name = file.lastPathComponent.lowercased()
        let ext = file.pathExtension.lowercased()
        return sourceTypes.contains(ext) || ["csproj", "fsproj", "sln", "slnx", "gradle", "kts", "iml"].contains(ext)
            || ["pom.xml", "package.json", "angular.json", "cargo.toml", "pyproject.toml",
                "requirements.txt", "pipfile", "setup.py", "readme", "readme.md"].contains(name)
            || name.hasPrefix("next.config.")
    }

    public func scan(root: URL, paths: Set<String> = [""], excluding rules: Set<String> = []) throws -> DiscoveryScan {
        let root = root.standardizedFileURL
        try verifyRoot(root)
        let coverage = DiscoveryPaths.collapse(paths)
        var result = DiscoveryScan(coverage: coverage)
        var visited = 0

        for path in coverage where !DiscoveryPaths.excluded(path, rules: rules) {
            let start = path.isEmpty ? root : root.appendingPathComponent(path, isDirectory: true)
            let startValues: URLResourceValues
            do { startValues = try start.resourceValues(forKeys: Self.keys) }
            catch {
                if !Self.isMissing(error) { result.partial = true }
                continue
            }
            guard startValues.isDirectory == true, startValues.isSymbolicLink != true,
                  start.resolvingSymlinksInPath().path == start.path else { continue }

            var inheritedMarker = false
            var ancestor = start
            while ancestor.path != root.path {
                ancestor.deleteLastPathComponent()
                guard let relative = DiscoveryPaths.relative(ancestor, to: root) else { break }
                do {
                    if try inspect(ancestor, relative: relative, inheritedMarker: true, result: &result) {
                        inheritedMarker = true
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { result.partial = true }
            }

            var queue: [(URL, Bool)] = [(start, inheritedMarker)]
            while let (directory, underProject) = queue.popLast() {
                try Task.checkCancellation()
                visited += 1
                guard visited <= limit else { result.partial = true; return result }
                guard let relative = DiscoveryPaths.relative(directory, to: root),
                      !DiscoveryPaths.excluded(relative, rules: rules),
                      directory.resolvingSymlinksInPath().path == directory.path else { continue }
                do {
                    let entries = try children(directory)
                    let isProject = try inspect(directory, relative: relative, inheritedMarker: underProject,
                                                entries: entries, result: &result)
                    for child in entries where child.values.isDirectory == true && child.values.isSymbolicLink != true {
                        guard !["xcodeproj", "xcworkspace", "app", "bundle", "framework"].contains(child.url.pathExtension.lowercased()) else { continue }
                        let childRelative = relative.isEmpty ? child.name : relative + "/" + child.name
                        if !DiscoveryPaths.excluded(childRelative, rules: rules) {
                            queue.append((child.url, underProject || isProject))
                        }
                    }
                    if queue.count + visited > limit {
                        result.partial = true
                        queue = Array(queue.suffix(max(0, limit - visited)))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { result.partial = true }
            }
        }
        return result
    }

    public func confirm(_ candidate: DiscoveryCandidate, root: URL, excluding rules: Set<String>) throws -> DiscoveryCandidate? {
        try Task.checkCancellation()
        guard !DiscoveryPaths.excluded(candidate.relativePath, rules: rules) else { return nil }
        let url = candidate.relativePath.isEmpty ? root : root.appendingPathComponent(candidate.relativePath, isDirectory: true)
        guard url.resolvingSymlinksInPath().path == url.path else { return nil }
        var result = DiscoveryScan(coverage: [])
        do { _ = try inspect(url, relative: candidate.relativePath, inheritedMarker: false, result: &result) }
        catch {
            if Self.isMissing(error) { return nil }
            throw error
        }
        guard let latest = result.candidates.first, latest.signature == candidate.signature,
              latest.project.identity == candidate.project.identity else { return nil }
        return latest
    }

    private typealias Entry = (url: URL, name: String, values: URLResourceValues)

    private func children(_ folder: URL) throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(Self.keys))
            .compactMap { url in
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: Self.keys) else { return nil }
                return (url, url.lastPathComponent, values)
            }
    }

    private func inspect(
        _ folder: URL, relative: String, inheritedMarker: Bool,
        entries: [Entry]? = nil, result: inout DiscoveryScan
    ) throws -> Bool {
        let entries = try entries ?? children(folder)
        let regular = entries.filter { $0.values.isRegularFile == true && $0.values.isSymbolicLink != true }
        let files = Dictionary(uniqueKeysWithValues: regular.map { ($0.name, $0) })
        var markers: [(Entry, Bool)] = []
        func mark(_ name: String, _ valid: (String) -> Bool) {
            if let entry = files[name] { markers.append((entry, valid(Self.read(entry.url)))) }
        }
        mark("pom.xml") { $0.contains("<project") && $0.contains("</project>") }
        mark("Package.swift") { $0.contains("swift-tools-version:") && $0.contains("Package(") }
        mark("package.json") { value in
            guard let object = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any] else { return false }
            return object["name"] is String || object["dependencies"] is [String: Any] || object["scripts"] is [String: Any]
        }
        mark("angular.json") { value in
            guard let object = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any],
                  let projects = object["projects"] as? [String: Any] else { return false }
            return !projects.isEmpty
        }
        for entry in regular where entry.name.hasPrefix("next.config.") {
            markers.append((entry, (entry.values.fileSize ?? 0) > 0))
        }
        mark("Cargo.toml") { $0.contains("[package]") || $0.contains("[workspace]") }
        mark("pyproject.toml") { $0.contains("[project]") || $0.contains("[tool.poetry]") || $0.contains("[build-system]") }
        mark("requirements.txt") { !$0.split(separator: "\n").filter { !$0.hasPrefix("#") }.isEmpty }
        mark("build.gradle") { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        mark("build.gradle.kts") { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        mark("settings.gradle") { $0.contains("rootProject") || $0.contains("include") }
        mark("settings.gradle.kts") { $0.contains("rootProject") || $0.contains("include") }
        mark("Pipfile") { $0.contains("[packages]") }
        mark("setup.py") { $0.contains("setup(") }
        for entry in regular {
            let ext = entry.url.pathExtension.lowercased()
            if ["csproj", "fsproj", "sln", "slnx"].contains(ext) {
                let value = Self.read(entry.url)
                markers.append((entry, value.contains("<Project") || value.contains("<Solution")
                    || value.contains("Microsoft Visual Studio Solution File")))
            }
        }
        for container in entries where container.values.isDirectory == true && container.values.isSymbolicLink != true {
            let ext = container.url.pathExtension.lowercased()
            guard ["xcodeproj", "xcworkspace"].contains(ext) else { continue }
            let marker = container.url.appendingPathComponent(ext == "xcodeproj" ? "project.pbxproj" : "contents.xcworkspacedata")
            let values = try? marker.resourceValues(forKeys: Self.keys)
            let validFile = values?.isRegularFile == true && values?.isSymbolicLink != true
            let text = validFile ? Self.read(marker) : ""
            markers.append(((marker, container.name, values ?? container.values),
                            ext == "xcodeproj" ? text.contains("archiveVersion") && text.contains("objects") : text.contains("<Workspace") && text.contains("FileRef")))
        }
        let git = entries.first { $0.name == ".git" && $0.values.isSymbolicLink != true }
        let head = git?.url.appendingPathComponent("HEAD")
        let headValues = try? head?.resourceValues(forKeys: Self.keys)
        let validGit = (git?.values.isDirectory == true && headValues?.isRegularFile == true && headValues?.isSymbolicLink != true
            && head.map { !Self.read($0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } == true)
            || files[".git"].map { Self.read($0.url).hasPrefix("gitdir: ") } == true
        let markerPaths = Set(markers.map { $0.0.url.path })
        let sources = regular.filter {
            !markerPaths.contains($0.url.path) && Self.sourceTypes.contains($0.url.pathExtension.lowercased())
                && ($0.values.fileSize ?? 0) > 0
        }
        let strong = !markers.isEmpty || validGit
        let valid = markers.contains(where: { $0.1 })
        let needsSource = markers.contains { Self.needsSources($0.0.name) }
            && !markers.contains { $0.1 && !Self.needsSources($0.0.name) }
        let nestedSource = needsSource && sources.isEmpty ? try sourceEvidence(folder) : nil
        let hasEvidence = !sources.isEmpty || nestedSource != nil
        let gitContent = validGit && entries.contains {
            !$0.name.hasPrefix(".") && ($0.values.fileSize ?? 0) > 0 && $0.values.isSymbolicLink != true
        }
        if result.inspectedPaths.contains(relative) { return strong }
        guard (valid && (!needsSource || hasEvidence)) || (markers.isEmpty && !inheritedMarker && (!sources.isEmpty || gitContent))
        else {
            if !inheritedMarker || strong { result.inspectedPaths.insert(relative) }
            return strong
        }

        var project = try ProjectDetector().analyze(folder, discovery: true)
        if markers.contains(where: { $0.1 && $0.0.name.hasPrefix("next.config.") }), hasEvidence {
            project.type = "Web"
            project.framework = "Next.js"
            project.language = ["ts", "tsx"].contains(sources.first?.url.pathExtension ?? "") ? "TypeScript" : "JavaScript"
            project.confidence = 0.9
        } else if validGit, project.confidence == 0 {
            project.type = "Git"
            project.confidence = 0.92
        }
        result.inspectedPaths.insert(relative)
        let reliable = (valid && project.confidence >= 0.8) || (gitContent && project.type == "Git")
        let evidence = markers.map(\.0) + Array(sources.prefix(12)) + [nestedSource, git].compactMap { $0 }
        let signature = evidence.map { entry in
            "\(entry.url.path):\(entry.values.fileSize ?? 0):\(entry.values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }.sorted()
        result.candidates.append(DiscoveryCandidate(relativePath: relative, project: project,
                                                    signature: signature, reliable: reliable))
        return strong
    }

    private static func needsSources(_ name: String) -> Bool {
        ["Package.swift", "requirements.txt", "package.json", "Cargo.toml", "angular.json",
         "settings.gradle", "settings.gradle.kts"].contains(name)
            || name.hasPrefix("next.config.")
    }

    private func sourceEvidence(_ folder: URL) throws -> Entry? {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(Self.keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        for (index, entry) in walker.enumerated() {
            try Task.checkCancellation()
            guard index < 1_500 else { break }
            guard let url = entry as? URL, let values = try? url.resourceValues(forKeys: Self.keys) else { continue }
            if values.isSymbolicLink == true || (values.isDirectory == true
                && (walker.level >= 4 || ProjectDetector.ignoredFolders.contains(url.lastPathComponent.lowercased())
                    || ["package.json", "Package.swift", "pom.xml", "Cargo.toml"].contains {
                        FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path)
                    })) {
                walker.skipDescendants()
            } else if walker.level > 1, values.isRegularFile == true, (values.fileSize ?? 0) > 0,
                      url.lastPathComponent != "Package.swift", !url.lastPathComponent.hasPrefix("next.config."),
                      Self.sourceTypes.contains(url.pathExtension.lowercased()) {
                return (url, url.lastPathComponent, values)
            }
        }
        return nil
    }

    private func verifyRoot(_ url: URL) throws {
        do {
            let values = try url.resourceValues(forKeys: Self.keys)
            guard values.isDirectory == true else { throw DiscoveryError.missing }
            guard values.isSymbolicLink != true, FileManager.default.isReadableFile(atPath: url.path) else {
                throw DiscoveryError.permission
            }
        } catch let error as DiscoveryError { throw error }
        catch { throw Self.isMissing(error) ? DiscoveryError.missing : DiscoveryError.permission }
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }

    private static func read(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: 131_072)) ?? Data(), as: UTF8.self)
    }
}

public struct PendingDiscovery: Identifiable, Sendable {
    public let folderID: UUID
    public let candidate: DiscoveryCandidate
    public var id: String { folderID.uuidString + ":" + candidate.relativePath }
}

public struct DiscoveryAvailability: Sendable {
    public let project: LibraryProject
    public let reachable: Bool

    public init(project: LibraryProject, reachable: Bool) {
        self.project = project
        self.reachable = reachable
    }
}

public struct DiscoveryCommit: Sendable {
    public var added: [String] = []
    public var pending: [String] = []
}

public struct IgnoredDiscovery: Identifiable, Sendable {
    public let path: String
    public let identity: String
    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}
