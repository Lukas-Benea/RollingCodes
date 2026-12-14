import AppKit
import RollingCodesCore
import SwiftUI

enum CollectionCommand: Identifiable {
    case create(parent: UUID?)
    case rename(ProjectCollection)
    case move(ProjectCollection)
    case delete(ProjectCollection)

    var id: String {
        switch self {
        case .create(let id): "create-\(id?.uuidString ?? "")"
        case .rename(let collection): "rename-\(collection.id)"
        case .move(let collection): "move-\(collection.id)"
        case .delete(let collection): "delete-\(collection.id)"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .create(let parent): parent == nil ? "New Collection" : "New Subcollection"
        case .rename: "Rename Collection"
        case .move: "Move Collection"
        case .delete: "Delete Collection"
        }
    }
}

struct CollectionActions: View {
    let collection: ProjectCollection
    let perform: (CollectionCommand) -> Void

    var body: some View {
        Button("New Subcollection") { perform(.create(parent: collection.id)) }
        Button("Rename") { perform(.rename(collection)) }
        Button("Move to…") { perform(.move(collection)) }
        Divider()
        Button("Delete Collection", role: .destructive) { perform(.delete(collection)) }
    }
}

struct CollectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ProjectLibraryModel
    let command: CollectionCommand
    let select: (UUID) -> Void
    @State private var name = ""
    @State private var destination: UUID?
    @State private var submitting = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(command.title)
                .font(.title2.weight(.semibold))
            switch command {
            case .create, .rename:
                TextField("Collection Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .accessibilityIdentifier("collection.name")
            case .move(let collection):
                Picker("Move to", selection: $destination) {
                    Text("Top Level").tag(nil as UUID?)
                    ForEach(model.collections.collections.filter {
                        model.collections.canMove(collection.id, to: $0.id)
                    }) { candidate in
                        Text(model.collectionPath(candidate.id)).tag(candidate.id as UUID?)
                    }
                }
                .accessibilityIdentifier("collection.destination")
            case .delete(let collection):
                Text("Delete “\(collection.name)”? Projects are kept. Its subcollections move up one level.")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                switch command {
                case .delete:
                    Button("Delete Collection", role: .destructive, action: submit)
                        .accessibilityIdentifier("collection.submit")
                case .create, .rename:
                    Button("Save", action: submit).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("collection.submit")
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                case .move:
                    Button("Move", action: submit).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("collection.submit")
                }
            }
        }
        .padding(24)
        .frame(width: 450)
        .disabled(submitting)
        .onAppear {
            if case .rename(let collection) = command { name = collection.name }
            if case .move(let collection) = command { destination = collection.parentID }
            nameFocused = true
        }
    }

    private func submit() {
        submitting = true
        Task {
            let selected = await model.applyCollection(command, name: name, destination: destination)
            dismiss()
            if let selected { select(selected) }
        }
    }
}

struct CollectionsHome: View {
    @Environment(\.workspacePalette) private var palette
    @ObservedObject var model: ProjectLibraryModel
    let command: (CollectionCommand) -> Void
    let select: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Collections").font(.system(size: 34, weight: .semibold))
                        .accessibilityIdentifier("page.collections")
                    Spacer()
                    Button { command(.create(parent: nil)) } label: {
                        Label("New Collection", systemImage: "plus")
                    }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .accessibilityIdentifier("collection.new")
                }
                if model.collections.collections.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("No collections").font(.headline)
                        Text("Group projects from different locations in virtual collections.")
                            .foregroundStyle(palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
                }
                ForEach(model.collections.children(of: nil)) { collection in
                    Button { select(collection.id) } label: {
                        HStack {
                            Image(systemName: "folder").foregroundStyle(palette.accent)
                            Text(collection.name)
                            Spacer()
                            Text("\(model.collections.members[collection.id, default: []].count)")
                                .foregroundStyle(palette.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").foregroundStyle(palette.secondary)
                        }
                        .padding(12)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { CollectionActions(collection: collection, perform: command) }
                }
            }
            .frame(maxWidth: 740)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(palette.text)
    }
}

struct CollectionMembersPicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ProjectLibraryModel
    let collection: ProjectCollection
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Projects in \(collection.name)").font(.title2.weight(.semibold))
            TextField("Search projects", text: $filter).textFieldStyle(.roundedBorder)
            List(model.projects.filter { $0.matches(filter) }) { project in
                Toggle(project.name, isOn: Binding(
                    get: { model.collections.members[collection.id, default: []].contains(project.id) },
                    set: { included in
                        Task { await model.setMembership(project.id, collection: collection.id, included: included) }
                    }
                ))
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("collection.member.\(project.id)")
            }
            .overlay {
                if model.projects.isEmpty { Text("No projects in your library").foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 470, height: 390)
    }
}

enum CollectionDragItem: Codable, Equatable {
    case project(UUID)
    case collection(UUID)

    static let pasteboardType = NSPasteboard.PasteboardType("com.rollingcodes.library-item")
}

struct CollectionDragHandle: NSViewRepresentable {
    let item: CollectionDragItem
    let model: ProjectLibraryModel
    let symbol: String
    let color: Color

    func makeNSView(context: Context) -> SourceView {
        let view = SourceView()
        view.imageScaling = .scaleProportionallyDown
        return view
    }

    func updateNSView(_ view: SourceView, context: Context) {
        view.model = model
        view.item = item
        view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        view.contentTintColor = NSColor(color)
    }

    final class SourceView: NSImageView, NSDraggingSource {
        weak var model: ProjectLibraryModel?
        var item: CollectionDragItem?

        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            guard let item, let model, let image, let bytes = try? JSONEncoder().encode(item) else { return }
            let value = NSPasteboardItem()
            value.setData(bytes, forType: CollectionDragItem.pasteboardType)
            let dragItem = NSDraggingItem(pasteboardWriter: value)
            let point = convert(event.locationInWindow, from: nil)
            let preview = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
            dragItem.setDraggingFrame(preview, contents: image)
            model.draggedCollectionItem = item
            let session = beginDraggingSession(with: [dragItem], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
            -> NSDragOperation {
            guard context == .withinApplication else { return [] }
            if case .collection = item { return .move }
            return .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            model?.draggedCollectionItem = nil
        }
    }
}

struct CollectionDropTarget: ViewModifier {
    @Environment(\.workspacePalette) private var palette
    @ObservedObject var model: ProjectLibraryModel
    let destination: UUID?
    @State private var indicator: DropIndicator?

    func body(content: Content) -> some View {
        content.overlay {
            NativeDropSurface(model: model, destination: destination, indicator: $indicator)
        }
        .overlay {
            if let indicator {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(indicator == .accepted ? palette.accent : palette.error, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private enum DropIndicator {
        case accepted, rejected
    }

    private struct NativeDropSurface: NSViewRepresentable {
        let model: ProjectLibraryModel
        let destination: UUID?
        @Binding var indicator: DropIndicator?

        func makeNSView(context: Context) -> DestinationView {
            let view = DestinationView()
            view.registerForDraggedTypes([CollectionDragItem.pasteboardType])
            return view
        }

        func updateNSView(_ view: DestinationView, context: Context) {
            view.model = model
            view.destination = destination
            view.indicate = { indicator = $0 }
        }
    }

    private final class DestinationView: NSView {
        weak var model: ProjectLibraryModel?
        var destination: UUID?
        var indicate: ((DropIndicator?) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard NSApp.currentEvent?.type == .leftMouseDragged else { return nil }
            return super.hitTest(point)
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            draggingUpdated(sender)
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard let item = localItem(sender), let model, model.canDrop(into: destination) else {
                indicate?(.rejected)
                return []
            }
            indicate?(.accepted)
            if case .collection = item { return .move }
            return .copy
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            indicate?(nil)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            indicate?(nil)
            guard let item = localItem(sender), let model, model.canDrop(into: destination) else { return false }
            let destination = destination
            Task { await model.acceptDrop(item, into: destination) }
            return true
        }

        private func localItem(_ info: any NSDraggingInfo) -> CollectionDragItem? {
            guard info.draggingSource as? CollectionDragHandle.SourceView != nil,
                  let data = info.draggingPasteboard.data(forType: CollectionDragItem.pasteboardType),
                  let item = try? JSONDecoder().decode(CollectionDragItem.self, from: data),
                  item == model?.draggedCollectionItem else { return nil }
            return item
        }
    }
}

@MainActor
extension ProjectLibraryModel {
    func collectionPath(_ id: UUID) -> String {
        collections.path(to: id).map(\.name).joined(separator: " / ")
    }

    func refreshCollections() async throws {
        guard let repository else { return }
        collections = try await repository.collectionSnapshot()
    }

    func applyCollection(_ command: CollectionCommand, name: String, destination: UUID?) async -> UUID? {
        guard let repository else { return nil }
        do {
            let selected: UUID?
            switch command {
            case .create(let parent):
                selected = try await repository.createCollection(name: name, parent: parent)
            case .rename(let collection):
                try await repository.renameCollection(collection.id, name: name)
                selected = nil
            case .move(let collection):
                try await repository.moveCollection(collection.id, into: destination)
                selected = collection.id
            case .delete(let collection):
                try await repository.deleteCollection(collection.id)
                selected = nil
            }
            try await refreshCollections()
            return selected
        } catch {
            showCollectionError(error)
            return nil
        }
    }

    func setMembership(_ project: UUID, collection: UUID, included: Bool) async {
        do {
            try await repository?.setMembership(project: project, collection: collection, included: included)
            try await refreshCollections()
        } catch { showCollectionError(error) }
    }

    func canDrop(into destination: UUID?) -> Bool {
        switch draggedCollectionItem {
        case .project(let id):
            return destination != nil && projects.contains { $0.id == id }
        case .collection(let id):
            return collections.canMove(id, to: destination)
        case nil:
            return false
        }
    }

    func acceptDrop(_ item: CollectionDragItem, into destination: UUID?) async {
        switch item {
        case .project(let project):
            if let destination { await setMembership(project, collection: destination, included: true) }
        case .collection(let id):
            guard let source = collections.collections.first(where: { $0.id == id }) else { return }
            _ = await applyCollection(.move(source), name: "", destination: destination)
        }
    }

    private func showCollectionError(_ error: Error) {
        switch error as? CollectionError {
        case .emptyName: collectionError = "Enter a collection name."
        case .cycle: collectionError = "A collection cannot be moved into itself or one of its subcollections."
        case .missing: collectionError = "This collection is no longer available."
        case nil: collectionError = "The collection change could not be saved."
        }
    }
}
