import AppKit
import RollingCodesCore
import SwiftUI

struct WorkspacePage: View {
    @Environment(\.workspacePalette) private var palette
    let section: WorkspaceSection
    let navigate: (WorkspaceSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.title)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("page.\(section.rawValue)")

                    if section == .overview {
                        Text("Your workspace for development projects.")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.secondary)
                    }
                }

                emptyState

                if section == .overview {
                    shortcuts
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.top, 35)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(palette.background)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: section == .overview ? "folder" : section.symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(section.emptyTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.text)

                Text(section.emptyDetail)
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if section == .overview {
                Button {
                    navigate(.projects)
                } label: {
                    Label("View Projects", systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("overview.viewProjects")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 174, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(palette.outline)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Quick Access")
                .font(.headline)
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 10) {
                shortcut(.recents)
                shortcut(.favorites)
            }
        }
    }

    private func shortcut(_ destination: WorkspaceSection) -> some View {
        Button {
            navigate(destination)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: destination.symbol)
                    .foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
                Text(destination.title)
                    .foregroundStyle(palette.text)
                Spacer(minLength: 5)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("overview.\(destination.rawValue)")
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.accessibilityHidden(true)
        }
    }
}

// MARK: - Persistent project library

@MainActor
final class ProjectLibraryModel: ObservableObject {
    @Published var projects: [LibraryProject] = [] {
        didSet { projectsRevision &+= 1 }
    }
    private(set) var projectsRevision = 0
    @Published var collections = CollectionSnapshot()
    @Published var collectionError: String?
    var draggedCollectionItem: CollectionDragItem?
    @Published var draft: LibraryProject?
    @Published var error: String?
    @Published var busy = false
    private(set) var repository: ProjectRepository?
    var openingProjects: Set<UUID> = []
    private var loading = false
    private var importPanel: NSOpenPanel?

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            if repository == nil {
                repository = try await Task.detached {
                    #if DEBUG
                    if let id = WorkspaceDefaults.uiTestID {
                        let root = FileManager.default.temporaryDirectory
                            .appendingPathComponent("RollingCodesUITests", isDirectory: true)
                            .appendingPathComponent(id.uuidString, isDirectory: true)
                        return try ProjectRepository(url: root.appendingPathComponent("library.sqlite"))
                    }
                    #endif
                    let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    return try ProjectRepository(url: directory.appendingPathComponent("RollingCodes/library.sqlite"))
                }.value
            }
            guard let repository else { return }
            projects = try await repository.all()
            let changes = await Task.detached { [projects] in
                projects.compactMap { original -> (LibraryProject, LibraryProject)? in
                    var project = original
                    do {
                        let (url, active, bookmark) = try Self.access(project)
                        defer { if active { url.stopAccessingSecurityScopedResource() } }
                        project.reachable = ProjectTargetResolver().accessibleDirectory(url)
                        if project.reachable { project.path = url.path; project.bookmark = bookmark }
                    } catch { project.reachable = false }
                    return project == original ? nil : (original, project)
                }
            }.value
            for (original, checked) in changes {
                try await repository.update(id: original.id) { current in
                    guard current.path == original.path, current.bookmark == original.bookmark else { return }
                    current.reachable = checked.reachable
                    current.path = checked.path
                    current.bookmark = checked.bookmark
                }
            }
            if !changes.isEmpty { try await refreshProjects() }
            try await refreshCollections()
        } catch { self.error = error.localizedDescription }
    }

    nonisolated static func access(_ project: LibraryProject) throws -> (URL, Bool, Data?) {
        guard let bookmark = project.bookmark else { return (URL(fileURLWithPath: project.path), false, nil) }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let active = url.startAccessingSecurityScopedResource()
        do {
            let refreshed = stale ? try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil) : bookmark
            return (url, active, refreshed)
        } catch {
            if active { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    func chooseFolder() {
        guard importPanel == nil, !busy, draft == nil else { return }
        let panel = NSOpenPanel()
        importPanel = panel
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.begin { response in
            defer { self.importPanel = nil }
            guard response == .OK, let url = panel.url else { return }
            self.busy = true
            Task {
                do {
                    let project = try await Task.detached {
                        let active = url.startAccessingSecurityScopedResource()
                        defer { if active { url.stopAccessingSecurityScopedResource() } }
                        var project = try ProjectDetector().analyze(url)
                        project.bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
                        return project
                    }.value
                    if self.projects.contains(where: { $0.identity == project.identity || $0.path == project.path }) { throw LibraryError.duplicate }
                    self.draft = project
                } catch { self.error = error.localizedDescription }
                self.busy = false
            }
        }
    }
    func save(_ project: LibraryProject) async {
        guard let repository else { return }
        do {
            try await repository.importManually(project)
            projects = try await repository.all()
            draft = nil
        } catch { self.error = error.localizedDescription }
    }
    func refreshProjects() async throws {
        guard let repository else { return }
        projects = try await repository.all()
    }

    func update(_ id: UUID, change: @Sendable (inout LibraryProject) -> Void) async throws {
        guard let repository else { return }
        try await repository.update(id: id, change)
        try await refreshProjects()
    }

    func edit(_ id: UUID, change: @Sendable (inout LibraryProject) -> Void) async {
        do { try await update(id, change: change) }
        catch { self.error = error.localizedDescription }
    }

    func remove(_ project: LibraryProject) async {
        do {
            try await repository?.remove(id: project.id)
            projects.removeAll { $0.id == project.id }
            try await refreshCollections()
        }
        catch { self.error = error.localizedDescription }
    }
    func reveal(_ project: LibraryProject) async {
        do {
            let result = try await Task.detached { try Self.access(project) }.value
            defer { if result.1 { result.0.stopAccessingSecurityScopedResource() } }
            guard ProjectTargetResolver().accessibleDirectory(result.0) else {
                throw ProjectLaunchError.projectUnavailable
            }
            NSWorkspace.shared.activateFileViewerSelecting([result.0])
        } catch {
            self.error = error is ProjectLaunchError ? "The project folder is unavailable." : error.localizedDescription
        }
    }
}

private struct LibraryViewRequest: Equatable, Sendable {
    let query: LibraryQuery
    let revision: Int
    let members: Set<UUID>?
    let idePreferences: IDEPreferences
}

private struct LibraryViewSnapshot: Sendable {
    let projects: [LibraryProject]
    let languages: [String]
    let types: [String]
    let ides: [String]
}

enum ProjectMetadataLabel {
    private static let builtInLabels: Set<String> = ["Unknown", "Source exercise", "Mixed sources", "Swift Package"]

    static func title(_ value: String, locale: Locale) -> String {
        guard builtInLabels.contains(value) else { return value }
        return String(localized: LocalizedStringResource(String.LocalizationValue(value), locale: locale))
    }
}

struct ProjectLibraryView: View {
    @EnvironmentObject private var ides: IDEService
    @EnvironmentObject private var integration: MacIntegrationController
    @EnvironmentObject private var discovery: DiscoveryService
    @Environment(\.locale) private var locale
    @Environment(\.workspacePalette) private var palette
    @ObservedObject var model: ProjectLibraryModel
    let section: WorkspaceSection
    var collection: ProjectCollection? = nil
    let navigate: (WorkspaceSection) -> Void
    var selectCollection: (UUID) -> Void = { _ in }
    var collectionCommand: (CollectionCommand) -> Void = { _ in }
    let showSetup: (ProjectSetupMode) -> Void
    @State private var showMembers = false
    @State private var browsing: LibraryProject?
    @State private var browseAfterDetails: LibraryProject?
    @AppStorage("library.layout", store: WorkspaceDefaults.store) private var layout = "list"
    @ScaledMetric(relativeTo: .headline) private var gridContentHeight: CGFloat = 76
    @State private var query = ""
    @State private var sort = "name"
    @State private var recentsSort = "opened"
    @State private var language = ""
    @State private var type = ""
    @State private var ide = ""
    @State private var availability = ""
    @State private var favoritesOnly = false
    @State private var details: LibraryProject?
    @State private var rename: LibraryProject?
    @State private var newName = ""
    @State private var selected: UUID?
    @FocusState private var focusedProject: UUID?
    @State private var snapshot: LibraryViewSnapshot?

    private var filterRequest: LibraryViewRequest {
        var filter = LibraryQuery()
        filter.text = query; filter.language = language; filter.type = type; filter.ide = ide
        filter.recentsOnly = section == .recents
        filter.favoritesOnly = section == .favorites || favoritesOnly
        filter.reachable = availability.isEmpty ? nil : availability == "available"
        filter.sort = section == .recents ? recentsSort : sort
        let members = collection.map { model.collections.members[$0.id, default: []] }
        return LibraryViewRequest(query: filter, revision: model.projectsRevision, members: members,
                                  idePreferences: ides.preferences)
    }

    var body: some View {
        let request = filterRequest
        let visible = snapshot?.projects ?? []
        let focusRequest = section == .projects && integration.request?.action == .focusSearch ? integration.request?.id : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let collection { collectionBreadcrumbs(collection) }
                HStack {
                    VStack(alignment: .leading) {
                        if let collection {
                            Text(collection.name).font(.system(size: 34, weight: .semibold))
                                .accessibilityIdentifier("page.collection")
                            Text("Projects: \(model.collections.members[collection.id, default: []].count)")
                                .foregroundStyle(palette.secondary)
                        } else {
                            Text(section.title).font(.system(size: 34, weight: .semibold))
                                .accessibilityIdentifier("page.\(section.rawValue)")
                            Text("Projects: \(model.projects.count)").foregroundStyle(palette.secondary)
                        }
                    }
                    Spacer()
                    Menu {
                        Button { showSetup(.create) } label: {
                            Label("New Project", systemImage: ProjectSetupMode.create.symbol)
                        }.accessibilityIdentifier("library.newProject")
                        Button { showSetup(.clone) } label: {
                            Label("Clone Repository", systemImage: ProjectSetupMode.clone.symbol)
                        }.accessibilityIdentifier("library.cloneRepository")
                    } label: {
                        Label("New…", systemImage: "plus")
                    }
                    .disabled(model.repository == nil)
                    .accessibilityIdentifier("library.create")
                    if let collection {
                        Button { showMembers = true } label: { Label("Manage Projects", systemImage: "plus") }
                            .accessibilityIdentifier("collection.manageProjects")
                        Menu {
                            CollectionActions(collection: collection, perform: collectionCommand)
                        } label: {
                            Label("Collection Actions", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                    } else {
                        if model.busy { ProgressView().controlSize(.small) }
                        Button { model.chooseFolder() } label: { Label("Add Project", systemImage: "plus") }
                            .disabled(model.busy).accessibilityIdentifier("library.add")
                    }
                }
                if section == .overview {
                    Text("Your workspace for development projects.").foregroundStyle(palette.secondary)
                    HStack {
                        Button("View Projects") { navigate(.projects) }.accessibilityIdentifier("overview.viewProjects")
                        Button("Recents") { navigate(.recents) }.accessibilityIdentifier("overview.recents")
                        Button("Favorites") { navigate(.favorites) }.accessibilityIdentifier("overview.favorites")
                    }.buttonStyle(.bordered)
                }
                ProjectSearchField(
                    text: $query,
                    placeholder: String(localized: LocalizedStringResource("Search projects", locale: locale)),
                    style: .library, focusRequest: focusRequest
                ) { id in
                    if let request = integration.request, request.id == id { integration.finish(request) }
                }
                .frame(height: 23)
                HStack {
                    Picker("Sort", selection: section == .recents ? $recentsSort : $sort) {
                        Text("Name").tag("name"); Text("Last Opened").tag("opened")
                        Text("Recently Added").tag("added"); Text("Project Type").tag("type")
                    }
                    Picker("View", selection: $layout) {
                        Image(systemName: "list.bullet").tag("list")
                        Image(systemName: "square.grid.2x2").tag("grid")
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 90)
                        .accessibilityIdentifier("library.layout")
                    Menu {
                        filter("Language", selection: $language, values: snapshot?.languages ?? [])
                        filter("Project Type", selection: $type, values: snapshot?.types ?? [])
                        filter("IDE", selection: $ide, values: snapshot?.ides ?? [])
                        Picker("Availability", selection: $availability) {
                            Text("All").tag(""); Text("Available").tag("available"); Text("Unavailable").tag("unavailable")
                        }
                        Toggle("Favorites Only", isOn: $favoritesOnly)
                        Button("Reset Filters") { language = ""; type = ""; ide = ""; availability = ""; favoritesOnly = false }
                    } label: { Label("Filters", systemImage: "line.3.horizontal.decrease.circle") }
                    Button { Task { await model.load() } } label: { Image(systemName: "arrow.clockwise") }.help("Refresh Availability")
                }
                if snapshot == nil {
                    ProgressView().frame(maxWidth: .infinity, alignment: .center).padding(24)
                } else if visible.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if let collection, model.collections.members[collection.id, default: []].isEmpty {
                            Text("No projects in this collection").font(.headline)
                            Text("Drag in projects from your library or choose Manage Projects.")
                                .foregroundStyle(palette.secondary)
                        } else if (section == .favorites && !model.projects.contains(where: \.favorite))
                                    || (section == .recents && !model.projects.contains(where: { $0.lastOpened != nil })) {
                            Text(section.emptyTitle).font(.headline)
                            Text(section.emptyDetail).foregroundStyle(palette.secondary)
                        } else {
                            Text(model.projects.isEmpty ? "No projects in your library" : "No matching projects").font(.headline)
                            Text(section == .recents ? "Projects you open from Rolling Codes appear here." : "Add a project or adjust your search and filters.")
                                .foregroundStyle(palette.secondary)
                        }
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
                } else if layout == "grid" {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250))], spacing: 14) {
                        ForEach(visible) { project in projectCard(project) }
                    }
                } else {
                    LazyVStack(spacing: 8) { ForEach(visible) { project in projectCard(project) } }
                }
            }.padding(32).frame(maxWidth: 1200).frame(maxWidth: .infinity)
        }.foregroundStyle(palette.text).background(palette.background)
            .task(id: request) { await updateSnapshot(for: request) }
            .sheet(isPresented: $showMembers) {
                if let collection { CollectionMembersPicker(model: model, collection: collection) }
            }
            .sheet(item: $browsing) { project in
                ProjectBrowserView(project: project)
            }
            .sheet(item: $details, onDismiss: {
                guard let project = browseAfterDetails else { return }
                browseAfterDetails = nil
                browsing = project
            }) { project in
                detailView(model.projects.first { $0.id == project.id } ?? project)
            }
            .alert("Rename Display Name", isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } })) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) { rename = nil }
                Button("Save") {
                    if let project = rename {
                        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task { await model.edit(project.id) { $0.name = name } }
                        rename = nil
                    }
                }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: { Text("Only the library display name changes. The folder is unchanged.") }
    }
    private func updateSnapshot(for request: LibraryViewRequest) async {
        let projects = model.projects
        let worker = Task.detached(priority: .userInitiated) {
            var enriched = [LibraryProject]()
            enriched.reserveCapacity(projects.count)
            for var project in projects {
                try Task.checkCancellation()
                let preferences = request.idePreferences
                project.ide = preferences.name(for: preferences.assignment(for: project))
                enriched.append(project)
            }
            let source = request.members.map { members in enriched.filter { members.contains($0.id) } } ?? enriched
            return LibraryViewSnapshot(
                projects: request.query.apply(to: source),
                languages: Set(enriched.map(\.language)).sorted(),
                types: Set(enriched.map(\.type)).sorted(),
                ides: Set(enriched.map(\.ide)).sorted()
            )
        }
        let result = await withTaskCancellationHandler {
            try? await worker.value
        } onCancel: {
            worker.cancel()
        }
        if let result, !Task.isCancelled, request == filterRequest { snapshot = result }
    }

    private func filter(_ title: LocalizedStringKey, selection: Binding<String>, values: [String]) -> some View {
        Picker(title, selection: selection) {
            Text("All").tag("")
            ForEach(values, id: \.self) { value in
                Text(ProjectMetadataLabel.title(value, locale: locale)).tag(value)
            }
        }
    }
    private func projectCard(_ project: LibraryProject) -> some View {
        let inGrid = layout == "grid"
        let isSelected = selected == project.id
        let favorite = favoriteButton(project)
        let browse = projectActionSlot("Browse Files", icon: "folder", id: "project.browse", visible: isSelected) {
            browsing = project
        }
        let info = projectActionSlot("Project Details", icon: "info.circle", id: "project.details.\(project.id.uuidString)") {
            details = project
        }

        return ProjectCardSurface(selected: isSelected, focused: focusedProject == project.id) {
            HStack(alignment: .top, spacing: 12) {
                CollectionDragHandle(item: .project(project.id), model: model, symbol: "folder", color: palette.accent)
                    .frame(width: 23, height: 24)
                    .help("Drag to assign project to a collection")
                    .accessibilityHidden(true)
                projectCardContent(project, inGrid: inGrid, selected: isSelected)
                if inGrid {
                    VStack(spacing: 2) {
                        favorite
                        info
                        browse
                    }
                } else {
                    HStack(spacing: 2) {
                        browse
                        info
                        favorite
                    }
                }
            }
            .frame(height: inGrid ? max(76, gridContentHeight) : nil, alignment: .topLeading)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
            .contextMenu {
                let type = IDEProjectType(project: project)
                let defaultIDE = ides.preferences.defaults[type.rawValue] ?? type.recommended.rawValue
                if defaultIDE != ides.preferences.assignment(for: project) {
                    Button("Open in Assigned IDE") { start(project) }
                }
                Button("Open in Default IDE") { start(project, using: defaultIDE) }
                Button("Open With…") {
                    integration.present(ProjectLaunchPrompt(projectID: project.id, assignment: "", kind: .openWith))
                }
                assignmentMenu(project)
                Button("Browse Files") { browsing = project }
                Divider()
                if !model.collections.collections.isEmpty { membershipMenu(project) }
                Button("Project Details") { details = project }
                Button("Toggle Favorite") { Task { await model.edit(project.id) { $0.favorite.toggle() } } }
                Button("Rename Display Name") { newName = project.name; rename = project }
                Button("Copy Project Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(project.path, forType: .string)
                }
                Button("Show in Finder") { Task { await model.reveal(project) } }
                if !project.reachable { Button("Locate Project…") { Task { await model.relocate(project.id) } } }
                if discovery.folders.contains(where: { DiscoveryPaths.contains($0.path, project.path) }),
                   !discovery.ignored.contains(where: { $0.path == project.path || $0.identity == project.identity }) {
                    Button("Ignore in Future Discovery") { Task { await discovery.ignore(project) } }
                }
                Divider()
                if let collection {
                    Button("Remove from Collection") {
                        Task { await model.setMembership(project.id, collection: collection.id, included: false) }
                    }
                } else {
                    Button("Remove from Library", role: .destructive) { Task { await model.remove(project) } }
                }
            }
    }

    private func projectCardContent(_ project: LibraryProject, inGrid: Bool, selected isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(project.name).font(.headline).lineLimit(1)
                if !project.reachable {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("Unavailable").accessibilityLabel("Unavailable")
                }
            }
            Text([project.type, project.language, project.framework]
                .map { ProjectMetadataLabel.title($0, locale: locale) }
                .filter { !$0.isEmpty }.joined(separator: " · ") + " · " + ideName(project))
                .font(.caption).foregroundStyle(palette.secondary)
                .lineLimit(inGrid ? 2 : 1, reservesSpace: true)
            Text(project.path).font(.caption).foregroundStyle(palette.secondary)
                .lineLimit(1, reservesSpace: true).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selected = project.id
            start(project)
        }
        .simultaneousGesture(TapGesture().onEnded { selected = project.id })
        .focusable()
        .focusEffectDisabled()
        .focused($focusedProject, equals: project.id)
        .onKeyPress(.space) { selected = project.id; return .handled }
        .onKeyPress(.return) { selected = project.id; start(project); return .handled }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("project.card.\(project.id.uuidString)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(.default) { selected = project.id }
        .accessibilityAction(named: Text("Open in Assigned IDE")) { start(project) }
        .accessibilityAction(named: Text("Project Details")) { details = project }
    }

    private func projectActionSlot(
        _ title: LocalizedStringKey, icon: String, id: String, visible: Bool = true, action: @escaping () -> Void
    ) -> some View {
        ZStack {
            if visible {
                Button(action: action) {
                    Image(systemName: icon)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondary)
                .help(title).accessibilityLabel(title)
                .accessibilityIdentifier(id)
            }
        }
        .frame(width: 24, height: 24)
    }

    private func favoriteButton(_ project: LibraryProject) -> some View {
        let title: LocalizedStringKey = project.favorite ? "Remove from Favorites" : "Add to Favorites"
        return Button {
            Task { await model.edit(project.id) { $0.favorite.toggle() } }
        } label: {
            Image(systemName: project.favorite ? "star.fill" : "star")
                .foregroundStyle(palette.accent)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title).accessibilityLabel(title)
        .accessibilityIdentifier("project.favorite.\(project.id.uuidString)")
    }

    private func collectionBreadcrumbs(_ collection: ProjectCollection) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button("Collections") { navigate(.collections) }.buttonStyle(.link)
                ForEach(model.collections.path(to: collection.id)) { parent in
                    Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
                    if parent.id == collection.id { Text(parent.name) }
                    else { Button(parent.name) { selectCollection(parent.id) }.buttonStyle(.link) }
                }
            }
            .font(.callout)
            .foregroundStyle(palette.secondary)
        }
        .scrollIndicators(.hidden)
    }

    private func membershipMenu(_ project: LibraryProject) -> some View {
        Menu("Collections") {
            ForEach(model.collections.collections) { collection in
                let member = model.collections.members[collection.id, default: []].contains(project.id)
                Button {
                    Task { await model.setMembership(project.id, collection: collection.id, included: !member) }
                } label: {
                    if member { Label(model.collectionPath(collection.id), systemImage: "checkmark") }
                    else { Text(model.collectionPath(collection.id)) }
                }
            }
        }
    }

    private func ideName(_ project: LibraryProject) -> String {
        ides.preferences.name(for: ides.preferences.assignment(for: project))
    }

    private func assignmentMenu(_ project: LibraryProject) -> some View {
        IDEAssignmentMenu(
            assignment: ides.preferences.assignment(for: project),
            assign: { id in Task { await model.assignIDE(id, to: project.id) } },
            add: { chooseApplication(for: project, assign: true) }
        )
    }

    private func start(_ project: LibraryProject, using assignment: String? = nil) {
        integration.openProject(project.id, using: assignment)
    }

    private func chooseApplication(for project: LibraryProject, assign: Bool) {
        Task {
            do {
                guard let id = try await ides.chooseApplication() else { return }
                if assign { await model.assignIDE(id, to: project.id) }
                else { start(project, using: id) }
            } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        model.error = (error as? ProjectLaunchError)?.message(locale: locale) ?? error.localizedDescription
    }

    private func detailView(_ project: LibraryProject) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(project.name).font(.title2)
            Form {
                LabeledContent("Project Type", value: ProjectMetadataLabel.title(project.type, locale: locale))
                LabeledContent("Language", value: ProjectMetadataLabel.title(project.language, locale: locale))
                LabeledContent("Framework", value: project.framework.isEmpty ? "—" : project.framework)
                LabeledContent("IDE", value: ideName(project))
                assignmentMenu(project)
                if let adapter = ides.adapter(for: ides.preferences.assignment(for: project)),
                   adapter == .xcode || adapter == .dataGrip {
                    let target = adapter == .xcode ? project.xcodeTarget : project.sqlTarget
                    if let target {
                        LabeledContent("Opening Target", value: target)
                        Button("Use Automatic Target") {
                            Task { _ = await model.setTarget(nil, for: adapter, projectID: project.id) }
                        }
                    }
                    Button("Choose Opening Target…") {
                        Task {
                            do { _ = try await model.chooseTarget(for: project.id, adapter: adapter, locale: locale) }
                            catch { show(error) }
                        }
                    }
                }
                if !project.reachable { Button("Locate Project…") { Task { await model.relocate(project.id) } } }
                Button("Open in Assigned IDE") {
                    details = nil
                    Task {
                        await Task.yield()
                        start(project)
                    }
                }
                LabeledContent("Location", value: project.path)
                LabeledContent("Import Date", value: project.importedAt.formatted())
                LabeledContent("Last Opened", value: project.lastOpened?.formatted() ?? "—")
                ProjectGitDetails(project: project)
                LabeledContent("Confidence", value: "\(Int(project.confidence * 100)) %")
                LabeledContent("Availability") { Text(project.reachable ? "Available" : "Unavailable") }
            }.textSelection(.enabled)
            HStack {
                Button("Browse Files") {
                    browseAfterDetails = project
                    details = nil
                }
                Spacer()
                Button("Done") { details = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 560)
    }
}

private struct ProjectCardSurface<Content: View>: View {
    @Environment(\.workspacePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let selected: Bool
    let focused: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        let transition: Animation? = reduceMotion ? nil : .easeOut(duration: 0.14)
        content()
            .background {
                ZStack {
                    shape.fill(palette.surface)
                    shape.fill(palette.text.opacity(hovered && !selected ? 0.04 : 0))
                    shape.fill(palette.accent.opacity(selected ? 0.12 : 0))
                    shape.strokeBorder(focused ? palette.secondary.opacity(0.8) :
                                        selected ? palette.accent.opacity(0.4) : palette.outline)
                }
                .animation(transition, value: hovered)
                .animation(transition, value: selected)
                .animation(transition, value: focused)
                .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
    }
}

struct ProjectImportView: View {
    @State var project: LibraryProject
    let suggestedIDE: String
    let cancel: () -> Void
    let save: (LibraryProject) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Import Project").font(.title2)
            Text(project.path).font(.caption).textSelection(.enabled)
            Form {
                TextField("Name", text: $project.name)
                TextField("Project Type", text: $project.type)
                TextField("Language", text: $project.language)
                TextField("Framework", text: $project.framework)
                TextField("IDE", text: $project.ide)
                LabeledContent("Confidence", value: "\(Int(project.confidence * 100)) %")
                if project.confidence < 0.8 { Text("Detection is uncertain. Please check and correct the fields.").foregroundStyle(.orange) }
                ProjectGitDetails(project: project)
            }
            Text("Import stores library metadata only. Project files remain unchanged.").font(.caption)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Import") {
                    var value = project
                    let entered = value.ide.trimmingCharacters(in: .whitespacesAndNewlines)
                    value.ideOverride = entered == suggestedIDE ? "" : (BuiltInIDE.matching(entered)?.rawValue ?? entered)
                    save(value)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(28).frame(width: 540)
    }
}
