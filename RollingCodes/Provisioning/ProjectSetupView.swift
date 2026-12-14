import AppKit
import RollingCodesCore
import SwiftUI

enum ProjectSetupMode: String, Identifiable {
    case create, clone
    var id: Self { self }
    var title: LocalizedStringKey { self == .create ? "New Project" : "Clone Repository" }
    var symbol: String { self == .create ? "folder.badge.plus" : "arrow.down.to.line" }
}

struct ProjectSetupView: View {
    private enum Step: String, CaseIterable {
        case source, name, location, options, review

        func title(_ mode: ProjectSetupMode) -> LocalizedStringKey {
            switch self {
            case .source: mode == .create ? "Template" : "Repository"
            case .name: "Name"
            case .location: "Location"
            case .options: "Options"
            case .review: "Review"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.workspacePalette) private var palette
    @EnvironmentObject private var ides: IDEService
    @ObservedObject var model: ProjectLibraryModel
    let mode: ProjectSetupMode
    let initialCollection: UUID?
    let onLaunchPrompt: (ProjectLaunchPrompt) -> Void
    @State private var step = Step.source
    @State private var category = ProjectTemplate.Category.swift
    @State private var language = "Swift"
    @State private var template = ProjectTemplate.swiftPackage
    @State private var repositoryInput = ""
    @State private var name = ""
    @State private var parent: URL?
    @State private var panel: NSOpenPanel?
    @State private var initializeGit = false
    @State private var openInIDE = false
    @State private var collectionID: UUID?
    @State private var progress: ProvisioningProgress?
    @State private var task: Task<Void, Never>?
    @State private var stopRequested = false
    @State private var published: URL?
    @State private var imported: LibraryProject?
    @State private var problem: ProjectSetupIssue?

    private let provisioner = ProjectProvisioning()
    private var address: GitRepositoryAddress? { try? GitRepositoryAddress(repositoryInput) }
    private var effectiveName: String { name.isEmpty && mode == .clone ? address?.suggestedName ?? "" : name }
    private var destination: URL? {
        guard ProjectProvisioning.validName(effectiveName) else { return nil }
        return parent?.resolvingSymlinksInPath().appendingPathComponent(effectiveName, isDirectory: true)
    }
    private var languages: [String] {
        Array(Set(ProjectTemplate.allCases.filter { $0.category == category }.map(\.language))).sorted()
    }
    private var availableTemplates: [ProjectTemplate] {
        ProjectTemplate.allCases.filter { $0.category == category && $0.language == language }
    }
    private var canAdvance: Bool {
        switch step {
        case .source: mode == .clone ? address != nil : provisioner.missingTool(for: template) == nil
        case .name: ProjectProvisioning.validName(effectiveName)
        case .location: parent != nil
        case .options: true
        case .review: destination != nil && model.repository != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 24, weight: .medium)).foregroundStyle(palette.accent)
                    .frame(width: 46, height: 46)
                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(mode.title).font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(22)

            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { entry in
                    Text(entry.title(mode))
                        .font(.caption.weight(entry == step ? .semibold : .regular))
                        .foregroundStyle(entry == step ? palette.text : palette.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(entry == step ? palette.accent.opacity(0.13) : .clear, in: Capsule())
                        .accessibilityAddTraits(entry == step ? .isSelected : [])
                    if entry != .review {
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(palette.secondary).accessibilityHidden(true)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let imported { success(imported) }
                    else if let progress, task != nil { progressView(progress) }
                    else { stepContent }
                    if let problem {
                        Label(problem.key, systemImage: stopRequested ? "stop.circle" : "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                            .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.outline) }
                            .accessibilityIdentifier("setup.issue")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            }
            Divider()
            footer.padding(16)
        }
        .frame(width: 590, height: 475)
        .background(palette.background).foregroundStyle(palette.text)
        .interactiveDismissDisabled(task != nil || panel != nil)
        .onAppear { collectionID = initialCollection }
        .onChange(of: category) { _, _ in
            if let first = languages.first { language = first }
            if let first = availableTemplates.first { template = first }
        }
        .onChange(of: language) { _, _ in
            if !availableTemplates.contains(template), let first = availableTemplates.first { template = first }
        }
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        case .source:
            if mode == .create {
                Form {
                    Picker("Project Type", selection: $category) {
                        ForEach(ProjectTemplate.Category.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                    Picker("Language", selection: $language) {
                        ForEach(languages, id: \.self) { Text(LocalizedStringKey($0)).tag($0) }
                    }
                    Picker("Template", selection: $template) {
                        ForEach(availableTemplates, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                    }.accessibilityIdentifier("setup.template")
                }
                if let generator = template.generatorName {
                    Label("External Generator", systemImage: "terminal").font(.headline)
                    Text("Uses \(generator) and Node.js. Dependencies are installed separately.").foregroundStyle(palette.secondary)
                    if let missing = provisioner.missingTool(for: template) {
                        Label("Required tool unavailable: \(missing)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(palette.text)
                    }
                } else {
                    Label("Built-in Template", systemImage: "shippingbox").font(.headline)
                    Text("Rolling Codes creates the starter files locally.").foregroundStyle(palette.secondary)
                }
            } else {
                Text("Git Repository URL").font(.headline)
                TextField("Git Repository URL", text: $repositoryInput, prompt: Text("https://example.com/team/project.git"))
                    .labelsHidden().textFieldStyle(.roundedBorder).accessibilityIdentifier("setup.repository")
                Text("Enter an HTTPS or SSH URL. Leave credentials out of the URL.")
                    .foregroundStyle(palette.secondary)
                if !repositoryInput.isEmpty, address == nil {
                    Label("Enter a valid HTTPS or SSH repository URL.", systemImage: "exclamationmark.triangle")
                }
            }
        case .name:
            Text(mode == .create ? "Project Name" : "Local Project Name").font(.headline)
            TextField("Project Name", text: $name, prompt: Text(verbatim: mode == .clone ? address?.suggestedName ?? "" : ""))
                .labelsHidden().textFieldStyle(.roundedBorder).accessibilityIdentifier("setup.name")
            Text(mode == .create ? "This name is also used for the project folder." : "Leave this blank to use the repository name.")
                .foregroundStyle(palette.secondary)
            if !effectiveName.isEmpty, !ProjectProvisioning.validName(effectiveName) {
                Label("Enter a valid folder name.", systemImage: "exclamationmark.triangle")
            }
        case .location:
            Text("Parent Folder").font(.headline)
            Text("Select the folder that will contain the new project.").foregroundStyle(palette.secondary)
            Button { chooseParent() } label: { Label("Choose Location…", systemImage: "folder") }
                .accessibilityIdentifier("setup.chooseLocation").disabled(panel != nil)
            if let destination { locationLabel(destination) }
        case .options:
            Form {
                if mode == .create { Toggle("Initialize Git Repository", isOn: $initializeGit) }
                Picker("Collection", selection: $collectionID) {
                    Text("None").tag(nil as UUID?)
                    ForEach(model.collections.collections) { item in
                        Text(model.collectionPath(item.id)).tag(Optional(item.id))
                    }
                }
                Toggle("Open in Assigned IDE", isOn: $openInIDE)
            }
        case .review:
            if let published {
                locationLabel(published)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                    GridRow { Text("Name").foregroundStyle(palette.secondary); Text(effectiveName) }
                    if mode == .create {
                        GridRow { Text("Template").foregroundStyle(palette.secondary); Text(LocalizedStringKey(template.title)) }
                        GridRow { Text("Initialize Git Repository").foregroundStyle(palette.secondary); Text(initializeGit ? "Yes" : "No") }
                    } else if let address {
                        GridRow { Text("Repository Host").foregroundStyle(palette.secondary); Text(verbatim: address.url.host ?? "—") }
                    }
                    if let collectionID {
                        GridRow { Text("Collection").foregroundStyle(palette.secondary); Text(model.collectionPath(collectionID)) }
                    }
                    GridRow { Text("Open in Assigned IDE").foregroundStyle(palette.secondary); Text(openInIDE ? "Yes" : "No") }
                }
                if let destination { locationLabel(destination) }
            }
        }
    }

    private func chooseParent() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.resolvesAliases = false
        picker.allowsMultipleSelection = false
        picker.prompt = String(localized: LocalizedStringResource("Select Location", locale: locale))
        picker.message = String(localized: LocalizedStringResource("Select the folder that will contain the new project.", locale: locale))
        panel = picker
        picker.begin { response in
            let selection = response == .OK ? picker.url : nil
            Task { @MainActor in
                if let selection {
                    parent = selection
                    problem = nil
                }
                panel = nil
            }
        }
    }

    private func locationLabel(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Full Destination", systemImage: "folder").font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondary)
            Text(url.path).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .accessibilityIdentifier("setup.destination")
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.outline) }
    }

    private func success(_ project: LibraryProject) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(mode == .create ? "Project Created" : "Repository Cloned", systemImage: "checkmark.circle.fill")
                .font(.title3.weight(.semibold)).foregroundStyle(palette.accent)
                .accessibilityIdentifier("setup.success")
            Text("Added to the library.").foregroundStyle(palette.secondary)
            locationLabel(URL(fileURLWithPath: project.path))
        }
    }

    private func progressView(_ value: ProvisioningProgress) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(progressTitle(value)).font(.headline)
            if case .cloning(let percent?) = value {
                ProgressView(value: Double(percent), total: 100).tint(palette.accent)
            } else {
                ProgressView().controlSize(.small)
            }
            if let destination { locationLabel(destination) }
        }
        .accessibilityIdentifier("setup.progress")
    }

    private func progressTitle(_ value: ProvisioningProgress) -> LocalizedStringKey {
        if stopRequested { return "Stopping…" }
        switch value {
        case .preparing: return "Checking Destination…"
        case .generating: return "Generating Project Files…"
        case .cloning: return "Cloning Repository…"
        case .initializingGit: return "Initializing Git…"
        case .publishing: return published == nil ? "Saving Project…" : "Adding to Library…"
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            if task != nil {
                Spacer()
                if published == nil {
                    Button("Stop", role: .cancel) {
                        stopRequested = true
                        task?.cancel()
                    }.disabled(stopRequested)
                }
            } else if imported != nil {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            } else if published != nil {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Retry Library Import") { start(includeCollection: false) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(panel != nil)
                    
                Spacer()
                if let index = Step.allCases.firstIndex(of: step), index > 0 {
                    Button("Back") { step = Step.allCases[index - 1]; problem = nil }.disabled(panel != nil)
                }
                if step == .review {
                    Button(mode == .create ? "Create Project" : "Clone Repository") { start() }
                        .keyboardShortcut(.defaultAction).disabled(!canAdvance)
                        .accessibilityIdentifier("setup.confirm")
                } else {
                    Button("Continue") {
                        if let index = Step.allCases.firstIndex(of: step) { step = Step.allCases[index + 1] }
                    }.keyboardShortcut(.defaultAction).disabled(!canAdvance || panel != nil)
                        .accessibilityIdentifier("setup.continue")
                }
            }
        }
    }

    private func start(includeCollection: Bool = true) {
        guard task == nil, let parent, let storage = model.repository else { return }
        let source: ProjectProvisioning.Source
        switch mode {
        case .create: source = .template(template, initializeGit: initializeGit)
        case .clone:
            guard let address else { return }
            source = .repository(address)
        }
        let name = effectiveName
        let selectedCollection = includeCollection ? collectionID : nil
        problem = nil
        stopRequested = false
        progress = published == nil ? .preparing : .publishing
        task = Task {
            let active = parent.startAccessingSecurityScopedResource()
            defer {
                if active { parent.stopAccessingSecurityScopedResource() }
                task = nil
                progress = nil
            }
            do {
                let url: URL
                if let published { url = published }
                else {
                    url = try await provisioner.create(source, name: name, parent: parent) { value in
                        Task { @MainActor in
                            if task != nil, published == nil { progress = value }
                        }
                    }
                    published = url
                }
                let record = try await Task.detached(priority: .userInitiated) {
                    var record = try ProjectDetector().analyze(url)
                    if case .template(let template, _) = source { template.classify(&record) }
                    else if record.confidence == 0 { record.type = "Git" }
                    record.ide = IDEProjectType(project: record).recommended.name
                    record.ideOverride = ""
                    record.bookmark = try DiscoveryAccess.makeBookmark(url)
                    return record
                }.value
                let project = try await storage.importProvisioned(record, collectionID: selectedCollection)
                try await model.refreshProjects()
                try await model.refreshCollections()
                imported = project
                if openInIDE, let prompt = await model.open(project, service: ides) { onLaunchPrompt(prompt) }
            } catch is CancellationError {
                problem = .stopped
            } catch {
                problem = published != nil ? .library : .provisioning(error as? ProvisioningError ?? .filesystem)
            }
        }
    }
}

private enum ProjectSetupIssue {
    case stopped, library, provisioning(ProvisioningError)

    var key: LocalizedStringKey {
        switch self {
        case .stopped: "Operation stopped."
        case .library: "The project was saved. Retry to add it to the library without a collection."
        case .provisioning(let error):
            switch error {
            case .invalidName: "Enter a valid folder name."
            case .invalidRepository: "Enter a valid HTTPS or SSH repository URL."
            case .invalidLocation: "Select an accessible folder as the destination."
            case .destinationExists: "An item with that name already exists at the destination."
            case .locationNotWritable: "Rolling Codes cannot write to the selected folder."
            case .missingTool(let tool): "Required tool unavailable: \(tool)"
            case .generatorFailed(let tool): "The project generator failed: \(tool)"
            case .gitUnavailable: "Git is unavailable. Check the Xcode command line tools."
            case .gitInitialization: "The Git repository could not be initialized."
            case .authentication: "Git authentication failed. Check your credentials, SSH agent or host key."
            case .network: "The Git server could not be reached. Check the URL and your connection."
            case .cloneFailed: "Git could not complete the clone."
            case .filesystem: "Rolling Codes could not prepare or save the project files."
            }
        }
    }
}
