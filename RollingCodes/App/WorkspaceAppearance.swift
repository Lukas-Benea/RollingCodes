import AppKit
import RollingCodesCore
import SwiftUI

struct WorkspacePalette {
    let background: Color
    let sidebar: Color
    let surface: Color
    let text: Color
    let secondary: Color
    let outline: Color
    let accent: Color
    let error: Color

    init(theme: WorkspaceTheme, systemScheme: ColorScheme, accent: WorkspaceAccent) {
        let colors: Colors
        switch theme {
        case .rollingDark:
            colors = Colors(0x111115, 0x17171D, 0x202027, 0xF6F6F8, 0x9999A4, 0x34343F, 0x258DFF)
        case .monochromeDark:
            colors = Colors(0x111111, 0x191919, 0x222222, 0xF5F5F5, 0xAAAAAA, 0x393939, 0xE4E4E4)
        case .monochromeLight:
            colors = Colors(0xFAFAFA, 0xEEEEEE, 0xFFFFFF, 0x1B1B1B, 0x5C5C5C, 0xCFCFCF, 0x383838)
        case .jetBrainsNight:
            colors = Colors(0x1E1F22, 0x25262B, 0x2C2D33, 0xF1F1F4, 0xACAEBB, 0x424552, 0x7AA6FF)
        case .midnightBlue:
            colors = Colors(0x101722, 0x141F30, 0x1B2B40, 0xEEF4FF, 0xA2B2CD, 0x354960, 0x72B7FF)
        case .violetNoir:
            colors = Colors(0x17121C, 0x201829, 0x2D2139, 0xF7EFFB, 0xBDA8CA, 0x4C3A59, 0xCCA3FF)
        case .system where systemScheme == .light:
            colors = Colors(0xFAFAFC, 0xECEEF2, 0xFFFFFF, 0x1B1D25, 0x555967, 0xCED3DD, 0x075CBF)
        case .system:
            colors = Colors(0x1C1C1E, 0x232326, 0x2B2B30, 0xF5F5F7, 0xABABB3, 0x43434B, 0x74B3FF)
        }

        let isLight = theme == .monochromeLight || (theme == .system && systemScheme == .light)
        background = Color(rgb: colors.background)
        sidebar = Color(rgb: colors.sidebar)
        surface = Color(rgb: colors.surface)
        text = Color(rgb: colors.text)
        secondary = Color(rgb: colors.secondary)
        outline = Color(rgb: colors.outline)
        error = Color(rgb: isLight ? 0xA32022 : 0xFF6963)

        switch accent {
        case .theme:
            self.accent = theme == .system ? Color(nsColor: .controlAccentColor) : Color(rgb: colors.accent)
        case .blue: self.accent = Color(rgb: isLight ? 0x075CBF : 0x258DFF)
        case .orange: self.accent = Color(rgb: isLight ? 0xA34500 : 0xFF8A2A)
        case .pink: self.accent = Color(rgb: isLight ? 0xAE2353 : 0xF04478)
        }
    }

    private struct Colors {
        let background: UInt32
        let sidebar: UInt32
        let surface: UInt32
        let text: UInt32
        let secondary: UInt32
        let outline: UInt32
        let accent: UInt32

        init(
            _ background: UInt32, _ sidebar: UInt32, _ surface: UInt32,
            _ text: UInt32, _ secondary: UInt32, _ outline: UInt32, _ accent: UInt32
        ) {
            self.background = background
            self.sidebar = sidebar
            self.surface = surface
            self.text = text
            self.secondary = secondary
            self.outline = outline
            self.accent = accent
        }
    }
}

struct WorkspaceAppearance: ViewModifier {
    @Environment(\.colorScheme) private var systemScheme
    let preferences: WorkspacePreferences

    func body(content: Content) -> some View {
        let theme = preferences.selectedTheme
        let palette = WorkspacePalette(theme: theme, systemScheme: systemScheme, accent: preferences.selectedAccent)
        content
            .environment(\.workspacePalette, palette)
            .tint(palette.accent)
            .preferredColorScheme(theme.preferredColorScheme)
    }
}

private extension WorkspaceTheme {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .monochromeLight: .light
        default: .dark
        }
    }
}

private struct WorkspacePaletteKey: EnvironmentKey {
    static let defaultValue = WorkspacePalette(theme: .rollingDark, systemScheme: .dark, accent: .theme)
}

extension EnvironmentValues {
    var workspacePalette: WorkspacePalette {
        get { self[WorkspacePaletteKey.self] }
        set { self[WorkspacePaletteKey.self] = newValue }
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: 1
        )
    }
}
