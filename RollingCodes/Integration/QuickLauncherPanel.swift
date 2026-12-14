import AppKit
import Carbon.HIToolbox
import RollingCodesCore
import SwiftUI

@MainActor
final class QuickLauncherSession: ObservableObject {
    @Published private(set) var results: [LauncherIndex.Item] = []
    @Published private(set) var selectedID: UUID?
    @Published var query = "" {
        didSet { if query != oldValue { updateResults(keepSelection: false) } }
    }
    private var index: LauncherIndex?

    var selected: LauncherIndex.Item? { results.first { $0.id == selectedID } }

    func update(_ index: LauncherIndex) {
        self.index = index
        updateResults(keepSelection: true)
    }

    func prepare(rememberingSearch: Bool) {
        if !rememberingSearch { query = "" }
        updateResults(keepSelection: false)
    }

    func move(_ direction: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selectedID } ?? 0
        selectedID = results[min(max(0, current + direction), results.count - 1)].id
    }

    private func updateResults(keepSelection: Bool) {
        results = index?.search(query) ?? []
        selectedID = (keepSelection ? selected : nil)?.id ?? results.first?.id
    }
}

@MainActor
final class QuickLauncherPanel: NSPanel {
    var moveSelection: ((Int) -> Void)?
    var openSelection: (() -> Void)?
    var dismissLauncher: (() -> Void)?
    weak var searchField: NSTextField?


    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 370), styleMask: [.borderless],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        setAccessibilityIdentifier("launcher.panel")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        focusSearch()
    }

    func focusSearch() {
        guard isKeyWindow, let searchField, searchField.currentEditor() == nil else { return }
        if makeFirstResponder(searchField), let editor = searchField.currentEditor() {
            editor.selectedRange = NSRange(location: searchField.stringValue.utf16.count, length: 0)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            switch Int(event.keyCode) {
            case kVK_UpArrow: moveSelection?(-1); return
            case kVK_DownArrow: moveSelection?(1); return
            case kVK_Return, kVK_ANSI_KeypadEnter: openSelection?(); return
            case kVK_Escape: dismissLauncher?(); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    func positionOnActiveDisplay() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { center(); return }
        setFrameOrigin(NSPoint(x: bounds.midX - frame.width / 2, y: bounds.maxY - frame.height - bounds.height * 0.17))
    }
}

struct QuickLauncherView: View {
    @Environment(\.workspacePalette) private var palette
    @Environment(\.locale) private var locale
    @ObservedObject var session: QuickLauncherSession
    let open: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium))
                    .foregroundStyle(palette.accent).accessibilityHidden(true)
                ProjectSearchField(
                    text: $session.query,
                    placeholder: String(localized: LocalizedStringResource("Search projects", locale: locale)),
                    style: .launcher(foreground: NSColor(palette.text), placeholder: NSColor(palette.secondary))
                )
                .frame(height: 27)
            }
            .padding(.horizontal, 19).padding(.vertical, 16)

            Divider().overlay(palette.outline)

            if session.results.isEmpty {
                VStack(spacing: 6) {
                    Text(session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "No projects in your library" : "No matching projects")
                        .font(.headline)
                    Text(session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "Add or create a project in the main window." : "Try a project name, language, or IDE.")
                        .font(.callout).foregroundStyle(palette.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(session.results) { item in
                                resultRow(item).id(item.id)
                            }
                        }.padding(7)
                    }
                    .onChange(of: session.selectedID) { _, selected in
                        if let selected { proxy.scrollTo(selected) }
                    }
                }
            }

            Divider().overlay(palette.outline)
            HStack(spacing: 15) {
                Label("Navigate", systemImage: "arrow.up.arrow.down")
                Label("Open Project", systemImage: "return")
                Spacer()
                Label("Close", systemImage: "escape")
            }
            .font(.caption).foregroundStyle(palette.secondary)
            .padding(.horizontal, 17).padding(.vertical, 9)
            .accessibilityHidden(true)
        }
        .foregroundStyle(palette.text)
        .background(palette.background)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(palette.outline).allowsHitTesting(false) }
    }

    private func resultRow(_ item: LauncherIndex.Item) -> some View {
        let isSelected = item.id == session.selectedID
        return Button { open(item.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.project.favorite ? "star.fill" : "folder")
                    .foregroundStyle(item.project.favorite || isSelected ? palette.accent : palette.secondary)
                    .frame(width: 21).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.project.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Text(LocalizedStringKey(item.project.language))
                        Text(verbatim: "·").accessibilityHidden(true)
                        Text(item.ide)
                    }.font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !item.project.reachable {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(palette.secondary).accessibilityLabel("Unavailable")
                }
            }
            .padding(.vertical, 7).padding(.horizontal, 9)
            .contentShape(Rectangle())
            .background(isSelected ? palette.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(item.project.path)
        .accessibilityIdentifier("launcher.result.\(item.id.uuidString)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}


struct ProjectSearchField: NSViewRepresentable {
    enum Style {
        case library
        case launcher(foreground: NSColor, placeholder: NSColor)
    }

    @Binding var text: String
    let placeholder: String
    let style: Style
    var focusRequest: UUID? = nil
    var onFocus: ((UUID) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> SearchTextField {
        let field = SearchTextField()
        field.delegate = context.coordinator
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        switch style {
        case .library:
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.font = .systemFont(ofSize: NSFont.systemFontSize)
            field.setAccessibilityIdentifier("library.search")
        case .launcher:
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = .systemFont(ofSize: 21, weight: .medium)
            field.setAccessibilityIdentifier("launcher.search")
        }
        return field
    }

    func updateNSView(_ field: SearchTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        switch style {
        case .library:
            field.placeholderString = placeholder
        case .launcher(let foreground, let placeholderColor):
            field.textColor = foreground
            field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: placeholderColor])
        }
        field.setAccessibilityLabel(placeholder)
        if let focusRequest, let onFocus { field.requestFocus(focusRequest, completion: onFocus) }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }

    final class SearchTextField: NSTextField {
        private var lastRequest: UUID?
        private var focusCompletion: ((UUID) -> Void)?

        func requestFocus(_ request: UUID, completion: @escaping (UUID) -> Void) {
            guard request != lastRequest else { return }
            lastRequest = request
            focusCompletion = completion
            DispatchQueue.main.async { [weak self] in self?.fulfillFocusRequest() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let panel = window as? QuickLauncherPanel {
                panel.searchField = self
                panel.focusSearch()
            }
            DispatchQueue.main.async { [weak self] in self?.fulfillFocusRequest() }
        }

        private func fulfillFocusRequest() {
            guard let request = lastRequest, let completion = focusCompletion,
                  window?.makeFirstResponder(self) == true else { return }
            focusCompletion = nil
            completion(request)
        }
    }
}
