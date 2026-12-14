# IDE integration

Double-click a project in list or grid view to open it in its assigned IDE. A single click selects the project and reveals its Details button. Return opens a focused project. The context menu provides the project type default, the assigned IDE when different, a one-time **Open With…** choice, Finder and path actions. Use **Change Assigned IDE** under project details or in the context menu to save an individual assignment. **Settings → Default IDEs** sets defaults independently by project type. **Choose Application…** registers a specific macOS application bundle and its read-only bookmark.

## Discovery and opening

Launch Services bundle IDs cover IntelliJ IDEA, DataGrip, Xcode, Visual Studio Code and supported variants. The fallback inspects standard and per-user Applications folders and the JetBrains Toolbox directory. Launch Services determines the preferred registered version. The fallback prefers the highest version among matching bundles. Select a specific bundle manually for a different version or an application outside these locations.

Project assignments override the saved type defaults. The default recommendations include IntelliJ IDEA for Java, Maven and Gradle, DataGrip for SQL, Xcode for Swift and VS Code for web and unknown types. Library payloads from milestone 3 remain readable. Legacy recommendations generally inherit type defaults, and older SQL entries with the previous VS Code recommendation now default to DataGrip. The old project schema used the same field for suggestions and manual edits, so an explicit VS Code selection for a legacy SQL project may need to be set again in project details.

- IntelliJ IDEA and VS Code receive the project folder. DataGrip receives that folder or a saved SQL file inside it.
- For Xcode, a saved opening target takes priority. Automatic detection checks valid top-level projects and workspaces. A single matching folder name disambiguates competing containers. A workspace that names both the matching project and its CocoaPods project takes precedence for that pair. Other ambiguous cases present a choice. Without containers, the resolver uses a Swift package manifest or a Swift source file.
- **Locate Project…** updates the existing entry in SQLite. The app retains the project's identifier, display name and opening history. Opening targets are relative to the project folder and are checked again after a move.
- Rolling Codes passes a file URL to macOS and only updates Recently Opened after macOS accepts the request. An IDE can create its own workspace metadata. Library actions write to SQLite in the app container.

## Verification

Run the core tests with `swift test --package-path RollingCodesCore`. The automated tests exercise Java, SQL, Swift and web defaults, custom application metadata, legacy payloads, project-specific overrides, target selection and path containment, missing folders, and recents after successful or failed dispatch.

The debug app and UI test bundle compiled on macOS 26.6.2 with the macOS 14 deployment target. Manual desktop checks used a separate app bundle ID and disposable project fixtures. Use the normal app for a final check on each supported macOS release.

| Check | Result |
| --- | --- |
| Java and list double-click | Opened the Java fixture with IntelliJ IDEA. A single click selected the row and offered details. The IDE generated its own metadata in the disposable fixture. |
| SQL and grid double-click | Detected DataGrip in the user Applications directory and verified the SQL fixture and its `query.sql` editor in DataGrip. Relative SQL-file selection is also covered by a core test. |
| Swift and grid double-click | Opened the disposable Swift package in Xcode and verified the package in Xcode's Project navigator. Multiple containers and explicit targets are covered by core tests. |
| Web and missing IDE | Verified the VS Code assignment and the unavailable-app dialog. No usable VS Code installation was found on this Mac, so opening a real web workspace in VS Code remains a manual check. The failed request left Recent Projects unchanged. |
| Custom application | Registered TextEdit as a test-only application from the project context menu, assigned it to the web fixture, and verified the saved assignment after relaunch. No folder opening in TextEdit was needed for this test. |
| Missing folder and recovery | Removed a disposable test folder after saving its source file under a new test folder. Confirmed the unavailable-project dialog and verified in the test database that relocation restored availability with the same entry and no new opening date. |
| Recents | Verified persistent timestamps for successful Java, SQL and Swift requests. Failed IDE and missing-folder requests had no opening timestamp. |
| Automated checks | All 19 core tests passed, including eight IDE tests. The Debug build and the UI test bundle compiled. Desktop interaction was checked manually. |

For a manual VS Code check, select a Node.js or web project, confirm its assignment in Project Details and double-click its card. Verify the folder in the VS Code Explorer and check Recently Opened in Rolling Codes.
