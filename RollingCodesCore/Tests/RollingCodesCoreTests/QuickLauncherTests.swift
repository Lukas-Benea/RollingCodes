import Foundation
import XCTest
@testable import RollingCodesCore

final class QuickLauncherTests: XCTestCase {
    private let locale = Locale(identifier: "de_AT")

    func testSearchRanksNamesBeforeMetadataAndFoldsDiacritics() {
        let exact = project("Übung")
        let prefix = project("Übung Java")
        let favorite = project("A Übung", favorite: true)
        let swift = project("Starter", language: "Swift")
        var ides = IDEPreferences()
        ides.defaults[IDEProjectType.swift.rawValue] = BuiltInIDE.vsCode.rawValue
        let index = LauncherIndex(projects: [prefix, favorite, swift, exact], preferences: ides, priority: .favorites, locale: locale)

        XCTAssertEqual(index.search("  UBUNG ").map(\.id), [exact.id, prefix.id, favorite.id])
        let result = index.search("swift visual").first
        XCTAssertEqual(result?.id, swift.id)
        XCTAssertEqual(result?.ide, BuiltInIDE.vsCode.name)
        XCTAssertTrue(index.search("no match").isEmpty)
        XCTAssertTrue(index.search("", limit: 0).isEmpty)
    }

    func testPrioritiesAndMenusUseTheSameProjectsWithoutDuplicates() {
        let both = project("Beta", favorite: true, lastOpened: 10)
        let favorite = project("Alpha", favorite: true)
        let recent = project("Gamma", lastOpened: 20)
        let other = project("Delta")
        let projects = [other, favorite, recent, both]
        let byFavorite = LauncherIndex(projects: projects, preferences: .init(), priority: .favorites, locale: locale)
        XCTAssertEqual(byFavorite.search("").map(\.id), [both.id, favorite.id, recent.id, other.id])
        XCTAssertEqual(byFavorite.favorites.map(\.id), [favorite.id, both.id])
        XCTAssertEqual(byFavorite.recent.map(\.id), [recent.id, both.id])
        let byRecent = LauncherIndex(projects: projects, preferences: .init(), priority: .recent, locale: locale)
        XCTAssertEqual(byRecent.search("").map(\.id), [recent.id, both.id, favorite.id, other.id])
    }

    func testLargeLibraryKeepsResultsBoundedAndStillFindsAnExactMatch() {
        let sample = (1...10_000).map { project("Workspace \($0)") }
        let index = LauncherIndex(projects: sample, preferences: .init(), priority: .favorites, locale: locale)
        XCTAssertEqual(index.search("Workspace").count, 40)
        XCTAssertEqual(index.search("workspace 9999").first?.project.name, "Workspace 9999")
        XCTAssertEqual(index.search("", limit: 3).map { $0.project.name }, ["Workspace 1", "Workspace 2", "Workspace 3"])
    }

    func testIntegrationPreferencesPersistenceAndSafeDefaults() throws {
        let name = "RollingCodesCoreTests.integration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var preferences = MacIntegrationPreferences(defaults: defaults)
        XCTAssertEqual(preferences.presence, .dock)
        XCTAssertEqual(preferences.shortcut, .standard)
        XCTAssertTrue(preferences.shortcutEnabled)
        preferences.presence = .menuBar
        preferences.shortcut = LauncherShortcut(keyCode: 37, modifiers: .controlOptionCommand)
        preferences.shortcutEnabled = false
        preferences.priority = .recent
        preferences.rememberSearch = true
        preferences.dismissOnDeactivate = false
        preferences.save(to: defaults)
        let restored = MacIntegrationPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(restored, preferences)
        XCTAssertTrue(restored.presence.showsMenuBar)
    }

    private func project(_ name: String, language: String = "Java", favorite: Bool = false,
                         lastOpened: TimeInterval? = nil) -> LibraryProject {
        var value = LibraryProject(name: name, path: "/projects/\(name)", identity: name, type: "Source exercise",
                                   language: language, framework: "", ide: "", confidence: 1)
        value.favorite = favorite
        value.lastOpened = lastOpened.map { Date(timeIntervalSince1970: $0) }
        return value
    }
}
