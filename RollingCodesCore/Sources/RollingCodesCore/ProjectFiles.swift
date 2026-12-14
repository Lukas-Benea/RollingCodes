import Foundation

public struct ProjectFile: Identifiable, Sendable, Equatable {
    public var id: String { components.joined(separator: "/") }
    public var name: String { components.last ?? "" }
    public let components: [String]
    public let kind: Kind
    public let size: Int?
    public let modifiedAt: Date?

    public enum Kind: Sendable {
        case folder, file, link, other
    }
}

public enum ProjectFileError: Error, Equatable {
    case denied, missing, invalidPath, symbolicLink, notFolder, unsupported
}

public struct ProjectFileListing: Sendable {
    public var items: [ProjectFile] = []
    public var limited = false
    public var skippedItems = false

    public init() {}
}

public struct ProjectFiles: Sendable {
    private static let keys: Set<URLResourceKey> = [
        .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey
    ]

    public init() {}

    public func url(root: URL, components: [String]) throws -> URL {
        let root = root.standardizedFileURL
        guard root.isFileURL else { throw ProjectFileError.invalidPath }
        guard try readValues(root).isSymbolicLink != true else { throw ProjectFileError.symbolicLink }
        let canonical = root.resolvingSymlinksInPath().standardizedFileURL
        var current = canonical
        let rootValues = try readValues(canonical)
        guard rootValues.isDirectory == true else { throw ProjectFileError.notFolder }
        guard FileManager.default.isReadableFile(atPath: canonical.path) else { throw ProjectFileError.denied }
        for (index, part) in components.enumerated() {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("/"), !part.utf8.contains(0) else {
                throw ProjectFileError.invalidPath
            }
            current = current.appendingPathComponent(part)
            let values = try readValues(current)
            guard values.isSymbolicLink != true else { throw ProjectFileError.symbolicLink }
            if index < components.count - 1 && values.isDirectory != true { throw ProjectFileError.notFolder }
        }
        let resolved = current.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.pathComponents.starts(with: canonical.pathComponents), resolved.path == current.path else {
            throw ProjectFileError.invalidPath
        }
        guard FileManager.default.isReadableFile(atPath: resolved.path) else { throw ProjectFileError.denied }
        return resolved
    }

    public func list(root: URL, folder: [String], query: String = "") throws -> ProjectFileListing {
        let directory = try url(root: root, components: folder)
        guard try readValues(directory).isDirectory == true else { throw ProjectFileError.notFolder }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty {
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(Self.keys)
                )
            } catch { throw Self.fileError(error) }
            var result = ProjectFileListing()
            for child in children {
                try Task.checkCancellation()
                if let item = try? entry(child, parent: folder) {
                    result.items.append(item)
                } else { result.skippedItems = true }
            }
            return result
        }

        var result = ProjectFileListing()
        var visited = 0
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(Self.keys), options: [.skipsPackageDescendants],
            errorHandler: { _, _ in result.skippedItems = true; return true }
        ) else { throw ProjectFileError.denied }
        let prefix = directory.pathComponents
        for case let child as URL in enumerator {
            try Task.checkCancellation()
            visited += 1
            if visited > 25_000 || result.items.count >= 500 {
                result.limited = true
                break
            }
            guard let values = try? readValues(child) else {
                result.skippedItems = true
                enumerator.skipDescendants()
                continue
            }
            if values.isSymbolicLink == true { enumerator.skipDescendants() }
            guard child.lastPathComponent.localizedStandardContains(term) else { continue }
            let parts = child.standardizedFileURL.pathComponents
            guard parts.count > prefix.count, parts.starts(with: prefix) else {
                result.skippedItems = true
                enumerator.skipDescendants()
                continue
            }
            result.items.append(entry(child, parent: folder + parts.dropFirst(prefix.count).dropLast(), values: values))
        }
        return result
    }

    private func entry(_ url: URL, parent: [String]) throws -> ProjectFile {
        entry(url, parent: parent, values: try readValues(url))
    }

    private func entry(_ url: URL, parent: [String], values: URLResourceValues) -> ProjectFile {
        let kind: ProjectFile.Kind
        if values.isSymbolicLink == true { kind = .link }
        else if values.isDirectory == true { kind = .folder }
        else if values.isRegularFile == true { kind = .file }
        else { kind = .other }
        return ProjectFile(components: parent + [url.lastPathComponent], kind: kind,
                           size: kind == .file ? values.fileSize : nil, modifiedAt: values.contentModificationDate)
    }

    private func readValues(_ url: URL) throws -> URLResourceValues {
        do { return try url.resourceValues(forKeys: Self.keys) }
        catch { throw Self.fileError(error) }
    }

    private static func fileError(_ error: Error) -> ProjectFileError {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return .missing
        }
        if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) { return .missing }
        return .denied
    }
}
