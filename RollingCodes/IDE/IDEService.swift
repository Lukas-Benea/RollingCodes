import AppKit
import Darwin
import RollingCodesCore
import UniformTypeIdentifiers

private struct InstalledIDE: Sendable {
    let url: URL
    let bundleID: String
    let version: String

    init?(url: URL) {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        self.url = url
        bundleID = identifier
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

struct IDEChoice: Identifiable {
    let id: String
    let name: String
    let available: Bool
}

@MainActor
final class IDEService: ObservableObject {
    @Published private(set) var preferences: IDEPreferences
    @Published private var installed: [BuiltInIDE: URL] = [:]
    @Published private var availableCustom: Set<String> = []
    private let defaults: UserDefaults
    private let workspace = NSWorkspace.shared

    init(defaults: UserDefaults) {
        self.defaults = defaults
        preferences = defaults.data(forKey: "ide.preferences")
            .flatMap { try? JSONDecoder().decode(IDEPreferences.self, from: $0) } ?? IDEPreferences()
    }

    var choices: [IDEChoice] {
        BuiltInIDE.allCases.map {
            IDEChoice(id: $0.rawValue, name: $0.name, available: installed[$0] != nil)
        } + preferences.applications.map {
            IDEChoice(id: $0.id, name: $0.name, available: availableCustom.contains($0.id))
        }
    }

    func refresh() async {
        let registered = BuiltInIDE.allCases.reduce(into: [BuiltInIDE: [URL]]()) { urls, ide in
            urls[ide] = ide.bundleIDs.flatMap { id in
                [workspace.urlForApplication(withBundleIdentifier: id)].compactMap { $0 }
                    + workspace.urlsForApplications(withBundleIdentifier: id)
            }
        }
        let custom = preferences.applications
        let discovered = await Task.detached(priority: .utility) {
            let home = Self.accountHome()
            let locations = [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
                home.appendingPathComponent("Library/Application Support/JetBrains/Toolbox/apps"),
                home.appendingPathComponent("Library/Application Support/JetBrains/Toolbox/Apps")
            ]
            let bundles = locations.flatMap(Self.applications(in:)).compactMap(InstalledIDE.init)
            let result = BuiltInIDE.allCases.reduce(into: [BuiltInIDE: URL]()) { result, ide in
                let eligible = bundles.filter { ide.bundleIDs.contains($0.bundleID) }
                let native = registered[ide] ?? []
                let preferred = native.lazy.compactMap(InstalledIDE.init).first {
                    ide.bundleIDs.contains($0.bundleID)
                }
                let scanned = eligible.sorted {
                    let version = $0.version.compare($1.version, options: .numeric)
                    return version == .orderedSame ? $0.url.path < $1.url.path : version == .orderedDescending
                }.first?.url
                // Launch Services can broker open requests for registered apps outside
                // the places where Rolling Codes can inspect app-bundle contents.
                result[ide] = preferred?.url ?? scanned ?? native.first
            }
            let customIDs = custom.compactMap { registration -> String? in
                guard let access = try? Self.access(registration) else { return nil }
                defer { if access.active { access.url.stopAccessingSecurityScopedResource() } }
                return registration.id
            }
            return (result, Set(customIDs))
        }.value
        installed = discovered.0
        if custom == preferences.applications {
            availableCustom = discovered.1
        }
    }

    func setDefault(_ assignment: String, for type: IDEProjectType) throws {
        var updated = preferences
        updated.defaults[type.rawValue] = assignment.isEmpty ? nil : assignment
        try persist(updated)
    }

    func chooseApplication() async throws -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        let (application, bookmark) = try await Task.detached(priority: .userInitiated) {
            try Self.prepareApplication(at: url)
        }.value
        let path = url.standardizedFileURL.path
        let existing = preferences.applications.first { $0.path == path && $0.bundleID == application.bundleID }
        let registration = IDERegistration(
            id: existing?.id ?? UUID().uuidString, name: url.deletingPathExtension().lastPathComponent,
            bundleID: application.bundleID, path: path, bookmark: bookmark
        )
        var updated = preferences
        updated.applications.removeAll { $0.id == registration.id }
        updated.applications.append(registration)
        updated.applications.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try persist(updated)
        availableCustom.insert(registration.id)
        return registration.id
    }

    func adapter(for id: String) -> BuiltInIDE? {
        if let ide = BuiltInIDE(rawValue: id) { return ide }
        guard let registration = preferences.applications.first(where: { $0.id == id }) else { return nil }
        return BuiltInIDE.allCases.first { $0.bundleIDs.contains(registration.bundleID) }
    }

    func open(_ target: URL, with id: String, browsingFile: Bool = false) async throws {
        if let registration = preferences.applications.first(where: { $0.id == id }) {
            let access = try Self.access(registration)
            defer { if access.active { access.url.stopAccessingSecurityScopedResource() } }
            if browsingFile { try BrowsingApplicationPolicy.validate(target, using: access.url) }
            try await dispatch(target, to: access.url, id: id)
            return
        }
        if let ide = BuiltInIDE(rawValue: id) {
            if installed[ide] == nil { await refresh() }
            if let url = installed[ide] {
                if browsingFile { try BrowsingApplicationPolicy.validate(target, using: url) }
                try await dispatch(target, to: url, id: id)
                return
            }
        }
        throw ProjectLaunchError.applicationUnavailable(preferences.name(for: id))
    }

    private func dispatch(_ target: URL, to application: URL, id: String) async throws {
        do {
            _ = try await workspace.open([target], withApplicationAt: application, configuration: .init())
        } catch {
            let failure = error as NSError
            if (failure.domain == NSOSStatusErrorDomain && [-10814, -43].contains(failure.code))
                || (failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError) {
                throw ProjectLaunchError.applicationUnavailable(preferences.name(for: id))
            }
            throw ProjectLaunchError.workspaceRejected
        }
    }

    private func persist(_ value: IDEPreferences) throws {
        defaults.set(try JSONEncoder().encode(value), forKey: "ide.preferences")
        preferences = value
    }

    private nonisolated static func prepareApplication(at url: URL) throws -> (InstalledIDE, Data) {
        let active = url.startAccessingSecurityScopedResource()
        defer { if active { url.stopAccessingSecurityScopedResource() } }
        guard let application = InstalledIDE(url: url) else {
            throw ProjectLaunchError.applicationUnavailable(url.deletingPathExtension().lastPathComponent)
        }
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil, relativeTo: nil
        )
        return (application, bookmark)
    }

    private nonisolated static func access(_ registration: IDERegistration) throws -> (url: URL, active: Bool) {
        var stale = false
        let storedURL = URL(fileURLWithPath: registration.path)
        let resolved = try? URL(
            resolvingBookmarkData: registration.bookmark, options: [.withSecurityScope, .withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &stale
        )
        for url in [resolved, storedURL].compactMap({ $0 }) {
            let active = url.startAccessingSecurityScopedResource()
            if InstalledIDE(url: url)?.bundleID == registration.bundleID { return (url, active) }
            if active { url.stopAccessingSecurityScopedResource() }
        }
        throw ProjectLaunchError.applicationUnavailable(registration.name)
    }

    private nonisolated static func accountHome() -> URL {
        // Use the account home for discovery because the app home can be the container.
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        let capacity = max(4096, sysconf(_SC_GETPW_R_SIZE_MAX))
        var buffer = [CChar](repeating: 0, count: capacity)
        return buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &record, bytes.baseAddress, bytes.count, &result) == 0,
                  result != nil, let directory = record.pw_dir else {
                return FileManager.default.homeDirectoryForCurrentUser
            }
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
    }

    private nonisolated static func applications(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let property = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if url.pathExtension.lowercased() == "app" {
                result.append(url)
                enumerator.skipDescendants()
            } else if enumerator.level >= 5 || property?.isSymbolicLink == true {
                enumerator.skipDescendants()
            }
        }
        return result
    }
}
