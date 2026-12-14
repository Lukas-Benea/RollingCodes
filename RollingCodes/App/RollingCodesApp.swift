import RollingCodesCore
import SwiftUI

@main
struct RollingCodesApp: App {
    @NSApplicationDelegateAdaptor(MacIntegrationController.self) private var integration
    @StateObject private var library = ProjectLibraryModel()
    @StateObject private var discovery = DiscoveryService(defaults: WorkspaceDefaults.store)
    @StateObject private var ides = IDEService(defaults: WorkspaceDefaults.store)
    @AppStorage("appearance.theme", store: WorkspaceDefaults.store) private var storedTheme = WorkspaceTheme.rollingDark.rawValue
    @AppStorage("appearance.accent", store: WorkspaceDefaults.store) private var storedAccent = WorkspaceAccent.theme.rawValue
    @AppStorage("general.language", store: WorkspaceDefaults.store) private var storedLanguage = WorkspaceLanguage.system.rawValue

    private var preferences: WorkspacePreferences {
        WorkspacePreferences(
            theme: $storedTheme,
            accent: $storedAccent,
            language: $storedLanguage
        )
    }

    var body: some Scene {
        Window("Rolling Codes", id: MacIntegrationController.workspaceID) {
            WorkspaceWindow(library: library, preferences: preferences)
                .environmentObject(ides)
                .environmentObject(discovery)
                .environmentObject(integration)
                .themedWorkspace(preferences)
                .frame(minWidth: 690, minHeight: 520)
        }
        .defaultSize(width: 1080, height: 690)
        .commands { WorkspaceNativeCommands(integration: integration, locale: preferences.locale) }

        Settings {
            WorkspaceSettings(preferences: preferences)
                .environmentObject(ides)
                .environmentObject(discovery)
                .environmentObject(integration)
                .themedWorkspace(preferences)
                .frame(width: 530, height: 440)
        }
    }
}

struct WorkspacePreferences {
    let theme: Binding<String>
    let accent: Binding<String>
    let language: Binding<String>

    var selectedTheme: WorkspaceTheme { WorkspaceTheme(storedValue: theme.wrappedValue) }
    var selectedAccent: WorkspaceAccent { WorkspaceAccent(storedValue: accent.wrappedValue) }

    var locale: Locale {
        WorkspaceLanguage(storedValue: language.wrappedValue)
            .locale(preferredLanguages: Locale.preferredLanguages, region: .autoupdatingCurrent)
    }
}

extension View {
    func themedWorkspace(_ preferences: WorkspacePreferences) -> some View {
        modifier(WorkspaceAppearance(preferences: preferences))
            .environment(\.locale, preferences.locale)
    }
}


enum WorkspaceDefaults {
    #if DEBUG
    static let uiTestID: UUID? = {
        let prefix = "RollingCodesUITests."
        guard let suite = ProcessInfo.processInfo.environment["ROLLING_CODES_TEST_DEFAULTS"],
              suite.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(suite.dropFirst(prefix.count)))
    }()
    #endif

    static let store: UserDefaults = {
        #if DEBUG
        if let uiTestID, let defaults = UserDefaults(suiteName: "RollingCodesUITests.\(uiTestID.uuidString)") {
            defaults.register(defaults: ["general.language": WorkspaceLanguage.english.rawValue])
            return defaults
        }
        #endif
        return .standard
    }()
}
