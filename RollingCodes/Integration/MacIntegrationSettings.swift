import RollingCodesCore
import SwiftUI

struct MacIntegrationSettings: View {
    @EnvironmentObject private var integration: MacIntegrationController
    @Environment(\.locale) private var locale
    @Environment(\.workspacePalette) private var palette
    @State private var candidate = LauncherShortcut.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("macOS Integration").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Show Menu Bar Icon", isOn: Binding(
                    get: { integration.preferences.presence.showsMenuBar }, set: integration.setMenuBarVisible
                )).accessibilityIdentifier("integration.menuBar")

                Picker("App Presence", selection: Binding(
                    get: { integration.preferences.presence }, set: integration.setPresence
                )) {
                    Text("Dock").tag(WorkspacePresence.dock)
                    Text("Dock and Menu Bar").tag(WorkspacePresence.dockAndMenuBar)
                    Text("Menu Bar Only").tag(WorkspacePresence.menuBar)
                }.accessibilityIdentifier("integration.presence")

                if integration.presenceIssue {
                    Text("macOS could not switch the app’s presence.").font(.caption).foregroundStyle(palette.error)
                }

                Divider()

                Toggle("Enable Global Shortcut", isOn: Binding(
                    get: { integration.preferences.shortcutEnabled }, set: integration.setShortcutEnabled
                )).accessibilityIdentifier("integration.shortcutEnabled")
                HStack {
                    Picker("Modifiers", selection: $candidate.modifiers) {
                        ForEach(LauncherShortcut.Modifiers.allCases, id: \.self) { option in
                            Text(verbatim: option.symbols).tag(option)
                        }
                    }.accessibilityIdentifier("integration.modifiers")
                    Picker("Key", selection: $candidate.keyCode) {
                        ForEach(GlobalLauncherShortcut.keyCodes, id: \.self) { key in
                            Text(GlobalLauncherShortcut.keyTitle(key, locale: locale)).tag(key)
                        }
                    }.accessibilityIdentifier("integration.key")
                    Button("Apply Shortcut") { integration.setShortcut(candidate) }
                        .disabled(candidate == integration.activeShortcut)
                        .accessibilityIdentifier("integration.applyShortcut")
                }.disabled(!integration.preferences.shortcutEnabled)

                if let issue = integration.shortcutIssue {
                    Text(issue.title).font(.caption).foregroundStyle(palette.error)
                        .accessibilityIdentifier("integration.shortcutIssue")
                }
                if let shortcut = integration.activeShortcut {
                    let key = GlobalLauncherShortcut.keyTitle(shortcut.keyCode, locale: locale)
                    Text("Active shortcut: \(shortcut.modifiers.symbols) \(key)")
                        .font(.caption).foregroundStyle(palette.secondary)
                        .accessibilityIdentifier("integration.activeShortcut")
                }

                Divider()

                Picker("Launcher Priority", selection: Binding(
                    get: { integration.preferences.priority }, set: integration.setPriority
                )) {
                    Text("Favorites First").tag(LauncherPriority.favorites)
                    Text("Recents First").tag(LauncherPriority.recent)
                }.accessibilityIdentifier("integration.priority")
                Toggle("Keep Last Search While Running", isOn: Binding(
                    get: { integration.preferences.rememberSearch }, set: integration.setRememberSearch
                )).accessibilityIdentifier("integration.rememberSearch")
                Toggle("Close Launcher When Focus Leaves", isOn: Binding(
                    get: { integration.preferences.dismissOnDeactivate }, set: integration.setDismissOnDeactivate
                )).accessibilityIdentifier("integration.dismissOnDeactivate")
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(palette.outline).allowsHitTesting(false) }
        }
        .onAppear { candidate = integration.preferences.shortcut }
        .onChange(of: integration.preferences.shortcut) { _, shortcut in candidate = shortcut }
    }
}

struct WorkspaceNativeCommands: Commands {
    let integration: MacIntegrationController
    let locale: Locale

    private func title(_ key: String.LocalizationValue) -> Text {
        Text(verbatim: String(localized: LocalizedStringResource(key, locale: locale)))
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button { integration.requestWorkspace(.create) } label: { title("New Project") }
                .keyboardShortcut("n", modifiers: .command)
            Button { integration.requestWorkspace(.clone) } label: { title("Clone Repository") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button { integration.requestWorkspace(.add) } label: { title("Add Project") }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .toolbar) {
            Button { integration.showLauncher() } label: { title("Quick Launcher…") }
                .keyboardShortcut("l", modifiers: [.command, .shift])
        }
        CommandGroup(after: .windowArrangement) {
            Button { integration.showWorkspace() } label: { title("Open Main Window") }
        }
        CommandGroup(after: .textEditing) {
            Button { integration.requestWorkspace(.focusSearch) } label: { title("Project Search…") }
                .keyboardShortcut("f", modifiers: .command)
        }
    }
}
