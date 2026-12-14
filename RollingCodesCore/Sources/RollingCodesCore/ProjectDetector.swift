import Foundation

/// Bounded, read-only detection. Never executes manifests, Git, or project code.
public struct ProjectDetector: Sendable {
    static let ignoredFolders: Set<String> = [
        ".git", ".build", "build", "target", "node_modules", ".venv", "venv", "dist",
        "pods", "deriveddata", ".next", "bin", "obj", "vendor", ".gradle", "__pycache__", "coverage"
    ]

    public init() {}

    public func analyze(_ selected: URL, discovery: Bool = false) throws -> LibraryProject {
        let root = selected.resolvingSymlinksInPath().standardizedFileURL
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .fileResourceIdentifierKey, .volumeIdentifierKey])
        guard values.isDirectory == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
        let usable = children.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
        let names = Set(usable.map(\.lastPathComponent))
        var files: [URL] = []
        func scan(_ directory: URL, depth: Int) throws {
            try Task.checkCancellation()
            guard depth <= (discovery ? 1 : 3), files.count < 1500 else { return }
            for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
                guard files.count < 1500 else { break }
                let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard attributes.isSymbolicLink != true else { continue }
                if attributes.isDirectory == true {
                    if !Self.ignoredFolders.contains(url.lastPathComponent.lowercased()),
                       !["xcodeproj", "xcworkspace"].contains(url.pathExtension) {
                        if discovery { try? scan(url, depth: depth + 1) }
                        else { try scan(url, depth: depth + 1) }
                    }
                } else { files.append(url) }
            }
        }
        try scan(root, depth: 0)
        try Task.checkCancellation()
        func text(_ url: URL) -> String {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let handle = try? FileHandle(forReadingFrom: url) else { return "" }
            defer { try? handle.close() }
            return String(data: (try? handle.read(upToCount: 131072)) ?? Data(), encoding: .utf8) ?? ""
        }
        func has(_ ext: String) -> Bool { files.contains { $0.pathExtension.lowercased() == ext } }
        var type = "Unknown", language = "Unknown", framework = "", ide = "Visual Studio Code", confidence = 0.0
        if names.contains("pom.xml") {
            type = "Maven"; language = "Java"; ide = "IntelliJ IDEA"; confidence = 0.99
        } else if !names.isDisjoint(with: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]) {
            type = "Gradle"; language = has("kt") && !has("java") ? "Kotlin" : "Java"; ide = "IntelliJ IDEA"; confidence = 0.98
        } else if usable.contains(where: { ["xcodeproj", "xcworkspace"].contains($0.pathExtension) }) || names.contains("Package.swift") {
            type = names.contains("Package.swift") ? "Swift Package" : "Xcode"; language = "Swift"; ide = "Xcode"; confidence = 0.98
        } else if names.contains("angular.json") {
            type = "Web"; language = "TypeScript"; framework = "Angular"; confidence = 0.99
        } else if names.contains("package.json") {
            let json = (try? JSONSerialization.jsonObject(with: Data(text(root.appendingPathComponent("package.json")).utf8))) as? [String: Any]
            let dependencies = (json?["dependencies"] as? [String: Any] ?? [:]).merging(json?["devDependencies"] as? [String: Any] ?? [:]) { a, _ in a }
            type = "Node.js"; language = has("ts") || has("tsx") ? "TypeScript" : "JavaScript"; confidence = json == nil ? 0.4 : 0.95
            if dependencies["next"] != nil { type = "Web"; framework = "Next.js" }
            else if dependencies["@angular/core"] != nil { type = "Web"; framework = "Angular" }
        } else if names.contains("Cargo.toml") {
            type = "Cargo"; language = "Rust"; confidence = 0.99
        } else if usable.contains(where: { ["csproj", "fsproj", "sln", "slnx"].contains($0.pathExtension.lowercased()) }) {
            type = ".NET"; language = has("fsproj") ? "F#" : "C#"; framework = ".NET"; ide = "Rider"; confidence = 0.98
        } else if !names.isDisjoint(with: ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]) {
            type = "Python"; language = "Python"; ide = "PyCharm"; confidence = 0.95
        } else if names.contains(".idea") || usable.contains(where: { $0.pathExtension == "iml" }) {
            type = "IntelliJ"; language = has("java") ? "Java" : has("kt") ? "Kotlin" : "Unknown"; ide = "IntelliJ IDEA"; confidence = 0.75
        } else {
            let candidates = [("java", "Java"), ("swift", "Swift"), ("sql", "SQL"), ("py", "Python"), ("rs", "Rust"), ("cs", "C#"), ("ts", "TypeScript"), ("js", "JavaScript")].filter { has($0.0) }
            if candidates.count == 1 {
                language = candidates[0].1; type = language == "SQL" ? "SQL" : "Source exercise"; confidence = 0.65
                if language == "Java" { ide = "IntelliJ IDEA" }
                if language == "Swift" { ide = "Xcode" }
                if language == "Python" { ide = "PyCharm" }
            } else if candidates.count > 1 { type = "Mixed sources"; language = candidates.map(\.1).joined(separator: ", "); confidence = 0.35 }
        }
        if language == "SQL" { ide = "DataGrip" }
        if language == "Swift", files.filter({ $0.pathExtension == "swift" }).prefix(30).contains(where: { text($0).contains("import SwiftUI") }) { framework = "SwiftUI" }
        if language == "Java", names.contains("pom.xml"), text(root.appendingPathComponent("pom.xml")).contains("spring-boot") { framework = "Spring Boot" }
        let identity: String
        if let file = values.fileResourceIdentifier, let volume = values.volumeIdentifier { identity = "\(volume):\(file)" }
        else { identity = root.path }
        var project = LibraryProject(name: root.lastPathComponent, path: root.path, identity: identity, type: type, language: language, framework: framework, ide: ide, confidence: confidence)
        project.git = names.contains(".git")
        return project
    }
}
