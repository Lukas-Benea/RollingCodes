import XCTest

final class WorkspaceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOverviewAndSidebarNavigation() {
        let app = launchWorkspace()
        select(.overview, in: app)
        XCTAssertEqual(heading(.overview, in: app).label, "Overview")

        app.buttons["overview.viewProjects"].click()
        XCTAssertTrue(heading(.projects, in: app).waitForExistence(timeout: 5))

        for section in [Section.recents, .favorites, .collections, .watchedFolders, .settings] {
            select(section, in: app)
            XCTAssertTrue(heading(section, in: app).waitForExistence(timeout: 5))
        }
    }

    func testLanguageChangesInSettingsAndWorkspace() {
        let app = launchWorkspace()
        select(.settings, in: app)

        let language = app.popUpButtons["settings.language"]
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        language.click()
        let german = app.menuItems["Deutsch"]
        XCTAssertTrue(german.waitForExistence(timeout: 5))
        german.click()
        XCTAssertEqual(heading(.settings, in: app).label, "Einstellungen")

        select(.overview, in: app, named: "Übersicht")
        XCTAssertEqual(heading(.overview, in: app).label, "Übersicht")
        XCTAssertTrue(app.windows["Übersicht"].exists)

        app.terminate()
        app.launch()
        select(.overview, in: app, named: "Übersicht")
        XCTAssertEqual(heading(.overview, in: app).label, "Übersicht")
        XCTAssertTrue(app.windows["Übersicht"].exists)
    }

    func testAllThemesAreAvailableAndApplyingOneKeepsNavigation() {
        let app = launchWorkspace()
        select(.settings, in: app)

        let theme = app.popUpButtons["settings.theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        XCTAssertEqual(theme.value as? String, "Rolling Dark")
        theme.click()

        for name in [
            "Rolling Dark", "Monochrome Dark", "Monochrome Light",
            "JetBrains Night", "Midnight Blue", "Violet Noir", "System Appearance"
        ] {
            XCTAssertTrue(app.menuItems[name].exists, name)
        }

        app.menuItems["Monochrome Light"].click()
        XCTAssertEqual(theme.value as? String, "Monochrome Light")
        select(.overview, in: app)
        XCTAssertTrue(heading(.overview, in: app).exists)
        select(.settings, in: app)
        XCTAssertEqual(theme.value as? String, "Monochrome Light")

        app.terminate()
        app.launch()
        select(.settings, in: app)
        XCTAssertEqual(theme.value as? String, "Monochrome Light")
    }

    func testNewProjectRequiresValidNameAndExplicitLocation() {
        let app = launchWorkspace()
        select(.overview, in: app)
        let createMenu = app.descendants(matching: .any).matching(identifier: "library.create").firstMatch
        XCTAssertTrue(createMenu.waitForExistence(timeout: 5))
        createMenu.click()
        app.menuItems["New Project"].click()
        let next = app.buttons["setup.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.click()
        XCTAssertFalse(next.isEnabled)
        let name = app.textFields["setup.name"]
        name.click()
        name.typeText("../Exercise")
        XCTAssertFalse(next.isEnabled)
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Exercise")
        XCTAssertTrue(next.isEnabled)
        next.click()
        XCTAssertTrue(app.buttons["setup.chooseLocation"].exists)
        XCTAssertFalse(next.isEnabled)
        app.buttons["Cancel"].click()
        XCTAssertTrue(createMenu.exists)
    }

    func testSearchCommandFocusesLibraryFromAnotherSection() {
        let app = launchWorkspace()
        select(.favorites, in: app)
        app.typeKey("f", modifierFlags: .command)
        let search = app.textFields["library.search"]
        XCTAssertTrue(heading(.projects, in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        app.typeText("Swift exercise")
        XCTAssertEqual(search.value as? String, "Swift exercise")
    }

    func testQuickLauncherKeyboardSearchAndEscape() {
        let app = launchWorkspace()
        select(.overview, in: app)
        app.typeKey("l", modifierFlags: [.shift, .command])
        let search = app.textFields["launcher.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        app.typeText("project-that-will-not-match-6e8b")
        XCTAssertEqual(search.value as? String, "project-that-will-not-match-6e8b")
        XCTAssertTrue(app.staticTexts["No matching projects"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertTrue(heading(.overview, in: app).exists)
    }

    func testIntegrationPreferencesPersist() {
        let app = launchWorkspace()
        select(.settings, in: app)
        let menuBar = app.checkBoxes["integration.menuBar"]
        let shortcut = app.checkBoxes["integration.shortcutEnabled"]
        XCTAssertTrue(menuBar.waitForExistence(timeout: 5))
        XCTAssertEqual(menuBar.value as? Int, 0)
        menuBar.click()
        XCTAssertEqual(menuBar.value as? Int, 1)
        shortcut.click()
        XCTAssertEqual(shortcut.value as? Int, 0)
        app.terminate()
        app.launch()
        select(.settings, in: app)
        XCTAssertEqual(menuBar.value as? Int, 1)
        XCTAssertEqual(shortcut.value as? Int, 0)
        menuBar.click()
        XCTAssertEqual(menuBar.value as? Int, 0)
    }

    private func launchWorkspace() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["ROLLING_CODES_TEST_DEFAULTS"] = "RollingCodesUITests.\(UUID().uuidString)"
        app.launch()
        return app
    }

    private func select(_ section: Section, in app: XCUIApplication, named override: String? = nil) {
        let sidebar = app.descendants(matching: .any).matching(identifier: "workspace.sidebar").firstMatch
        let label = override ?? section.name
        let identifiedRow = sidebar.descendants(matching: .any)
            .matching(identifier: "sidebar.\(section.rawValue)").firstMatch
        let labeledRow = sidebar.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
        let row = identifiedRow.exists ? identifiedRow : labeledRow
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
    }

    private func heading(_ section: Section, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["page.\(section.rawValue)"]
    }

    private enum Section: String {
        case overview, projects, recents, favorites, collections, watchedFolders, settings

        var name: String {
            switch self {
            case .overview: "Overview"
            case .projects: "All Projects"
            case .recents: "Recents"
            case .favorites: "Favorites"
            case .collections: "Collections"
            case .watchedFolders: "Watched Folders"
            case .settings: "Settings"
            }
        }
    }
}
