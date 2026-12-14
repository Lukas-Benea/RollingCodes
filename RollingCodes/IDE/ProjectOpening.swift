import AppKit
import RollingCodesCore
import SwiftUI
import UniformTypeIdentifiers

struct ProjectLaunchPrompt: Identifiable {
    enum Kind {
        case openWith
        case selectTarget([String])
        case failure(ProjectLaunchError)
    }

    let id = UUID()
    let projectID: UUID
    let assignment: String
    let kind: Kind
}

extension ProjectLibraryModel {
    func open(
        _ project: LibraryProject, service: IDEService, using explicitIDE: String? = nil
    ) async -> ProjectLaunchPrompt? {
        guard let repository, let current = projects.first(where: { $0.id == project.id }),
              openingProjects.insert(project.id).inserted else { return nil }
        defer { openingProjects.remove(project.id) }
        let assignment = explicitIDE ?? service.preferences.assignment(for: current)
        func prompt(_ kind: ProjectLaunchPrompt.Kind) -> ProjectLaunchPrompt {
            ProjectLaunchPrompt(projectID: project.id, assignment: assignment, kind: kind)
        }
        do {
            let access = try await resolvedAccess(current)
            defer { if access.1 { access.0.stopAccessingSecurityScopedResource() } }
            let adapter = service.adapter(for: assignment)
            let selectedTarget = adapter == .xcode ? current.xcodeTarget : current.sqlTarget
            let selection = try await Task.detached(priority: .userInitiated) {
                try ProjectTargetResolver().resolve(root: access.0, ide: adapter, preferred: selectedTarget)
            }.value
            try await update(current.id) { project in
                guard project.path == current.path, project.bookmark == current.bookmark else { return }
                project.reachable = true
                project.path = access.0.path
                project.bookmark = access.2
            }
            switch selection {
            case .choose(let urls):
                return prompt(.selectTarget(urls.map(\.lastPathComponent)))
            case .target(let target):
                try await ProjectLaunchRecorder(repository: repository).open(projectID: project.id) {
                    try await service.open(target, with: assignment)
                }
                try await refreshProjects()
                return nil
            }
        } catch let failure as ProjectLaunchError {
            if failure == .projectUnavailable {
                do {
                    try await update(current.id) { project in
                        guard project.path == current.path, project.bookmark == current.bookmark else { return }
                        project.reachable = false
                    }
                } catch { self.error = error.localizedDescription }
            }
            return prompt(.failure(failure))
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func assignIDE(_ assignment: String, to id: UUID) async {
        do { try await update(id) { $0.ideOverride = assignment } }
        catch { self.error = error.localizedDescription }
    }

    func setTarget(_ target: String?, for adapter: BuiltInIDE, projectID: UUID) async -> Bool {
        do {
            try await update(projectID) {
                if adapter == .xcode { $0.xcodeTarget = target }
                if adapter == .dataGrip { $0.sqlTarget = target }
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func chooseTarget(for id: UUID, adapter: BuiltInIDE, locale: Locale) async throws -> Bool {
        guard let project = projects.first(where: { $0.id == id }) else { return false }
        let access = try await resolvedAccess(project)
        defer { if access.1 { access.0.stopAccessingSecurityScopedResource() } }
        let panel = NSOpenPanel()
        panel.directoryURL = access.0
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = (adapter == .xcode ? ["xcworkspace", "xcodeproj", "swift"] : ["sql"])
            .compactMap { UTType(filenameExtension: $0) }
        panel.message = String(localized: LocalizedStringResource(
            "Choose an opening target inside the project folder.", locale: locale
        ))
        guard await panel.begin() == .OK, let target = panel.url else { return false }
        let relative = try await Task.detached {
            try ProjectTargetResolver().relativeTarget(target, in: access.0, for: adapter)
        }.value
        return await setTarget(relative, for: adapter, projectID: id)
    }

    func relocate(_ id: UUID) async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard await panel.begin() == .OK, let selected = panel.url else { return }
        do {
            let location = try await Task.detached {
                let active = selected.startAccessingSecurityScopedResource()
                defer { if active { selected.stopAccessingSecurityScopedResource() } }
                let folder = selected.resolvingSymlinksInPath().standardizedFileURL
                let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .fileResourceIdentifierKey, .volumeIdentifierKey])
                guard ProjectTargetResolver().accessibleDirectory(folder) else { throw ProjectLaunchError.projectUnavailable }
                let bookmark = try selected.bookmarkData(
                    options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                    includingResourceValuesForKeys: nil, relativeTo: nil
                )
                let identity: String
                if let file = values.fileResourceIdentifier, let volume = values.volumeIdentifier {
                    identity = "\(volume):\(file)"
                } else {
                    identity = folder.path
                }
                return (folder.path, identity, bookmark)
            }.value
            try await update(id) { project in
                project.path = location.0
                project.identity = location.1
                project.bookmark = location.2
                project.reachable = true
            }
        } catch {
            self.error = error is ProjectLaunchError ? "The project folder is unavailable." : error.localizedDescription
        }
    }

    private func resolvedAccess(_ project: LibraryProject) async throws -> (URL, Bool, Data?) {
        do {
            return try await Task.detached {
                let access = try Self.access(project)
                guard ProjectTargetResolver().accessibleDirectory(access.0) else {
                    if access.1 { access.0.stopAccessingSecurityScopedResource() }
                    throw ProjectLaunchError.projectUnavailable
                }
                return access
            }.value
        } catch { throw ProjectLaunchError.projectUnavailable }
    }
}

extension ProjectLaunchError {
    func message(locale: Locale) -> String {
        let key: String.LocalizationValue
        switch self {
        case .projectUnavailable: key = "The project folder is unavailable."
        case .applicationUnavailable(let name): key = "The application \(name) is unavailable."
        case .invalidTarget: key = "The selected opening target is missing or outside this project."
        case .noXcodeTarget: key = "No Xcode project, workspace, or Swift file was found."
        case .workspaceRejected: key = "macOS could not open the selected target in this application."
        }
        return String(localized: LocalizedStringResource(key, locale: locale))
    }
}
