# Rolling Codes 1.0.0

Rolling Codes is a native macOS workspace for keeping development projects across IDEs in one place.

## Local release

The locally signed Universal build is available at `.build/Release-1.0.0/Rolling Codes.app` after release preparation. Quit any running copy of Rolling Codes, then open the bundle in Finder. From this project directory you can also use:

```sh
open ".build/Release-1.0.0/Rolling Codes.app"
```

The bundle targets macOS 14 or later and includes Apple Silicon and Intel code. It uses an ad-hoc signature for local use. See [Changelog](CHANGELOG.md), [Release checklist](RELEASE_CHECKLIST.md) and [Test report](TEST_REPORT.md) for verified results and open checks.

## Run in Xcode

1. Open `RollingCodes.xcodeproj`.
2. Select the shared **RollingCodes** scheme and **My Mac** as the destination.
3. Choose **Product → Run** (⌘R). Open **Rolling Codes → Settings** (⌘,) or use Settings in the sidebar to change appearance and language.

The project uses the macOS 14 deployment target, SwiftUI, a local Swift package, and local ad hoc signing. It was developed with Xcode 27.0. The package has no external dependencies.

## Xcode cannot read the local package

If Xcode reports an I/O error while reading `RollingCodesCore` from the Desktop, followed by `Missing package product 'RollingCodesCore'`, check **System Settings → Privacy & Security → Files & Folders → Xcode → Desktop Folder**. If Desktop access is disabled, enable that permission for Xcode and reopen the project. Use **File → Packages → Resolve Package Versions** if the previous error stays visible, then run the **RollingCodes** scheme on **My Mac** again.

The package path is relative to the project. On a case-insensitive volume, Xcode can display the stored folder spelling `PROJECTS` even when you opened it as `projects`. The local package has no remote dependencies.

## Application foundation

- `RollingCodes/App` owns the window and Settings scenes, persistent preferences, and semantic color palettes.
- `RollingCodes/Workspace` contains the sidebar and the initial workspace pages. Navigation selection is per window.
- `RollingCodes/Settings` contains the preference controls shared by the sidebar page and the native Settings window.
- `RollingCodes/Resources` contains the English and German string catalog, the temporary app icon, and the application sandbox entitlement.
- `RollingCodesCore` is a local Swift package with platform-independent preference values and locale resolution.
- `RollingCodesUITests` exercises sidebar navigation, settings and persistence through the real app.

Milestone 3 adds a local SQLite project library, read-only folder import and detection, editable import review, favorites, search/filter/sort, persistent list/grid views and metadata-only project actions. See [Project Library](Documentation/ProjectLibrary.md) for architecture and validation.

Milestone 4 adds IDE discovery and opening, defaults by project type, per-project assignments and target selection. Double-click a project in the list or grid to open it. See [IDE integration](Documentation/IDEIntegration.md) for the opening rules, test results and remaining checks.

Milestone 5 adds nested virtual collections and a read-only project file browser. See [Organization](Documentation/Organization.md) for usage, the database migration and verification.

Milestone 6 adds FSEvents-based project discovery, watch-specific import modes, exclusions and optional notifications. See [Automatic Discovery](Documentation/AutomaticDiscovery.md) for usage and verification.

Milestone 7 adds a native project wizard, built-in templates, HTTPS and SSH cloning, automatic library import and read-only Git details. See [Project Creation and Git](Documentation/ProjectCreation.md) for the templates and verification.

Milestone 8 adds an optional menu-bar icon, Dock actions, a keyboard-driven Quick Launcher, and configurable system-wide shortcuts. See [Native macOS Integration](Documentation/NativeMacIntegration.md) for settings, APIs and manual verification.

## Verification

Use **Product → Test** (⌘U) for GUI tests in a logged-in macOS desktop session. Run the package tests from the project folder with:

```sh
swift test --package-path RollingCodesCore
```

See [Foundation verification](Documentation/Foundation.md) for the macOS compatibility matrix and file-access boundaries.
