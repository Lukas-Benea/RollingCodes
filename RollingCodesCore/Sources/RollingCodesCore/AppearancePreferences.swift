import Foundation

public enum WorkspaceTheme: String, CaseIterable, Identifiable, Sendable {
    case rollingDark
    case monochromeDark
    case monochromeLight
    case jetBrainsNight
    case midnightBlue
    case violetNoir
    case system

    public var id: Self { self }

    public init(storedValue: String) {
        self = Self(rawValue: storedValue) ?? .rollingDark
    }
}

public enum WorkspaceAccent: String, CaseIterable, Identifiable, Sendable {
    case theme
    case blue
    case orange
    case pink

    public var id: Self { self }

    public init(storedValue: String) {
        self = Self(rawValue: storedValue) ?? .theme
    }
}

public enum WorkspaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case german = "de"
    case english = "en"

    public var id: Self { self }

    public init(storedValue: String) {
        self = Self(rawValue: storedValue) ?? .system
    }

    public func locale(preferredLanguages: [String], region: Locale) -> Locale {
        guard self == .system else { return Locale(identifier: rawValue) }

        for identifier in preferredLanguages {
            let preferred = Locale(identifier: identifier)
            guard let language = preferred.language.languageCode?.identifier,
                  Self(rawValue: language) != nil else { continue }

            var components = Locale.Components(locale: preferred)
            components.region = region.region ?? preferred.region
            return Locale(components: components)
        }

        return Locale(identifier: Self.english.rawValue)
    }
}
