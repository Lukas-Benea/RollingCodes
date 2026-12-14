import RollingCodesCore
import SwiftUI

struct WorkspaceSettings: View {
    @Environment(\.workspacePalette) private var palette
    let preferences: WorkspacePreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                Text("Settings")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("page.settings")

                group("Appearance") {
                    preferenceRow("Theme") {
                        Picker("Theme", selection: preferences.theme) {
                            ForEach(WorkspaceTheme.allCases) { theme in
                                Text(theme.title).tag(theme.rawValue)
                            }
                        }
                        .accessibilityIdentifier("settings.theme")
                    }

                    Divider().overlay(palette.outline)

                    preferenceRow("Accent Color") {
                        Picker("Accent Color", selection: preferences.accent) {
                            ForEach(WorkspaceAccent.allCases) { accent in
                                Text(accent.title).tag(accent.rawValue)
                            }
                        }
                        .accessibilityIdentifier("settings.accent")
                    }
                }

                group("Language") {
                    preferenceRow("App Language") {
                        Picker("App Language", selection: preferences.language) {
                            ForEach(WorkspaceLanguage.allCases) { language in
                                Text(language.title).tag(language.rawValue)
                            }
                        }
                        .accessibilityIdentifier("settings.language")
                    }
                }

                MacIntegrationSettings()
                IDESettingsSection()
                DiscoveryPreferencesView()
            }
            .frame(maxWidth: 610, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.top, 35)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(palette.background)
    }

    private func preferenceRow<Control: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 14) {
            Text(title)
                .foregroundStyle(palette.text)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
                .labelsHidden()
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 13)
    }

    private func group<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(palette.outline)
                        .allowsHitTesting(false)
                }
        }
    }
}

private extension WorkspaceTheme {
    var title: LocalizedStringKey {
        switch self {
        case .rollingDark: "Rolling Dark"
        case .monochromeDark: "Monochrome Dark"
        case .monochromeLight: "Monochrome Light"
        case .jetBrainsNight: "JetBrains Night"
        case .midnightBlue: "Midnight Blue"
        case .violetNoir: "Violet Noir"
        case .system: "System Appearance"
        }
    }
}

private extension WorkspaceAccent {
    var title: LocalizedStringKey {
        switch self {
        case .theme: "Theme Default"
        case .blue: "Electric Blue"
        case .orange: "Orange"
        case .pink: "Coral Pink"
        }
    }
}

private extension WorkspaceLanguage {
    var title: LocalizedStringKey {
        switch self {
        case .system: "System Language"
        case .german: "Deutsch"
        case .english: "English"
        }
    }
}
