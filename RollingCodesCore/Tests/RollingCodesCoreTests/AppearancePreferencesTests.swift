import Foundation
import XCTest
@testable import RollingCodesCore

final class AppearancePreferencesTests: XCTestCase {
    func testMissingOrUnrecognizedPreferencesUseDefaults() {
        XCTAssertEqual(WorkspaceTheme(storedValue: ""), .rollingDark)
        XCTAssertEqual(WorkspaceAccent(storedValue: "invalid"), .theme)
        XCTAssertEqual(WorkspaceLanguage(storedValue: "invalid"), .system)
    }

    func testSupportedValuesRoundTrip() {
        for theme in WorkspaceTheme.allCases {
            XCTAssertEqual(WorkspaceTheme(storedValue: theme.rawValue), theme)
        }
        for accent in WorkspaceAccent.allCases {
            XCTAssertEqual(WorkspaceAccent(storedValue: accent.rawValue), accent)
        }
        for language in WorkspaceLanguage.allCases {
            XCTAssertEqual(WorkspaceLanguage(storedValue: language.rawValue), language)
        }
    }

    func testExplicitLanguageTakesPrecedence() {
        let locale = WorkspaceLanguage.german.locale(
            preferredLanguages: ["en-US"], region: Locale(identifier: "en-US")
        )
        XCTAssertEqual(locale.language.languageCode?.identifier, "de")
    }

    func testSystemUsesFirstSupportedLanguageAndKeepsRegion() {
        let locale = WorkspaceLanguage.system.locale(
            preferredLanguages: ["fr-FR", "de-DE", "en-GB"], region: Locale(identifier: "de-AT")
        )
        XCTAssertEqual(locale.language.languageCode?.identifier, "de")
        XCTAssertEqual(locale.region?.identifier, "AT")
    }

    func testSystemFallsBackToEnglish() {
        let locale = WorkspaceLanguage.system.locale(
            preferredLanguages: ["it-IT"], region: Locale(identifier: "it-IT")
        )
        XCTAssertEqual(locale.language.languageCode?.identifier, "en")
    }
}
