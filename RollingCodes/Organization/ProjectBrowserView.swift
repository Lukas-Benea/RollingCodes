import AppKit
import RollingCodesCore
import SwiftUI
import UniformTypeIdentifiers

struct ProjectBrowserView: View {
    @Environment(\.workspacePalette) private var palette
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var ides: IDEService
    let project: LibraryProject

    @State private var history: [[String]] = [[]]
    @State private var position = 0
    @State private var query = ""
    @State private var sort = BrowserSort.name
    @State private var descending = false
    @State private var selection: String?
    @State private var listing = ProjectFileListing()
    @State private var listingError: ProjectFileError?
    @State private var actionError: String?
    @State private var loading = false
    @State private var reload = 0
    @State private var actionInProgress = false
    @FocusState private var searchFocused: Bool

    private struct Request: Equatable {
        let folder: [String]
        let query: String
        let reload: Int
    }

    private enum BrowserSort: String, CaseIterable {
        case name = "Name"
        case kind = "File Type"
        case size = "Size"
        case modified = "Date Modified"
    }

    private enum FileAction {
        case open, assigned, selected(String), chooseApplication, reveal, copy
    }

    private var folder: [String] { history[position] }
    private var request: Request { Request(folder: folder, query: query, reload: reload) }
    private var selected: ProjectFile? { listing.items.first { $0.id == selection } }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("Browse Files", systemImage: "folder")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                HStack(spacing: 8) {
                    Button {
                        changeHistory(by: -1)
                    } label: { Image(systemName: "chevron.left") }
                    .disabled(position == 0)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("browser.back")
                    Button {
                        changeHistory(by: 1)
                    } label: { Image(systemName: "chevron.right") }
                    .disabled(position == history.count - 1)
                    .accessibilityLabel("Forward")
                    .accessibilityIdentifier("browser.forward")

                    breadcrumbs
                    Spacer(minLength: 12)
                    TextField("Search file names", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 185)
                        .focused($searchFocused)
                        .accessibilityIdentifier("browser.search")
                    Button { searchFocused = true } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .keyboardShortcut("f")
                    .accessibilityLabel("Search file names")
                }
            }
            .padding(17)
            .background(palette.sidebar)

            HStack {
                Picker("Sort", selection: $sort) {
                    ForEach(BrowserSort.allCases, id: \.self) { option in
                        Text(LocalizedStringKey(option.rawValue)).tag(option)
                    }
                }
                .fixedSize()
                Button { descending.toggle() } label: {
                    Image(systemName: descending ? "arrow.down" : "arrow.up")
                }
                .accessibilityLabel(descending ? "Descending" : "Ascending")
                Button { reload += 1 } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh Files")
                Spacer()
                if let selected {
                    Menu {
                        actions(selected)
                    } label: { Label("File Actions", systemImage: "ellipsis.circle") }
                    .disabled(loading || actionInProgress)
                }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 9)

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let listingError {
                message("Could Not Browse Folder", detail: listingError.message(locale: locale))
            } else if listing.items.isEmpty {
                if searching { message("No matching files", detail: nil) }
                else { message("This folder is empty", detail: nil) }
            } else {
                fileList
            }
            footer
        }
        .frame(width: 770, height: 520)
        .background(palette.background)
        .foregroundStyle(palette.text)
        .task(id: request) { await load(request) }
        .alert("File Action", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("OK") { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }

    private var breadcrumbs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                Button(project.name) { navigate([]) }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("browser.root")
                ForEach(folder.indices, id: \.self) { index in
                    Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
                    Button(folder[index]) { navigate(Array(folder.prefix(index + 1))) }.buttonStyle(.link)
                }
            }
            .lineLimit(1)
        }
        .scrollIndicators(.hidden)
        .frame(minWidth: 110)
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Size").frame(width: 100, alignment: .trailing)
                Text("Date Modified").frame(width: 145, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.secondary)
            .padding(.horizontal, 21)
            .padding(.bottom, 5)
            Divider()
            List(selection: $selection) {
                ForEach(sortedItems) { item in
                    fileRow(item)
                        .tag(item.id)
                        .contextMenu { actions(item) }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) {
                guard let selected else { return .ignored }
                activate(selected)
                return .handled
            }
            .accessibilityIdentifier("browser.files")
        }
    }

    private func fileRow(_ item: ProjectFile) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                fileIcon(item).frame(width: 17, height: 17).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).lineLimit(1)
                    if searching && item.components.count > folder.count + 1 {
                        Text(item.components.dropLast().joined(separator: " / "))
                            .font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "—")
                .frame(width: 100, alignment: .trailing)
            Text(item.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                .frame(width: 145, alignment: .leading)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { selection = item.id; activate(item) })
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("browser.file.\(item.id)")
        .accessibilityAction(named: Text("Open")) { activate(item) }
    }

    @ViewBuilder
    private func fileIcon(_ item: ProjectFile) -> some View {
        switch item.kind {
        case .folder:
            Image(systemName: "folder.fill").foregroundStyle(palette.accent)
        case .link:
            Image(systemName: "link").foregroundStyle(palette.secondary)
                .help("Symbolic links are shown without following them.")
        case .file, .other:
            let ext = (item.name as NSString).pathExtension
            let type = UTType(filenameExtension: ext) ?? .data
            Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().scaledToFit()
        }
    }

    private var footer: some View {
        HStack {
            Label("Read Only", systemImage: "lock")
            Spacer()
            if listing.limited {
                Text("Search limit reached. Use a more specific name or open a subfolder.")
            } else if listing.skippedItems {
                Text("Some files or folders could not be read.")
            } else {
                Text("Items: \(listing.items.count)")
            }
        }
        .font(.caption)
        .foregroundStyle(palette.secondary)
        .padding(.horizontal, 17)
        .padding(.vertical, 10)
        .background(palette.sidebar)
    }

    private func message(_ title: LocalizedStringKey, detail: String?) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.headline)
            if let detail { Text(detail).foregroundStyle(palette.secondary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(15)
    }

    @ViewBuilder
    private func actions(_ item: ProjectFile) -> some View {
        if item.kind == .folder {
            Button("Open Folder") { activate(item) }
        } else if item.kind == .file {
            Button("Open") { activate(item) }
            Button("Open in Assigned IDE") { perform(.assigned, for: item) }
            Menu("Open With…") {
                ForEach(ides.choices.filter(\.available)) { choice in
                    Button(choice.name) { perform(.selected(choice.id), for: item) }
                }
                Button("Choose Application…") { perform(.chooseApplication, for: item) }
            }
        }
        if item.kind == .file || item.kind == .folder {
            Divider()
            Button("Show in Finder") { perform(.reveal, for: item) }
            Button("Copy File Path") { perform(.copy, for: item) }
        }
        if item.kind == .link { Text("Symbolic links are shown without following them.") }
    }

    private var sortedItems: [ProjectFile] {
        listing.items.sorted { lhs, rhs in
            if (lhs.kind == .folder) != (rhs.kind == .folder) { return lhs.kind == .folder }
            let comparison: ComparisonResult
            switch sort {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .kind:
                let left = (lhs.name as NSString).pathExtension
                let right = (rhs.name as NSString).pathExtension
                comparison = left.localizedStandardCompare(right)
            case .size:
                comparison = (lhs.size ?? -1).compare(to: rhs.size ?? -1)
            case .modified:
                comparison = (lhs.modifiedAt ?? .distantPast).compare(rhs.modifiedAt ?? .distantPast)
            }
            if comparison == .orderedSame {
                return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
            }
            return comparison == (descending ? .orderedDescending : .orderedAscending)
        }
    }

    private func navigate(_ folder: [String]) {
        if folder != self.folder {
            history = Array(history.prefix(position + 1)) + [folder]
            position = history.count - 1
        }
        query = ""
        selection = nil
    }

    private func changeHistory(by offset: Int) {
        guard history.indices.contains(position + offset) else { return }
        position += offset
        query = ""
        selection = nil
    }

    private func load(_ request: Request) async {
        loading = true
        listingError = nil
        listing = ProjectFileListing()
        selection = nil
        defer { if !Task.isCancelled { loading = false } }
        let project = project
        let worker = Task.detached(priority: .userInitiated) {
            if !request.query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
            let access = try ProjectLibraryModel.access(project)
            defer { if access.1 { access.0.stopAccessingSecurityScopedResource() } }
            return try ProjectFiles().list(root: access.0, folder: request.folder, query: request.query)
        }
        do {
            let results = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            listing = results
        } catch {
            if !Task.isCancelled { listingError = (error as? ProjectFileError) ?? .denied }
        }
    }

    private func activate(_ item: ProjectFile) {
        switch item.kind {
        case .folder: navigate(item.components)
        case .file: perform(.open, for: item)
        case .link: actionError = ProjectFileError.symbolicLink.message(locale: locale)
        case .other: actionError = ProjectFileError.unsupported.message(locale: locale)
        }
    }

    private func perform(_ action: FileAction, for item: ProjectFile) {
        guard !actionInProgress, item.kind == .folder || item.kind == .file else { return }
        actionInProgress = true
        Task {
            defer { actionInProgress = false }
            do {
                let access = try await Task.detached { try ProjectLibraryModel.access(project) }.value
                defer { if access.1 { access.0.stopAccessingSecurityScopedResource() } }
                let url = try ProjectFiles().url(root: access.0, components: item.components)
                switch action {
                case .open:
                    if let application = NSWorkspace.shared.urlForApplication(toOpen: url),
                       (try? BrowsingApplicationPolicy.validate(url, using: application)) != nil {
                        try await open(url, using: application)
                    } else {
                        try await ides.open(url, with: ides.preferences.assignment(for: project), browsingFile: true)
                    }
                case .assigned:
                    try await ides.open(url, with: ides.preferences.assignment(for: project), browsingFile: true)
                case .selected(let id):
                    try await ides.open(url, with: id, browsingFile: true)
                case .chooseApplication:
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    guard await panel.begin() == .OK, let application = panel.url else { return }
                    let active = application.startAccessingSecurityScopedResource()
                    defer { if active { application.stopAccessingSecurityScopedResource() } }
                    let verified = try ProjectFiles().url(root: access.0, components: item.components)
                    try await open(verified, using: application)
                case .reveal:
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .copy:
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            } catch let error as ProjectFileError {
                actionError = error.message(locale: locale)
            } catch let error as ProjectLaunchError {
                actionError = error.message(locale: locale)
            } catch {
                actionError = ProjectLaunchError.workspaceRejected.message(locale: locale)
            }
        }
    }

    private func open(_ file: URL, using application: URL) async throws {
        try BrowsingApplicationPolicy.validate(file, using: application)
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: .init())
    }
}

enum BrowsingApplicationPolicy {
    static func validate(_ file: URL, using application: URL) throws {
        let bundleID = Bundle(url: application)?.bundleIdentifier
        let extensionName = file.pathExtension.lowercased()
        let type = UTType(filenameExtension: extensionName)
        let isExecutable = FileManager.default.isExecutableFile(atPath: file.path)
            || ["command", "sh", "zsh", "bash", "tool", "workflow", "scpt"].contains(extensionName)
            || type?.conforms(to: .executable) == true
        if isExecutable && (bundleID == nil || bundleID == "com.apple.Terminal"
                            || bundleID == "com.googlecode.iterm2" || bundleID == "com.apple.AutomatorRunner") {
            throw ProjectFileError.unsupported
        }
    }
}

private extension Int {
    func compare(to other: Int) -> ComparisonResult {
        if self == other { return .orderedSame }
        return self < other ? .orderedAscending : .orderedDescending
    }
}

private extension ProjectFileError {
    func message(locale: Locale) -> String {
        let key: String.LocalizationValue
        switch self {
        case .denied: key = "Permission to read this file or folder is missing."
        case .missing: key = "This file or folder is no longer available."
        case .invalidPath: key = "The requested path is outside this project."
        case .symbolicLink: key = "Symbolic links are shown without following them."
        case .notFolder: key = "The requested location is not a folder."
        case .unsupported: key = "Choose an editor to open this item safely."
        }
        return String(localized: LocalizedStringResource(key, locale: locale))
    }
}
