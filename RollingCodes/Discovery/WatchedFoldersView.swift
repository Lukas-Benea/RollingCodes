import RollingCodesCore
import SwiftUI

struct WatchedFoldersView: View {
    @EnvironmentObject private var service: DiscoveryService
    @Environment(\.workspacePalette) private var palette
    @ObservedObject var library: ProjectLibraryModel
    @State private var expanded: Set<UUID> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Watched Folders").font(.system(size: 34, weight: .semibold))
                        .accessibilityIdentifier("page.watchedFolders")
                    Spacer()
                    Button { Task { await service.addFolder() } } label: {
                        Label("Watch Folder…", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("watch.add")
                    .disabled(library.repository == nil)
                }

                if service.folders.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("No watched folders").font(.headline)
                        Text("Choose a development folder to discover projects in its subfolders.")
                            .foregroundStyle(palette.secondary)
                    }
                    .padding(17)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
                }

                ForEach(service.folders) { folder in
                    folderCard(folder)
                }

                if !service.pending.isEmpty { pendingList }
                if !service.ignored.isEmpty { ignoredList }

                DiscoveryPreferencesView()
            }
            .frame(maxWidth: 850, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(palette.text)
        .background(palette.background)
    }

    private func folderCard(_ folder: WatchedFolder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "folder.badge.gearshape").font(.title3)
                    .foregroundStyle(folder.paused ? palette.secondary : palette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(folder.name).font(.headline)
                    Text(folder.path).font(.caption).foregroundStyle(palette.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer()
                Toggle("Watch", isOn: Binding(
                    get: { !folder.paused },
                    set: { active in Task { await service.edit(folder.id) { $0.paused = !active } } }
                )).toggleStyle(.switch)
                    .accessibilityIdentifier("watch.active")
                Menu {
                    Button("Scan Now") { Task { await service.scanNow(folder) } }
                        .disabled(folder.paused)
                    Button("Cancel Scan") { service.cancel(folder.id) }
                        .disabled(!service.scanning.contains(folder.id))
                    Button("Reconnect Folder…") { Task { await service.addFolder(replacing: folder) } }
                    Divider()
                    Button("Remove Watch", role: .destructive) { Task { await service.remove(folder.id) } }
                } label: {
                    Label("Watch Actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("watch.actions")
            }

            HStack {
                if service.scanning.contains(folder.id) {
                    ProgressView().controlSize(.small)
                    Text("Scanning…")
                } else if folder.paused {
                    Text("Paused").foregroundStyle(palette.secondary)
                } else {
                    Text(folder.status.title)
                        .foregroundStyle(folder.status.isWarning ? palette.error : palette.secondary)
                }
                Text("Detected projects: \(folder.discoveredPaths.count)")
                    .foregroundStyle(palette.secondary)
            }
            .font(.caption)
            .accessibilityIdentifier("watch.status")
            if let last = folder.lastSuccess {
                Text("Last successful scan: \(last.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption).foregroundStyle(palette.secondary)
            }

            DisclosureGroup("Import and Exclusions", isExpanded: isExpanded(folder.id)) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Import Mode", selection: Binding(
                        get: { folder.mode },
                        set: { mode in Task { await service.edit(folder.id) { $0.mode = mode } } }
                    )) {
                        ForEach(DiscoveryMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                    }
                    .accessibilityIdentifier("watch.mode")
                    ForEach(folder.exclusions.sorted(), id: \.self) { path in
                        HStack {
                            Image(systemName: "folder.badge.minus")
                            Text(path)
                            Spacer()
                            Button {
                                Task { await service.edit(folder.id) { $0.exclusions.remove(path) } }
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove Exclusion")
                        }
                        .font(.caption)
                    }
                    Button("Exclude Subfolder…") { Task { await service.excludeSubfolder(in: folder) } }
                }
                .padding(.top, 9)
            }
        }
        .padding(15)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(palette.outline).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watch.folder.\(folder.id)")
    }

    private var pendingList: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Discovered Projects").font(.headline)
            ForEach(service.pending) { item in
                let project = item.candidate.project
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(project.name).font(.callout.weight(.semibold))
                        Text(project.path).font(.caption).foregroundStyle(palette.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        if library.projects.contains(where: { $0.path == project.path && $0.identity != project.identity }) {
                            Text("This path belongs to an existing library entry. Confirm to reconnect it.")
                                .font(.caption).foregroundStyle(palette.secondary)
                        } else if !item.candidate.reliable {
                            Text("Detection is uncertain. Confirm the project before importing.")
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                    Spacer()
                    Button("Ignore") { Task { await service.ignore(project) } }
                    Button("Import") { Task { await service.approve(item) } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private var ignoredList: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Ignored Projects").font(.headline)
            ForEach(service.ignored) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name)
                        Text(item.path).font(.caption).foregroundStyle(palette.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Allow Discovery") { Task { await service.unignore(item) } }
                }
                .padding(12)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private func isExpanded(_ id: UUID) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) }, set: {
            if $0 { expanded.insert(id) } else { expanded.remove(id) }
        })
    }
}

struct DiscoveryPreferencesView: View {
    @EnvironmentObject private var service: DiscoveryService
    @Environment(\.workspacePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Import Mode for New Watches", selection: Binding(
                get: { service.defaultMode }, set: { service.setDefaultMode($0) }
            )) {
                ForEach(DiscoveryMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
            }
            .accessibilityIdentifier("watch.defaultMode")
            Toggle("Project Discovery Notifications", isOn: Binding(
                get: { service.notificationsEnabled },
                set: { value in Task { await service.setNotifications(value) } }
            ))
            .toggleStyle(.switch)
            if service.notificationDenied {
                Text("Allow Rolling Codes notifications in macOS System Settings.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 9))
    }
}

private extension DiscoveryMode {
    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Import Automatically"
        case .review: "Ask Before Importing"
        case .notify: "Notify Only"
        }
    }
}

private extension DiscoveryStatus {
    var isWarning: Bool {
        [.partial, .permission, .unavailable, .monitoringFailed].contains(self)
    }

    var title: LocalizedStringKey {
        switch self {
        case .waiting: "Waiting for Scan"
        case .completed: "Watching"
        case .partial: "Scan incomplete. Some folders could not be read or the scan limit was reached."
        case .unavailable: "Folder Unavailable"
        case .permission: "Folder Access Required"
        case .monitoringFailed: "Live monitoring unavailable. Use Scan Now to retry."
        case .cancelled: "Scan Cancelled"
        }
    }
}

extension DiscoveryError {
    var title: LocalizedStringKey {
        switch self {
        case .missing: "The watched folder is no longer available."
        case .permission: "Rolling Codes could not obtain read access to the folder."
        case .alreadyWatched: "This folder is already watched."
        case .projectPathInUse: "The project path already belongs to an available library entry."
        case .changed: "The project changed since detection. Scan again before importing."
        case .outsideFolder: "Choose a subfolder inside the watched folder."
        case .database: "The discovery change could not be saved."
        }
    }
}
