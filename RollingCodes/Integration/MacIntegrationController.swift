import AppKit
import Combine
import RollingCodesCore
import SwiftUI

enum WorkspaceAction {
    case create, clone, add, focusSearch
}

struct WorkspaceRequest: Identifiable {
    let id = UUID()
    let action: WorkspaceAction
}

@MainActor
final class MacIntegrationController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, ObservableObject {
    @Published private(set) var preferences = MacIntegrationPreferences(defaults: WorkspaceDefaults.store)
    @Published private(set) var shortcutIssue: LauncherShortcutIssue?
    @Published private(set) var presenceIssue = false
    @Published private(set) var request: WorkspaceRequest?
    @Published var launchPrompt: ProjectLaunchPrompt?

    static let workspaceID = "workspace"
    private let shortcut = GlobalLauncherShortcut()
    private let launcher = QuickLauncherSession()
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var dockMenu: NSMenu?
    private var panel: QuickLauncherPanel?
    private var dismissingLauncher = false
    private weak var library: ProjectLibraryModel?
    private weak var ides: IDEService?
    private var subscriptions = Set<AnyCancellable>()
    private var indexTask: Task<Void, Never>?
    private var index: LauncherIndex?
    private var locale = Locale.current
    private var appearance: WorkspacePreferences?
    private var openWindow: OpenWindowAction?
    private var openSettings: OpenSettingsAction?

    func applicationDidFinishLaunching(_ notification: Notification) {
        shortcut.onPress = { [weak self] in self?.showLauncher() }
        applyPresence(preferences.presence)
        if preferences.shortcutEnabled { shortcutIssue = shortcut.register(preferences.shortcut) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard openWindow != nil else { return true }
        showWorkspace()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcut.stop()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        indexTask?.cancel()
        subscriptions.removeAll()
    }

    func connect(
        library: ProjectLibraryModel, ides: IDEService, appearance: WorkspacePreferences,
        openWindow: OpenWindowAction, openSettings: OpenSettingsAction
    ) {
        self.openWindow = openWindow
        self.openSettings = openSettings
        self.appearance = appearance
        if self.library == nil {
            self.library = library
            self.ides = ides
            library.$projects.combineLatest(ides.$preferences).sink { [weak self] projects, preferences in
                self?.rebuild(projects: projects, idePreferences: preferences)
            }.store(in: &subscriptions)
        }
        updateLocale(appearance.locale)
    }

    func updateLocale(_ locale: Locale) {
        guard self.locale != locale else { return }
        self.locale = locale
        if let statusItem { statusItem.button?.setAccessibilityLabel(text("Rolling Codes Menu")) }
        rebuild()
    }

    func setPresence(_ presence: WorkspacePresence) {
        applyPresence(presence)
    }

    func setMenuBarVisible(_ visible: Bool) {
        setPresence(visible ? (preferences.presence == .menuBar ? .menuBar : .dockAndMenuBar) : .dock)
    }

    func setShortcutEnabled(_ enabled: Bool) {
        if enabled {
            shortcutIssue = shortcut.register(preferences.shortcut)
        } else {
            shortcut.unregister()
            shortcutIssue = nil
        }
        changePreferences { $0.shortcutEnabled = enabled }
    }

    func setShortcut(_ selection: LauncherShortcut) {
        guard preferences.shortcutEnabled else { return }
        let issue = shortcut.register(selection)
        shortcutIssue = issue
        if issue == nil { changePreferences { $0.shortcut = selection } }
    }

    var activeShortcut: LauncherShortcut? { shortcut.active }

    func setPriority(_ priority: LauncherPriority) {
        changePreferences { $0.priority = priority }
        rebuild()
    }

    func setRememberSearch(_ remember: Bool) {
        changePreferences { $0.rememberSearch = remember }
        if !remember, panel?.isVisible != true { launcher.query = "" }
    }

    func setDismissOnDeactivate(_ dismiss: Bool) {
        changePreferences { $0.dismissOnDeactivate = dismiss }
    }

    func showWorkspace() {
        hideLauncher()
        if !NSApp.isActive { NSApp.activate() }
        if let workspace = NSApp.keyWindow, workspace.identifier?.rawValue == Self.workspaceID { return }
        openWindow?(id: Self.workspaceID)
    }

    func showPreferences() {
        hideLauncher()
        NSApp.activate()
        openSettings?()
    }

    func requestWorkspace(_ action: WorkspaceAction) {
        showWorkspace()
        request = WorkspaceRequest(action: action)
    }

    func finish(_ handled: WorkspaceRequest) {
        if request?.id == handled.id { request = nil }
    }

    func openProject(_ id: UUID, using assignment: String? = nil) {
        guard let library, let ides, let project = library.projects.first(where: { $0.id == id }) else { return }
        hideLauncher()
        Task {
            let previousError = library.error
            if let prompt = await library.open(project, service: ides, using: assignment) {
                present(prompt)
            } else if library.error != previousError, library.error != nil {
                showWorkspace()
            }
        }
    }

    func present(_ prompt: ProjectLaunchPrompt) {
        showWorkspace()
        launchPrompt = prompt
    }

    func showLauncher() {
        guard let appearance, NSApp.modalWindow == nil else { return }
        if let panel, panel.isVisible {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            panel.focusSearch()
            return
        }
        let panel = self.panel ?? makePanel()
        launcher.prepare(rememberingSearch: preferences.rememberSearch)
        panel.title = text("Quick Launcher")
        panel.appearance = switch appearance.selectedTheme {
        case .system: nil
        case .monochromeLight: NSAppearance(named: .aqua)
        default: NSAppearance(named: .darkAqua)
        }
        panel.contentView = NSHostingView(rootView: QuickLauncherView(session: launcher) { [weak self] in
            self?.openProject($0)
        }.themedWorkspace(appearance))
        panel.positionOnActiveDisplay()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.focusSearch()
    }

    func windowDidResignKey(_ notification: Notification) {
        if preferences.dismissOnDeactivate { hideLauncher() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if preferences.dismissOnDeactivate { hideLauncher() }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(action("Open Main Window") { $0.showWorkspace() })
        menu.addItem(action("Quick Launcher…") { $0.showLauncher() })
        menu.addItem(projectMenu("Recents", projects: index?.recent ?? [], empty: "No recent projects"))
        menu.addItem(.separator())
        menu.addItem(action("New Project") { $0.requestWorkspace(.create) })
        menu.addItem(action("Settings…") { $0.showPreferences() })
        dockMenu = menu
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        menu.removeAllItems()
        menu.addItem(action("Project Search…") { $0.requestWorkspace(.focusSearch) })
        menu.addItem(projectMenu("Favorites", projects: index?.favorites ?? [], empty: "No favorites"))
        menu.addItem(projectMenu("Recents", projects: index?.recent ?? [], empty: "No recent projects"))
        menu.addItem(.separator())
        menu.addItem(action("Quick Launcher…") { $0.showLauncher() })
        menu.addItem(action("Open Main Window") { $0.showWorkspace() })
        menu.addItem(action("Settings…") { $0.showPreferences() })
        menu.addItem(.separator())
        menu.addItem(action("Quit Rolling Codes") { _ in NSApp.terminate(nil) })
    }

    private func makePanel() -> QuickLauncherPanel {
        let panel = QuickLauncherPanel()
        panel.delegate = self
        panel.moveSelection = { [weak self] in self?.launcher.move($0) }
        panel.openSelection = { [weak self] in
            if let self, let selection = launcher.selected { openProject(selection.id) }
        }
        panel.dismissLauncher = { [weak self] in self?.hideLauncher() }
        self.panel = panel
        return panel
    }

    private func hideLauncher() {
        guard !dismissingLauncher, let panel, panel.isVisible else { return }
        dismissingLauncher = true
        defer { dismissingLauncher = false }
        panel.orderOut(nil)
        if !preferences.rememberSearch { launcher.query = "" }
    }

    private func applyPresence(_ requested: WorkspacePresence) {
        var mode = requested
        presenceIssue = false
        if requested.showsMenuBar, statusItem == nil, !installStatusItem() {
            mode = .dock
            presenceIssue = true
        }
        let policy: NSApplication.ActivationPolicy = mode == .menuBar ? .accessory : .regular
        if NSApp.activationPolicy() != policy, !NSApp.setActivationPolicy(policy) {
            presenceIssue = true
            // Keep the existing menu-bar entry whenever Dock activation is unavailable.
            mode = policy == .accessory ? .dockAndMenuBar : (statusItem == nil ? .dock : .menuBar)
        }
        if !mode.showsMenuBar, let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
            statusMenu = nil
        }
        changePreferences { $0.presence = mode }
    }

    private func installStatusItem() -> Bool {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button,
              let image = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: nil) else {
            NSStatusBar.system.removeStatusItem(item)
            return false
        }
        image.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(text("Rolling Codes Menu"))
        button.setAccessibilityIdentifier("rollingcodes.status")
        button.toolTip = "Rolling Codes"
        item.behavior = []
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusMenu = menu
        statusItem = item
        menuNeedsUpdate(menu)
        return true
    }

    private func rebuild() {
        guard let library, let ides else { return }
        rebuild(projects: library.projects, idePreferences: ides.preferences)
    }

    private func rebuild(projects: [LibraryProject], idePreferences: IDEPreferences) {
        indexTask?.cancel()
        let priority = preferences.priority
        let locale = locale
        indexTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                LauncherIndex(projects: projects, preferences: idePreferences, priority: priority, locale: locale)
            }.value
            guard let self, !Task.isCancelled else { return }
            index = result
            launcher.update(result)
        }
    }

    private func changePreferences(_ change: (inout MacIntegrationPreferences) -> Void) {
        var updated = preferences
        change(&updated)
        guard updated != preferences else { return }
        preferences = updated
        updated.save(to: WorkspaceDefaults.store)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: LocalizedStringResource(key, locale: locale))
    }

    private func action(_ title: String.LocalizationValue, perform: @escaping (MacIntegrationController) -> Void) -> NSMenuItem {
        IntegrationMenuItem(title: text(title)) { [weak self] in
            if let self { perform(self) }
        }
    }

    private func projectMenu(_ title: String.LocalizationValue, projects: [LibraryProject],
                             empty: String.LocalizationValue) -> NSMenuItem {
        let root = NSMenuItem(title: text(title), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: root.title)
        if projects.isEmpty {
            menu.autoenablesItems = false
            menu.addItem(withTitle: text(empty), action: nil, keyEquivalent: "").isEnabled = false
        } else {
            for project in projects {
                let id = project.id
                let item = IntegrationMenuItem(title: project.name) { [weak self] in self?.openProject(id) }
                item.toolTip = project.path
                menu.addItem(item)
            }
        }
        root.submenu = menu
        return root
    }
}

@MainActor
private final class IntegrationMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("Integration menu items are created programmatically.") }

    @objc private func invoke() {
        // Let AppKit finish tracking the menu before activating a window or another app.
        Task { @MainActor in perform() }
    }
}
