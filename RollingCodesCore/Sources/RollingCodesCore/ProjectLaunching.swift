import Foundation

public enum BuiltInIDE: String, CaseIterable, Sendable {
    case intelliJ = "com.jetbrains.intellij"
    case dataGrip = "com.jetbrains.datagrip"
    case xcode = "com.apple.dt.Xcode"
    case vsCode = "com.microsoft.VSCode"
    case pyCharm = "com.jetbrains.pycharm"
    case rider = "com.jetbrains.rider"

    public var name: String {
        switch self {
        case .intelliJ: "IntelliJ IDEA"
        case .dataGrip: "DataGrip"
        case .xcode: "Xcode"
        case .vsCode: "Visual Studio Code"
        case .pyCharm: "PyCharm"
        case .rider: "Rider"
        }
    }

    public var bundleIDs: [String] {
        switch self {
        case .intelliJ: [rawValue, "com.jetbrains.intellij.ce", "com.jetbrains.intellij-EAP"]
        case .dataGrip: [rawValue, "com.jetbrains.datagrip-EAP"]
        case .xcode: [rawValue]
        case .vsCode: [rawValue, "com.microsoft.VSCodeInsiders"]
        case .pyCharm: [rawValue, "com.jetbrains.pycharm.ce"]
        case .rider: [rawValue]
        }
    }

    public static func matching(_ name: String) -> Self? {
        if name.caseInsensitiveCompare("VS Code") == .orderedSame { return .vsCode }
        return allCases.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

public enum IDEProjectType: String, CaseIterable, Sendable {
    case java = "Java"
    case maven = "Maven"
    case gradle = "Gradle"
    case intelliJ = "IntelliJ"
    case sql = "SQL"
    case swift = "Swift"
    case swiftPackage = "Swift Package"
    case xcode = "Xcode"
    case angular = "Angular"
    case nextJS = "Next.js"
    case node = "Node.js"
    case web = "Web"
    case python = "Python"
    case dotNet = ".NET"
    case other = "Other Projects"

    public init(project: LibraryProject) {
        let fields = [project.framework, project.type, project.language].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let priority: [Self] = [.angular, .nextJS, .maven, .gradle, .intelliJ, .xcode, .swiftPackage,
                               .sql, .swift, .java, .python, .dotNet, .node, .web]
        if let match = priority.first(where: { fields.contains($0.rawValue.lowercased()) }) {
            self = match
        } else if fields.contains("swiftui") {
            self = .swift
        } else {
            self = .other
        }
    }

    public var recommended: BuiltInIDE {
        switch self {
        case .java, .maven, .gradle, .intelliJ: .intelliJ
        case .sql: .dataGrip
        case .swift, .swiftPackage, .xcode: .xcode
        case .python: .pyCharm
        case .dotNet: .rider
        default: .vsCode
        }
    }
}

public struct IDERegistration: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let bundleID: String
    public let path: String
    public let bookmark: Data

    public init(id: String = UUID().uuidString, name: String, bundleID: String, path: String, bookmark: Data) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.path = path
        self.bookmark = bookmark
    }
}

public struct IDEPreferences: Codable, Equatable, Sendable {
    public var defaults: [String: String] = [:]
    public var applications: [IDERegistration] = []

    public init() {}

    public func assignment(for project: LibraryProject) -> String {
        let type = IDEProjectType(project: project)
        if let override = project.ideOverride {
            if !override.isEmpty { return override }
        } else if let legacyOverride = Self.legacyOverride(for: project, type: type) {
            return legacyOverride
        }
        return defaults[type.rawValue] ?? type.recommended.rawValue
    }

    private static func legacyOverride(for project: LibraryProject, type: IDEProjectType) -> String? {
        let name = project.ide.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let builtIn = BuiltInIDE.matching(name) {
            // Milestone 3 stored the detector suggestion in the same field as manual input.
            if builtIn == type.recommended || (type == .sql && builtIn == .vsCode) { return nil }
            return builtIn.rawValue
        }
        if let registered = BuiltInIDE(rawValue: name) { return registered.rawValue }
        return name
    }

    public func name(for assignment: String) -> String {
        BuiltInIDE(rawValue: assignment)?.name
            ?? applications.first(where: { $0.id == assignment })?.name
            ?? assignment
    }
}

public enum ProjectLaunchError: Error, Equatable {
    case projectUnavailable
    case applicationUnavailable(String)
    case invalidTarget
    case noXcodeTarget
    case workspaceRejected
}

public struct ProjectTargetResolver: Sendable {
    public enum Selection: Equatable, Sendable {
        case target(URL)
        case choose([URL])
    }

    public init() {}

    public func resolve(root: URL, ide: BuiltInIDE?, preferred: String? = nil) throws -> Selection {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        guard accessibleDirectory(root) else { throw ProjectLaunchError.projectUnavailable }
        guard ide == .xcode || ide == .dataGrip else { return .target(root) }
        if let preferred {
            let url = root.appendingPathComponent(preferred)
            guard let checked = try? relativeTarget(url, in: root, for: ide),
                  checked == preferred else { throw ProjectLaunchError.invalidTarget }
            return .target(url)
        }
        guard ide == .xcode else { return .target(root) }

        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]
            )
        } catch {
            throw ProjectLaunchError.projectUnavailable
        }
        let containers = children.filter {
            ["xcworkspace", "xcodeproj"].contains($0.pathExtension.lowercased())
                && (try? relativeTarget($0, in: root, for: .xcode)) != nil
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if containers.count == 1 { return .target(containers[0]) }
        if !containers.isEmpty {
            let named = containers.filter {
                $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(root.lastPathComponent) == .orderedSame
            }
            if named.count == 1 { return .target(named[0]) }
            if named.count == 2, let project = named.first(where: { $0.pathExtension.lowercased() == "xcodeproj" }),
               let workspace = named.first(where: { $0.pathExtension.lowercased() == "xcworkspace" }),
               Self.integratesPods(workspace, project: project, root: root) {
                return .target(workspace)
            }
            return .choose(containers)
        }

        let manifest = root.appendingPathComponent("Package.swift")
        if (try? relativeTarget(manifest, in: root, for: .xcode)) != nil { return .target(manifest) }
        let sources = children.filter { (try? relativeTarget($0, in: root, for: .xcode)) != nil }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if sources.count == 1 { return .target(sources[0]) }
        if !sources.isEmpty { return .choose(sources) }
        throw ProjectLaunchError.noXcodeTarget
    }

    public func relativeTarget(_ target: URL, in root: URL, for ide: BuiltInIDE?) throws -> String {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        let resolved = target.resolvingSymlinksInPath().standardizedFileURL
        let rootComponents = root.pathComponents
        let components = resolved.pathComponents
        guard components.count > rootComponents.count, components.starts(with: rootComponents),
              FileManager.default.isReadableFile(atPath: resolved.path),
              let properties = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        else { throw ProjectLaunchError.invalidTarget }
        let ext = resolved.pathExtension.lowercased()
        switch ide {
        case .xcode where ext == "xcodeproj" || ext == "xcworkspace":
            let entry = ext == "xcodeproj" ? "project.pbxproj" : "contents.xcworkspacedata"
            let marker = resolved.appendingPathComponent(entry)
            let markerValues = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard properties.isDirectory == true, markerValues?.isRegularFile == true,
                  markerValues?.isSymbolicLink != true,
                  FileManager.default.isReadableFile(atPath: marker.path) else { throw ProjectLaunchError.invalidTarget }
        case .xcode where ext == "swift", .dataGrip where ext == "sql":
            guard properties.isRegularFile == true else { throw ProjectLaunchError.invalidTarget }
        default:
            throw ProjectLaunchError.invalidTarget
        }
        return components.dropFirst(rootComponents.count).joined(separator: "/")
    }

    public func accessibleDirectory(_ root: URL) -> Bool {
        (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && FileManager.default.isReadableFile(atPath: root.path)
    }

    private static func integratesPods(_ workspace: URL, project: URL, root: URL) -> Bool {
        let podfile = root.appendingPathComponent("Podfile")
        guard (try? podfile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let handle = try? FileHandle(forReadingFrom: workspace.appendingPathComponent("contents.xcworkspacedata"))
        else { return false }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: 65_536),
              let xml = String(data: bytes, encoding: .utf8) else { return false }
        return xml.contains("group:\(project.lastPathComponent)") && xml.contains("group:Pods/Pods.xcodeproj")
    }
}

public struct ProjectLaunchRecorder: Sendable {
    private let repository: ProjectRepository

    public init(repository: ProjectRepository) {
        self.repository = repository
    }

    public func open(projectID: UUID, dispatch: () async throws -> Void) async throws {
        try await dispatch()
        try await repository.recordSuccessfulOpen(id: projectID)
    }
}
