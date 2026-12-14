import AppKit
import RollingCodesCore
import SwiftUI
import UserNotifications

@MainActor
final class DiscoveryService: NSObject, ObservableObject {
    @Published private(set) var folders: [WatchedFolder] = []
    @Published private(set) var pending: [PendingDiscovery] = []
    @Published private(set) var ignored: [IgnoredDiscovery] = []
    @Published private(set) var scanning: Set<UUID> = []
    @Published private(set) var notificationsEnabled: Bool
    @Published private(set) var defaultMode: DiscoveryMode
    @Published var alert: DiscoveryError?
    @Published var notificationDenied = false

    private let defaults: UserDefaults
    private weak var library: ProjectLibraryModel?
    private var repository: ProjectRepository?
    private var monitors: [UUID: Monitor] = [:]
    private var starting: [UUID: UUID] = [:]
    private var locale = Locale.autoupdatingCurrent
    private var notificationBatch: [String] = []
    private var notificationTask: Task<Void, Never>?

    private final class Monitor {
        let access: DiscoveryAccess
        var stream: FolderEventStream?
        var paths: Set<String> = []
        var debounce: Task<Void, Never>?
        var job: Task<Void, Never>?
        var delayedRetry = false

        init(access: DiscoveryAccess) { self.access = access }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        notificationsEnabled = defaults.bool(forKey: "discovery.notifications")
        defaultMode = defaults.string(forKey: "discovery.defaultMode")
            .flatMap(DiscoveryMode.init(rawValue:)) ?? .automatic
        super.init()
    }

    func start(library: ProjectLibraryModel, locale: Locale) async {
        self.locale = locale
        guard repository == nil, let repository = library.repository else { return }
        self.repository = repository
        self.library = library
        UNUserNotificationCenter.current().delegate = self
        do {
            try await reload()
            for folder in folders where !folder.paused { await activate(folder) }
        } catch { alert = .database }
    }

    func updateLocale(_ value: Locale) { locale = value }

    func addFolder(replacing previous: WatchedFolder? = nil) async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if let previous { panel.directoryURL = URL(fileURLWithPath: previous.path) }
        guard await panel.begin() == .OK, let selected = panel.url, let repository else { return }
        do {
            var folder = try await Task.detached { try DiscoveryAccess.select(selected, replacing: previous) }.value
            if previous == nil { folder.mode = defaultMode }
            if let previous {
                guard !folders.contains(where: { $0.id != previous.id && $0.path == folder.path }) else {
                    throw DiscoveryError.alreadyWatched
                }
                stop(previous.id)
                try await repository.reconnectWatchedFolder(previous.id, to: folder)
            } else {
                try await repository.addWatchedFolder(folder)
            }
            try await reload()
            if !folder.paused { await activate(folders.first(where: { $0.id == folder.id }) ?? folder) }
        } catch { alert = (error as? DiscoveryError) ?? .database }
    }

    func edit(_ id: UUID, change: @escaping @Sendable (inout WatchedFolder) -> Void) async {
        guard let repository else { return }
        stop(id)
        do {
            try await repository.editWatchedFolder(id, change)
            try await reload()
            if let folder = folders.first(where: { $0.id == id }), !folder.paused { await activate(folder) }
        } catch { alert = (error as? DiscoveryError) ?? .database }
    }

    func remove(_ id: UUID) async {
        stop(id)
        do {
            try await repository?.deleteWatchedFolder(id)
            try await reload()
        } catch { alert = .database }
    }

    func scanNow(_ folder: WatchedFolder) async {
        guard !folder.paused else { return }
        if let monitor = monitors[folder.id], monitor.stream != nil {
            enqueue([""], for: folder.id, delay: .zero)
        } else {
            stop(folder.id)
            await activate(folder)
        }
    }

    func retryUnavailableFolders() async {
        for folder in folders where !folder.paused && monitors[folder.id] == nil {
            await activate(folder)
        }
    }

    func cancel(_ id: UUID) {
        guard let monitor = monitors[id] else { return }
        monitor.paths.removeAll()
        monitor.debounce?.cancel()
        monitor.debounce = nil
        monitor.job?.cancel()
    }

    func ignore(_ project: LibraryProject) async {
        do {
            try await repository?.ignoreDiscovery(project)
            try await reload()
        } catch { alert = .database }
    }

    func unignore(_ item: IgnoredDiscovery) async {
        do {
            try await repository?.unignoreDiscovery(path: item.path)
            try await reload()
            for folder in folders where !folder.paused && DiscoveryPaths.contains(folder.path, item.path) {
                await scanNow(folder)
            }
        } catch { alert = .database }
    }

    func excludeSubfolder(in folder: WatchedFolder) async {
        do {
            let access = try await Task.detached { try DiscoveryAccess(folder) }.value
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.directoryURL = access.root
            guard await panel.begin() == .OK, let url = panel.url else { return }
            guard let relative = DiscoveryPaths.relative(url.resolvingSymlinksInPath(), to: access.root),
                  !relative.isEmpty else { throw DiscoveryError.outsideFolder }
            await edit(folder.id) { $0.exclusions.insert(relative) }
        } catch { alert = (error as? DiscoveryError) ?? .permission }
    }

    func approve(_ item: PendingDiscovery) async {
        guard let repository, let folder = folders.first(where: { $0.id == item.folderID }) else { return }
        do {
            let candidate = try await Task.detached {
                let access = try DiscoveryAccess(folder)
                guard var checked = try ProjectDiscoveryScanner().confirm(
                    item.candidate, root: access.root, excluding: folder.exclusions
                ) else { throw DiscoveryError.changed }
                checked.project.bookmark = try DiscoveryAccess.makeBookmark(URL(fileURLWithPath: checked.project.path))
                return checked
            }.value
            try await repository.approveDiscovery(item, checked: candidate)
            try await reload()
            try await library?.refreshProjects()
        } catch {
            alert = (error as? DiscoveryError) ?? .database
            if !folder.paused { await scanNow(folder) }
        }
    }

    func setDefaultMode(_ mode: DiscoveryMode) {
        defaultMode = mode
        defaults.set(mode.rawValue, forKey: "discovery.defaultMode")
    }

    func setNotifications(_ value: Bool) async {
        if value {
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                notificationsEnabled = granted
                notificationDenied = !granted
            } catch {
                notificationsEnabled = false
                notificationDenied = true
            }
        } else {
            notificationsEnabled = false
            notificationTask?.cancel()
            notificationTask = nil
            notificationBatch.removeAll()
        }
        defaults.set(notificationsEnabled, forKey: "discovery.notifications")
    }

    private func reload() async throws {
        guard let repository else { return }
        folders = try await repository.watchedFolders()
        pending = try await repository.pendingDiscoveries()
        ignored = try await repository.ignoredDiscoveries()
    }

    private func activate(_ folder: WatchedFolder) async {
        guard !folder.paused, monitors[folder.id] == nil, starting[folder.id] == nil else { return }
        let activation = UUID()
        starting[folder.id] = activation
        defer { if starting[folder.id] == activation { starting[folder.id] = nil } }

        do {
            let access = try await Task.detached { try DiscoveryAccess(folder) }.value
            guard starting[folder.id] == activation, let current = folders.first(where: { $0.id == folder.id }), !current.paused,
                  current.path == folder.path, current.bookmark == folder.bookmark else { return }
            let monitor = Monitor(access: access)
            monitors[folder.id] = monitor
            monitor.stream = FolderEventStream(path: access.root.path) { [weak self, weak monitor] events in
                Task { @MainActor in
                    guard let self, let monitor, self.monitors[folder.id] === monitor else { return }
                    await self.receive(events, folderID: folder.id)
                }
            }
            enqueue([""], for: folder.id, delay: .zero)
        } catch {
            guard starting[folder.id] == activation else { return }
            let status: DiscoveryStatus = (error as? DiscoveryError) == .missing ? .unavailable : .permission
            await saveFailure(folder, status: status)
        }
    }

    private func receive(_ events: [FolderEvent], folderID: UUID) async {
        guard let monitor = monitors[folderID],
              let folder = folders.first(where: { $0.id == folderID }), !folder.paused else { return }
        if events.contains(where: \.rootChanged) {
            stop(folderID)
            await activate(folder)
            return
        }
        if events.contains(where: \.requiresFullScan) {
            enqueue([""], for: folderID)
            return
        }

        var changed: Set<String> = []
        for event in events where event.involvesContents || event.directoryMetadataChanged {
            let url = URL(fileURLWithPath: event.path).standardizedFileURL
            guard let relative = DiscoveryPaths.relative(url, to: monitor.access.root) else { continue }
            let components = relative.split(separator: "/")
            if event.created, components.suffix(2) == [".git", "HEAD"] {
                let root = components.dropLast(2).joined(separator: "/")
                if !DiscoveryPaths.excluded(root, rules: folder.exclusions) { changed.insert(root) }
                continue
            }
            guard !DiscoveryPaths.excluded(relative, rules: folder.exclusions) else { continue }
            if let bundle = components.firstIndex(where: {
                let name = $0.lowercased()
                return name.hasSuffix(".xcworkspace") || name.hasSuffix(".xcodeproj")
            }) {
                changed.insert(components.prefix(bundle).joined(separator: "/"))
            } else if event.isDirectory {
                changed.insert(relative)
            } else if ProjectDiscoveryScanner.affectsDiscovery(file: url) {
                changed.insert(components.dropLast().joined(separator: "/"))
            }
        }
        if !changed.isEmpty { enqueue(changed, for: folderID) }
    }

    private func enqueue(_ paths: Set<String>, for id: UUID, delay: Duration = .milliseconds(650)) {
        guard let monitor = monitors[id] else { return }
        monitor.paths.formUnion(paths)
        if monitor.paths.contains("") || monitor.paths.count > 64 { monitor.paths = [""] }
        guard monitor.job == nil else { return }
        // Keep a bounded debounce window during continuous activity.
        if monitor.debounce != nil && delay != .zero { return }
        monitor.debounce?.cancel()
        monitor.debounce = Task { [weak self, weak monitor] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let monitor, self.monitors[id] === monitor else { return }
            monitor.debounce = nil
            self.beginScan(id, monitor: monitor)
        }
    }

    private func beginScan(_ id: UUID, monitor: Monitor) {
        guard let folder = folders.first(where: { $0.id == id }), !folder.paused,
              let repository, !monitor.paths.isEmpty else { return }
        let paths = monitor.paths
        monitor.paths.removeAll()
        scanning.insert(id)
        monitor.job = Task { [weak self, weak monitor] in
            guard let self, let monitor else { return }
            defer {
                if self.monitors[id] === monitor {
                    self.scanning.remove(id)
                    monitor.job = nil
                    if !monitor.paths.isEmpty { self.enqueue([], for: id) }
                }
            }
            do {
                let oldProjects = try await repository.all()
                let access = monitor.access
                let work = Task.detached(priority: .utility) {
                    try await Self.scan(access: access, folder: folder, paths: paths, known: oldProjects)
                }
                let result = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard self.monitors[id] === monitor else { return }
                let saved = try await repository.applyDiscovery(folder: folder, resolved: access.folder,
                    scan: result.scan, stable: result.stable, availability: result.availability)
                if monitor.stream == nil {
                    try await repository.editWatchedFolder(id) { $0.status = .monitoringFailed }
                }
                try await reload()
                try await library?.refreshProjects()
                queueNotifications(saved.added + saved.pending)
                if !result.unstable.isEmpty, !monitor.delayedRetry {
                    monitor.delayedRetry = true
                    monitor.paths.formUnion(result.unstable)
                } else { monitor.delayedRetry = false }
            } catch is CancellationError {
                guard self.monitors[id] === monitor else { return }
                await saveFailure(folder, status: .cancelled)
            } catch {
                guard self.monitors[id] === monitor else { return }
                let status: DiscoveryStatus
                switch error as? DiscoveryError {
                case .missing: status = .unavailable
                case .permission: status = .permission
                default: status = .partial
                }
                await saveFailure(folder, status: status)
            }
        }
    }

    private nonisolated static func scan(
        access: DiscoveryAccess, folder: WatchedFolder, paths: Set<String>, known: [LibraryProject]
    ) async throws -> (scan: DiscoveryScan, stable: [DiscoveryCandidate], availability: [DiscoveryAvailability], unstable: Set<String>) {
        let scanner = ProjectDiscoveryScanner()
        var result = try scanner.scan(root: access.root, paths: paths, excluding: folder.exclusions)
        let identity = Dictionary(uniqueKeysWithValues: known.map { ($0.identity, $0) })
        var stable: [DiscoveryCandidate] = []
        var unsettled: Set<String> = []
        let work = result.candidates.filter { candidate in
            let stored = identity[candidate.project.identity]
            return stored?.path != candidate.project.path || stored?.reachable != true || stored?.bookmark == nil
        }
        if !work.isEmpty {
            // Re-read candidate evidence after the initial burst of filesystem writes.
            try await Task.sleep(for: .milliseconds(1_500))
        }
        for candidate in work {
            try Task.checkCancellation()
            do {
                if var confirmed = try scanner.confirm(candidate, root: access.root, excluding: folder.exclusions) {
                    confirmed.project.bookmark = try DiscoveryAccess.makeBookmark(URL(fileURLWithPath: confirmed.project.path))
                    stable.append(confirmed)
                } else { unsettled.insert(candidate.relativePath) }
            } catch is CancellationError { throw CancellationError() }
            catch { result.partial = true }
        }

        let availability = try known.compactMap { project -> DiscoveryAvailability? in
            try Task.checkCancellation()
            guard let relative = DiscoveryPaths.relative(URL(fileURLWithPath: project.path), to: URL(fileURLWithPath: folder.path)),
                  !DiscoveryPaths.excluded(relative, rules: folder.exclusions),
                  result.coverage.contains(where: { DiscoveryPaths.contains($0, relative) }) else { return nil }
            let url = relative.isEmpty ? access.root : access.root.appendingPathComponent(relative)
            let attributes = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .volumeIdentifierKey, .fileResourceIdentifierKey])
            let currentIdentity = attributes.flatMap { values -> String? in
                guard let volume = values.volumeIdentifier, let file = values.fileResourceIdentifier else { return nil }
                return "\(volume):\(file)"
            }
            let reachable = attributes?.isDirectory == true && attributes?.isSymbolicLink != true
                && url.resolvingSymlinksInPath().path == url.path && FileManager.default.isReadableFile(atPath: url.path)
                && url.path == project.path
                && (currentIdentity == nil || project.identity == project.path || currentIdentity == project.identity)
            return reachable != project.reachable ? DiscoveryAvailability(project: project, reachable: reachable) : nil
        }
        return (result, stable, availability, unsettled)
    }

    private func saveFailure(_ folder: WatchedFolder, status: DiscoveryStatus) async {
        do {
            try await repository?.setDiscoveryFailure(folder, status: status)
            try await reload()
            if status == .unavailable { try await library?.refreshProjects() }
        } catch { alert = .database }
    }

    private func stop(_ id: UUID) {
        starting[id] = nil
        let monitor = monitors.removeValue(forKey: id)
        monitor?.debounce?.cancel()
        monitor?.job?.cancel()
        monitor?.stream = nil
        scanning.remove(id)
    }

    private func queueNotifications(_ names: [String]) {
        guard notificationsEnabled, !names.isEmpty else { return }
        notificationBatch.append(contentsOf: names)
        guard notificationTask == nil else { return }
        notificationTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            let names = self.notificationBatch.sorted()
            self.notificationBatch.removeAll()
            self.notificationTask = nil
            guard self.notificationsEnabled, !names.isEmpty else { return }
            let content = UNMutableNotificationContent()
            let key: String.LocalizationValue = names.count == 1
                ? "New project detected: \(names[0])" : "\(names.count) new projects detected"
            content.title = String(localized: LocalizedStringResource(key, locale: self.locale))
            if names.count > 1 { content.body = names.prefix(4).joined(separator: ", ") }
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}

extension DiscoveryService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
