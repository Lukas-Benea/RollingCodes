# Virtual collections and project file browser

## Collections

Choose **Collections → New Collection** or press **⌘⇧N** on the Collections page. In a collection, use its actions menu or sidebar context menu to create a subcollection, rename it, move it, or delete it. Use the breadcrumbs to navigate up the tree. The number next to a collection counts its direct project assignments.

Drag a project's folder icon onto a collection to add it. The same project can be dragged into another collection. Drag a collection's folder icon onto another collection to move it. Drop it on the **Collections** row to move it to the top level. Invalid destinations show the system's forbidden drop indicator. The **Move to…** menu provides an alternative. **Manage Projects** and the project's **Collections** menu let you add or remove memberships without dragging.

Deleting a collection promotes its direct subcollections by one level and removes its own membership rows. Removing a project from the library removes its membership rows. Both operations affect app metadata.

## File browser

Choose **Browse Files** from a project's context menu or click the folder button after selecting a project. Double-click a directory to browse it. Use breadcrumbs, Back and Forward to move through your navigation history. Search matches file and folder names recursively from the current directory. A search visits at most 25,000 entries and presents up to 500 matches. The browser reports truncated searches and inaccessible entries.

Double-click a file to open it in a suitable macOS application, or choose **Open in Assigned IDE** or **Open With…**. Copy a path or reveal an item in Finder with the file actions. Project cards still open the project in its IDE on double-click.

Browsing uses the project's existing read-only bookmark. Symbolic links are displayed without traversal. Paths are validated before listing or handing them to Finder or an editor. Opening a file in a separate editor gives that editor control of the file.

## Database

Schema version 2 adds `collections` and `collection_members` to the existing SQLite library. The migration runs in one transaction and leaves existing project payloads intact. Collection IDs and project IDs are stable UUIDs. Foreign keys keep references valid, the composite membership key prevents duplicate entries, and a transactional ancestry check rejects cycles.

## Verification

Run Core tests with `swift test --package-path RollingCodesCore`. For a desktop check, run the **RollingCodes** scheme on **My Mac** and import a disposable folder containing nested text or source files. Create parent and child collections. Assign the test project to both, move the child, attempt a cycle, remove one membership and restart the app. Open the browser from the test project and check folder navigation, recursive search and the selected file's actions. An optional symlink in the test folder should be visible but cannot be traversed.

### Results

- The 26 Core tests passed on macOS, including seven new tests. They checked a legacy SQLite migration byte for byte, nested collection operations, duplicate and multiple memberships, deletion and promotion, the project file tree and contents, recursive search, symlink containment, and real POSIX read denial.
- Desktop verification used a separate debug app with its own library and a disposable SQL fixture. Creating, nesting, renaming and reparenting collections, project and collection drag-and-drop, rejecting a cyclic drop, membership removal, and persistence after app relaunch were observed. Project counts stayed at one after repeated drops. Consecutive arrow-key steps in the sidebar were confirmed after a restart.
- The file browser was exercised with an internal folder, a recursive query and a symlink pointing outside the project. Back and Forward restored the internal folder. Opening an SQL file in DataGrip and opening its project through the existing project double-click both succeeded. The test project source files retained their original checksums.
- The app and the existing XCUITest target built successfully. The command-line runner could not connect to the macOS test manager from this sandbox. The desktop checks above were run directly against the app.

### Changed files

| Area | Files |
| --- | --- |
| Core library | `RollingCodesCore/Sources/RollingCodesCore/ProjectLibrary.swift`, `VirtualCollections.swift`, `ProjectFiles.swift` |
| Core tests | `RollingCodesCore/Tests/RollingCodesCoreTests/CollectionAndBrowserTests.swift` |
| Organization UI | `RollingCodes/Organization/CollectionViews.swift`, `ProjectBrowserView.swift` |
| Workspace integration | `RollingCodes/Workspace/WorkspaceWindow.swift`, `WorkspacePage.swift`, `RollingCodes/IDE/IDEService.swift` |
| Build and resources | `RollingCodes.xcodeproj/project.pbxproj`, `RollingCodes/Resources/Info.plist`, `Localizable.xcstrings` |
| Documentation | `README.md`, `Documentation/Organization.md` |
