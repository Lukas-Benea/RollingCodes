# Milestone 3 — Project Library

Implemented in the existing SwiftUI application, without changing palette definitions, default theme, or the Settings architecture. Collections, IDE launching and folder watching remain out of scope.

## Architecture

- `RollingCodesCore/ProjectLibrary.swift`: Codable project metadata, SQLite actor repository, duplicate identity constraint, successful-open integration point and testable search/filter/sort query.
- `RollingCodesCore/ProjectDetector.swift`: read-only, bounded rule-based detection. Looks for root manifests before falling back to source evidence. Git is independent metadata, not a project type. Source scanning skips dependency/build folders and symbolic links, stops at depth three and 1,500 files, and limits inspected text to 128 KiB per file. Detection never executes project code.
- `WorkspacePage.swift`: existing empty pages plus the observable library coordinator, library UI, editable import review and details. File analysis, bookmark resolution and availability checks run away from the main actor; SQLite operations run on their own actor.
- `WorkspaceWindow.swift` and `RollingCodesApp.swift`: one shared library model across windows; existing per-window section selection preserved.
- `Localizable.xcstrings`: English and German labels for the new controls.
- `RollingCodes.entitlements`: user-selected read-only folder access and application-scoped bookmarks.

SQLite is the metadata persistence described in Foundation.md. It lives at Application Support/RollingCodes/library.sqlite inside the sandbox container. Each row has a UUID, a unique filesystem identity and an encoded metadata payload. Import stores a read-only security-scoped bookmark. Refresh resolves bookmarks, renews stale ones, updates relocated paths when resolution succeeds, and marks inaccessible entries unavailable. Favorite/name/removal actions only update SQLite. Finder reveal and copying the path do not mark a project opened. The repository's `recordSuccessfulOpen` method is reserved for a confirmed launch in milestone 4; imported projects have no fabricated last-opened date.

## Validation on 2026-11-22

- Eleven Swift package XCTest tests passed, including all five existing appearance tests.
- Fixtures cover Maven, Gradle, IntelliJ, Xcode/SwiftUI, Angular, Next.js, Node.js, Python, Rust, .NET, SQL and source-only Java exercises.
- Tests cover Git-only ambiguity, mixed-language ambiguity, ignored dependencies, symlink duplicate identity, missing folders, SQLite reload, favorites, duplicate rejection, metadata-only rename/removal, actual-open timestamps, search and combined filters/sorting.
- Debug build and build-for-testing succeeded with Xcode 27 for macOS 14, arm64.
- The signed app contains the sandbox, read-only user-selected file access and app-scope bookmark entitlements.
- Manual native UI verification: German themed library, grid/list switch, native folder chooser, SQL import review at 65% confidence, saving an imported project, favorite toggle, and successful relaunch retaining the entry, favorite, reachability and selected grid view.
- The temporary SQL test project is `.build/ImportFixtures/SQLExercise`; its library entry remains available for manual inspection and can be removed using the context menu. Its SQL file was not changed by import.
- Command-line UI XCTest execution could not connect to Apple's testmanagerd due to the execution environment's service restriction. The UI test bundle compiled; this is not a passing UI-test run. Run it from Xcode in the logged-in desktop session.
- Initial command-line build attempts hit compiler cache/manifest/macro process restrictions. The existing `.build/build-local.sh` workflow plus the invocation-only Swift compiler `-disable-sandbox` option allowed validation. No application sandbox setting was disabled in the project.

## Manual acceptance in Xcode

1. Open the existing RollingCodes.xcodeproj, select RollingCodes / My Mac, and press Cmd-R.
2. Use Add Project and select a disposable Maven, Xcode, web or source-exercise folder. Review confidence, edit metadata if desired and confirm import. Cancel another import and verify no entry is added.
3. Import the same folder again: expect a duplicate error. Also try an alias/symbolic-link path to it.
4. Search by name, path, language, framework and IDE; combine language/type/IDE/favorite/availability filters and try every sort mode.
5. Switch list/grid, favorite a project, quit and relaunch. Verify entry, favorite and view preference remain.
6. Open project details and use Copy Path and Show in Finder. Rename the display name and verify the original folder name is unchanged. Remove the library entry and verify the folder and its files still exist.
7. Temporarily move a disposable fixture folder outside the app, refresh availability and inspect its status; restore/reimport as needed. Permission-denied and moved-bookmark cases need platform-specific manual checks.
8. Recents remains empty until a real successful IDE open is recorded by the future milestone-4 integration.
9. Switch German/English and all existing themes. Check the minimum supported window size and VoiceOver. Run Product > Test for the existing UI tests and `swift test --package-path RollingCodesCore` for unit tests.

## Limits

Detection is intentionally heuristic and bounded, not a full build-system parser. Large monorepos, unusual layouts, deeply nested source trees and custom frameworks may need manual corrections. Node projects with malformed manifests receive low confidence. The confidence value is a rule score, not a statistical probability. Availability refresh is manual/on initial load; automatic watching is reserved for milestone 6. IDE values are recommendations editable during import; IDE launching is reserved for milestone 4. macOS 14/15 runtime compatibility, Intel execution, very large-library performance and exhaustive permission/moved-bookmark scenarios were not verified here.
