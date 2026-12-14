import Foundation

public enum WorkspacePresence: String, Codable, CaseIterable, Sendable {
    case dock, dockAndMenuBar, menuBar

    public var showsMenuBar: Bool { self != .dock }
}

public enum LauncherPriority: String, Codable, CaseIterable, Sendable {
    case favorites, recent
}

public struct LauncherShortcut: Codable, Equatable, Sendable {
    public enum Modifiers: String, Codable, CaseIterable, Sendable {
        case controlOption, controlShift, controlCommand, optionCommand, shiftCommand
        case controlOptionShift, controlOptionCommand

        public var symbols: String {
            switch self {
            case .controlOption: "⌃⌥"
            case .controlShift: "⌃⇧"
            case .controlCommand: "⌃⌘"
            case .optionCommand: "⌥⌘"
            case .shiftCommand: "⇧⌘"
            case .controlOptionShift: "⌃⌥⇧"
            case .controlOptionCommand: "⌃⌥⌘"
            }
        }
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    // macOS virtual key code for Space.
    public static let standard = Self(keyCode: 49, modifiers: .controlOption)
}

public struct MacIntegrationPreferences: Codable, Equatable, Sendable {
    public var presence: WorkspacePresence = .dock
    public var shortcut: LauncherShortcut = .standard
    public var shortcutEnabled = true
    public var priority: LauncherPriority = .favorites
    public var rememberSearch = false
    public var dismissOnDeactivate = true

    public init() {}

    public init(defaults: UserDefaults) {
        self = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }

    private static let key = "integration.macOS"
}

public struct LauncherIndex: Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let project: LibraryProject
        public let ide: String
        public var id: UUID { project.id }
    }

    private struct Entry: Sendable {
        let item: Item
        let name: String
        let searchable: String
    }

    public let favorites: [LibraryProject]
    public let recent: [LibraryProject]
    private let entries: [Entry]
    private let locale: Locale

    public init(projects: [LibraryProject], preferences: IDEPreferences, priority: LauncherPriority, locale: Locale) {
        self.locale = locale
        let named = projects.sorted {
            let order = $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: locale)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.path < $1.path
        }
        favorites = Array(named.lazy.filter(\.favorite).prefix(10))
        let dateRanked = named.enumerated().filter { $0.element.lastOpened != nil }.sorted { lhs, rhs in
            let left = lhs.element.lastOpened ?? .distantPast
            let right = rhs.element.lastOpened ?? .distantPast
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
        recent = Array(dateRanked.prefix(10))

        let groups = priority == .favorites
            ? [dateRanked.filter(\.favorite), named.filter(\.favorite), dateRanked, named]
            : [dateRanked, named.filter(\.favorite), named]
        var seen = Set<UUID>()
        entries = groups.joined().compactMap { project in
            guard seen.insert(project.id).inserted else { return nil }
            let ide = preferences.name(for: preferences.assignment(for: project))
            let name = Self.normalized(project.name, locale: locale)
            let details = Self.normalized([project.language, project.type, project.framework, ide].joined(separator: " "), locale: locale)
            return Entry(item: Item(project: project, ide: ide), name: name,
                         searchable: name + " " + details)
        }
    }

    public func search(_ query: String, limit: Int = 40) -> [Item] {
        guard limit > 0 else { return [] }
        let text = Self.normalized(query, locale: locale).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return entries.prefix(limit).map(\.item) }
        let tokens = text.split(separator: " ")
        var exact: [Item] = []
        var prefix: [Item] = []
        var partial: [Item] = []
        for entry in entries {
            if entry.name == text {
                exact.append(entry.item)
                if exact.count == limit { return exact }
            } else if prefix.count < limit, entry.name.hasPrefix(text) {
                prefix.append(entry.item)
            } else if partial.count < limit, tokens.allSatisfy({ entry.searchable.contains($0) }) {
                partial.append(entry.item)
            }
        }
        return Array((exact + prefix + partial).prefix(limit))
    }

    private static func normalized(_ value: String, locale: Locale) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }
}
