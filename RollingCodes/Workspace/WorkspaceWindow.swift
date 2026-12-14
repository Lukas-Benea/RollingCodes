import AppKit
import RollingCodesCore
import SwiftUI

enum WorkspaceSection: String, CaseIterable, Identifiable {
    case overview, projects, recents, favorites, collections, watchedFolders, settings

    var id: Self { self }

    var titleKey: String {
        switch self {
        case .overview: "Overview"
        case .projects: "All Projects"
        case .recents: "Recents"
        case .favorites: "Favorites"
        case .collections: "Collections"
        case .watchedFolders: "Watched Folders"
        case .settings: "Settings"
        }
    }

    var title: LocalizedStringKey { LocalizedStringKey(titleKey) }

    func windowTitle(locale: Locale) -> String {
        String(localized: LocalizedStringResource(String.LocalizationValue(titleKey), locale: locale))
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .projects: "folder"
        case .recents: "clock"
        case .favorites: "star"
        case .collections: "folder.badge.plus"
        case .watchedFolders: "eye"
        case .settings: "gearshape"
        }
    }

    var emptyTitle: LocalizedStringKey {
        switch self {
        case .overview, .projects: "No projects in your library"
        case .recents: "No recent projects"
        case .favorites: "No favorites"
        case .collections: "No collections"
        case .watchedFolders: "No watched folders"
        case .settings: "Settings"
        }
    }

    var emptyDetail: LocalizedStringKey {
        switch self {
        case .overview, .projects: "Your development projects appear here."
        case .recents: "Projects you open from Rolling Codes appear here."
        case .favorites: "Projects you mark as favorites appear here."
        case .collections: "Group projects from different locations in virtual collections."
        case .watchedFolders: "Watched folders help you find new projects automatically."
        case .settings: ""
        }
    }
}

private enum WorkspaceSelection: Hashable {
    case section(WorkspaceSection)
    case collection(UUID)
}

struct WorkspaceWindow: View {
    @EnvironmentObject private var ides: IDEService
    @EnvironmentObject private var discovery: DiscoveryService
    @EnvironmentObject private var integration: MacIntegrationController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.locale) private var locale
    @Environment(\.workspacePalette) private var palette
    @SceneStorage("workspace.section") private var storedSection = WorkspaceSection.overview.rawValue
    @SceneStorage("workspace.collection") private var storedCollection: String?
    @State private var command: CollectionCommand?
    @State private var setup: ProjectSetupMode?
    @State private var setupLaunchPrompt: ProjectLaunchPrompt?
    @State private var pendingLaunchAction: (() -> Void)?
    @State private var expanded: Set<UUID> = []
    @ObservedObject var library: ProjectLibraryModel
    let preferences: WorkspacePreferences

    private var section: WorkspaceSection { WorkspaceSection(rawValue: storedSection) ?? .overview }

    private var collection: ProjectCollection? {
        guard section == .collections, let storedCollection, let id = UUID(uuidString: storedCollection) else { return nil }
        return library.collections.collections.first { $0.id == id }
    }

    private var selection: Binding<WorkspaceSelection?> {
        Binding(get: {
            if let collection { return .collection(collection.id) }
            return .section(section)
        }, set: { selected in
            switch selected {
            case .section(let section):
                storedCollection = nil
                storedSection = section.rawValue
            case .collection(let id):
                selectCollection(id)
            case nil:
                break
            }
        })
    }

    private func selectCollection(_ id: UUID) {
        storedSection = WorkspaceSection.collections.rawValue
        storedCollection = id.uuidString
        expanded.formUnion(library.collections.path(to: id).dropLast().map(\.id))
    }

    var body: some View {
        NavigationSplitView {
            WorkspaceSidebar(selection: selection, expanded: $expanded, model: library, command: { command = $0 })
                .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 310)
        } detail: {
            Group {
                if section == .settings {
                    WorkspaceSettings(preferences: preferences)
                } else if section == .watchedFolders {
                    WatchedFoldersView(library: library)
                } else if let collection {
                    ProjectLibraryView(
                        model: library, section: .collections, collection: collection,
                        navigate: { storedSection = $0.rawValue; storedCollection = nil },
                        selectCollection: selectCollection, collectionCommand: { command = $0 }, showSetup: { setup = $0 }
                    )
                    .id(collection.id)
                } else if section == .collections {
                    CollectionsHome(model: library, command: { command = $0 }, select: selectCollection)
                } else if [.overview, .projects, .recents, .favorites].contains(section) {
                    ProjectLibraryView(model: library, section: section, navigate: { storedSection = $0.rawValue },
                                       showSetup: { setup = $0 })
                } else {
                    WorkspacePage(section: section) { storedSection = $0.rawValue }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
            .navigationTitle(Text(verbatim: collection?.name ?? section.windowTitle(locale: locale)))
        }
        .onAppear {
            integration.connect(library: library, ides: ides, appearance: preferences,
                                openWindow: openWindow, openSettings: openSettings)
        }
        .task {
            await library.load()
            await discovery.start(library: library, locale: locale)
        }
        .onChange(of: locale) {
            discovery.updateLocale(locale)
            integration.updateLocale(locale)
        }
        .onChange(of: integration.request?.id, initial: true) { handleRequest() }
        .onChange(of: library.repository != nil) { handleRequest() }
        .sheet(item: $setup, onDismiss: {
            if let prompt = setupLaunchPrompt { integration.present(prompt) }
            setupLaunchPrompt = nil
        }) { mode in
            ProjectSetupView(model: library, mode: mode, initialCollection: collection?.id) {
                setupLaunchPrompt = $0
            }
        }
        .sheet(item: $library.draft) { project in
            ProjectImportView(project: project, suggestedIDE: project.ide, cancel: { library.draft = nil }) { value in
                Task { await library.save(value) }
            }
        }
        .sheet(item: $integration.launchPrompt, onDismiss: runPendingLaunchAction) { prompt in
            launchSheet(prompt)
        }
        .alert("Library Error", isPresented: Binding(
            get: { library.error != nil }, set: { if !$0 { library.error = nil } }
        )) {
            Button("OK") { library.error = nil }
        } message: { Text(LocalizedStringKey(library.error ?? "")) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await discovery.retryUnavailableFolders() }
        }
        .alert("Project Discovery", isPresented: Binding(
            get: { discovery.alert != nil }, set: { if !$0 { discovery.alert = nil } }
        )) {
            Button("OK") { discovery.alert = nil }
        } message: {
            if let message = discovery.alert { Text(message.title) }
        }
        .onChange(of: library.collections.collections) {
            if let collection {
                expanded.formUnion(library.collections.path(to: collection.id).dropLast().map(\.id))
            }
        }
        .sheet(item: $command) { command in
            CollectionEditor(model: library, command: command, select: selectCollection)
                .themedWorkspace(preferences)
        }
        .alert("Collections", isPresented: Binding(
            get: { library.collectionError != nil }, set: { if !$0 { library.collectionError = nil } }
        )) {
            Button("OK") { library.collectionError = nil }
        } message: {
            Text(LocalizedStringKey(library.collectionError ?? ""))
        }
        .task { await ides.refresh() }
        .navigationSplitViewStyle(.balanced)
        .toolbarBackground(palette.background, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
    }

    private func handleRequest() {
        guard let request = integration.request else { return }
        switch request.action {
        case .focusSearch:
            storedSection = WorkspaceSection.projects.rawValue
            storedCollection = nil
            return
        case .create, .clone:
            guard library.repository != nil else { return }
            setup = request.action == .create ? .create : .clone
        case .add:
            guard library.repository != nil, !library.busy else { return }
            library.chooseFolder()
        }
        integration.finish(request)
    }

    private func launchSheet(_ prompt: ProjectLaunchPrompt) -> some View {
        let project = library.projects.first { $0.id == prompt.projectID }
        return ProjectLaunchSheet(
            prompt: prompt, name: project?.name ?? "", close: { integration.launchPrompt = nil },
            useIDE: { id in dismissPrompt { integration.openProject(prompt.projectID, using: id) } },
            chooseApplication: {
                dismissPrompt {
                    Task {
                        do {
                            if let id = try await ides.chooseApplication() {
                                integration.openProject(prompt.projectID, using: id)
                            }
                        } catch { showLaunchError(error) }
                    }
                }
            },
            locate: { dismissPrompt { Task { await library.relocate(prompt.projectID) } } },
            chooseTarget: { target in dismissPrompt { correctTarget(target, for: prompt) } }
        )
    }

    private func dismissPrompt(then action: @escaping () -> Void) {
        pendingLaunchAction = action
        integration.launchPrompt = nil
    }

    private func runPendingLaunchAction() {
        let action = pendingLaunchAction
        pendingLaunchAction = nil
        action?()
    }

    private func correctTarget(_ target: String?, for prompt: ProjectLaunchPrompt) {
        guard library.projects.contains(where: { $0.id == prompt.projectID }),
              let adapter = ides.adapter(for: prompt.assignment) else { return }
        Task {
            do {
                let updated: Bool
                if let target {
                    updated = await library.setTarget(target, for: adapter, projectID: prompt.projectID)
                } else {
                    updated = try await library.chooseTarget(for: prompt.projectID, adapter: adapter, locale: locale)
                }
                if updated { integration.openProject(prompt.projectID, using: prompt.assignment) }
            } catch { showLaunchError(error) }
        }
    }

    private func showLaunchError(_ error: Error) {
        library.error = (error as? ProjectLaunchError)?.message(locale: locale) ?? error.localizedDescription
    }

}

private struct WorkspaceSidebar: View {
    @Environment(\.workspacePalette) private var palette
    @Environment(\.controlActiveState) private var activeState
    @Binding var selection: WorkspaceSelection?
    @Binding var expanded: Set<UUID>
    @ObservedObject var model: ProjectLibraryModel
    let command: (CollectionCommand) -> Void
    @FocusState private var sidebarFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 32, height: 32)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.outline)
                    }
                    .accessibilityHidden(true)
                Text(verbatim: "Rolling Codes")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 19)

            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        groupTitle("Library")
                        row(.overview)
                        row(.projects)
                        row(.recents)
                        row(.favorites)
                        groupTitle("Organization").padding(.top, 12)
                        row(.collections)
                            .modifier(CollectionDropTarget(model: model, destination: nil))
                            .contextMenu { Button("New Collection") { command(.create(parent: nil)) } }
                        ForEach(visibleCollections, id: \.collection.id) { entry in
                            collectionRow(entry.collection, depth: entry.depth)
                        }
                        row(.watchedFolders)
                        row(.settings).padding(.top, 10)
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 16)
                }
                .focusable(interactions: .edit)
                .focused($sidebarFocused)
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { step(by: -1) }
                .onKeyPress(.downArrow) { step(by: 1) }
                .onKeyPress(.rightArrow) { changeDisclosure(expand: true) }
                .onKeyPress(.leftArrow) { changeDisclosure(expand: false) }
                .onChange(of: selection) {
                    if let selection { scroller.scrollTo(selection) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sidebar")
            .accessibilityIdentifier("workspace.sidebar")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.sidebar)
    }

    private func groupTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.secondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 7)
            .padding(.bottom, 2)
    }

    private func row(_ section: WorkspaceSection) -> some View {
        let key = WorkspaceSelection.section(section)
        return navigationButton(key) {
            Label(section.title, systemImage: section.symbol)
                .foregroundStyle(selection == key ? foreground(key) : palette.text)
        }
        .padding(.horizontal, 9)
        .background(rowBackground(key))
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
        .id(key)
    }

    private var visibleCollections: [(collection: ProjectCollection, depth: Int)] {
        let children = Dictionary(grouping: model.collections.collections, by: \.parentID)
        var pending = (children[nil] ?? []).reversed().map { ($0, 0) }
        var visible: [(ProjectCollection, Int)] = []
        while let (collection, depth) = pending.popLast() {
            visible.append((collection, depth))
            if expanded.contains(collection.id) {
                pending.append(contentsOf: (children[collection.id] ?? []).reversed().map { ($0, depth + 1) })
            }
        }
        return visible
    }

    private func collectionRow(_ collection: ProjectCollection, depth: Int) -> some View {
        let key = WorkspaceSelection.collection(collection.id)
        let isExpanded = expanded.contains(collection.id)
        let hasChildren = !model.collections.children(of: collection.id).isEmpty
        let count = model.collections.members[collection.id, default: []].count
        return HStack(spacing: 5) {
            if hasChildren {
                Button {
                    if isExpanded { expanded.remove(collection.id) }
                    else { expanded.insert(collection.id) }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 15, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse Collection" : "Expand Collection")
                .accessibilityIdentifier("collection.disclosure.\(collection.id)")
            } else { Color.clear.frame(width: 15, height: 22).accessibilityHidden(true) }

            CollectionDragHandle(
                item: .collection(collection.id), model: model,
                symbol: isExpanded && hasChildren ? "folder.fill" : "folder", color: foreground(key)
            )
            .frame(width: 17, height: 18)
            .help("Drag to move collection")
            .accessibilityHidden(true)

            navigationButton(key) {
                HStack(spacing: 6) {
                    Text(collection.name).lineLimit(1)
                    Spacer(minLength: 3)
                    Text(count.formatted()).font(.caption.monospacedDigit())
                        .foregroundStyle(selection == key ? foreground(key) : palette.secondary)
                        .accessibilityLabel("Projects: \(count)")
                }
            }
            .accessibilityIdentifier("sidebar.collection.\(collection.id)")

        }
        .foregroundStyle(foreground(key))
        .padding(.leading, CGFloat(8 + min(depth, 10) * 12))
        .padding(.trailing, 9)
        .background(rowBackground(key))
        .contentShape(Rectangle())
        .modifier(CollectionDropTarget(model: model, destination: collection.id))
        .contextMenu { CollectionActions(collection: collection, perform: command) }
        .id(key)
    }

    private func navigationButton<Content: View>(
        _ key: WorkspaceSelection, @ViewBuilder content: () -> Content
    ) -> some View {
        Button {
            selection = key
            sidebarFocused = true
        } label: {
            content()
                .frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == key ? .isSelected : [])
    }

    private func step(by offset: Int) -> KeyPress.Result {
        let before: [WorkspaceSection] = [.overview, .projects, .recents, .favorites, .collections]
        let keys = before.map(WorkspaceSelection.section)
            + visibleCollections.map { WorkspaceSelection.collection($0.collection.id) }
            + [.section(.watchedFolders), .section(.settings)]
        guard let selection, let index = keys.firstIndex(of: selection), keys.indices.contains(index + offset) else { return .ignored }
        self.selection = keys[index + offset]
        return .handled
    }

    private func changeDisclosure(expand: Bool) -> KeyPress.Result {
        guard case .collection(let id) = selection else { return .ignored }
        if expand {
            guard !model.collections.children(of: id).isEmpty else { return .ignored }
            expanded.insert(id)
        } else if expanded.remove(id) == nil {
            guard let parent = model.collections.path(to: id).dropLast().last else { return .ignored }
            selection = .collection(parent.id)
        }
        return .handled
    }

    private func foreground(_ key: WorkspaceSelection) -> Color {
        selection == key && activeState == .key ? .white : palette.text
    }

    private func rowBackground(_ key: WorkspaceSelection) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(selection == key ? (activeState == .key ? Color(nsColor: .selectedContentBackgroundColor) : palette.outline) : .clear)
    }
}
