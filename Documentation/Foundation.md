# Foundation verification

## Compatibility

The application and its local package target macOS 14. Compile the application using a current Xcode with the deployment target unchanged. Run the following runtime checks on the latest available macOS 14 release and on macOS 15 before marking compatibility verified. Also run them on the current macOS release. Test a separate Intel build on Intel hardware if Intel distribution is planned.

| Area | Runtime verification |
| --- | --- |
| Workspace | Create and close windows, resize or hide the sidebar, switch all seven sections by pointer and keyboard, and verify per-window selection and restored windows. |
| Native controls | Use the Settings menu and ⌘, alongside the sidebar Settings page. Check native picker menus, focus visibility, Full Keyboard Access, VoiceOver, and Increase Contrast. |
| Appearance | Apply every palette and each accent, then relaunch. Confirm that System Appearance follows a macOS appearance change and that native window chrome and menus use the expected light or dark appearance. |
| Localization | Switch between English, German, and System in an open window and in the Settings scene. Relaunch in each language, check long German labels at minimum window width, and exercise the English fallback with an unsupported preferred language. macOS-owned menu and dialog text follows the OS language. |
| Sandbox | Verify the built app's signature and sandbox entitlement. Milestone 2 needs only the app container. |

The workspace uses SwiftUI split navigation and a native Settings scene. The theme and language menus and the locale resolution code compile for the macOS 14 target. A build with that target checks SDK availability. Runtime behavior on earlier macOS releases requires execution on those releases.

## Project file access

The application foundation stores appearance and language in app preferences and selection in window scene storage. It does not request access to development folders. In later milestones, library and collection methods will accept internal IDs and write only SQLite metadata. The import detector and file browser will receive a read-only interface. Project creation and cloning will use their own explicit, user-selected write destinations. The signed integration checks for security-scoped bookmarks, FSEvents, and Git require their corresponding platform services.

Small exercises without manifests will be supported as import candidates in the library milestone. Source files provide evidence for a candidate, and an ambiguous candidate requires manual confirmation. Tests should cover a single SQL script, a small Java exercise, and a source-only directory inside an unrelated workspace.

## Milestone 2 results

- Xcode 27.0 built Debug and a universal Release for the macOS 14 deployment target. The developer builds are signed locally. Distribution signing and notarization belong to release preparation.
- The five preference unit tests passed. The macOS UI test bundle compiled. Command-line execution in the development session was blocked at the connection to Apple's test manager. Use Xcode in the logged-in desktop session to run the suite.
- Manual checks on macOS 26.6.2 covered the overview, the shortcut to All Projects, the native Settings window, German and English including the main window title, and persistence of theme and language after relaunch.
