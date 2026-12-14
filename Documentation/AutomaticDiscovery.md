# Automatic project discovery

Open **Watched Folders → Watch Folder…** and select a development directory. The default import mode for new watches is **Import Automatically**. Set **Import Mode for New Watches** before adding a folder if its first scan should ask or just notify. An existing watch has its own **Import and Exclusions** controls. Pause, resume, reconnect, remove, cancel and rescan from the watch controls.

Reliable projects are imported automatically after their evidence is unchanged on a second check. Ambiguous projects, including source-only exercises, are listed for confirmation. **Ask Before Importing** and **Notify Only** keep all candidates out of the library until you choose Import. Native notifications are optional and are grouped across discoveries. Enable them in Rolling Codes and grant macOS notification permission to receive the banners. The Discovered Projects list works independently of OS notifications.

An ignored project is matched by path or filesystem identity and can be allowed again. Exclude a subfolder from **Import and Exclusions**. Ignoring, excluding, and removing a watch affect discovery metadata and keep existing library entries.

## Implementation

- Each active watch holds a read-only security-scoped bookmark. New projects get their own read-only bookmark. Bookmark access is released after the watch and its active work end. The app does an initial recursive scan on adding a watch, resuming it, or launching the app.
- FSEvents batches directory and relevant file changes. Rolling Codes groups them for about 650 ms. An ordinary batch scans affected subtrees and the marker files of their ancestors. Whole-root scans are used for explicit reconciliation, dropped events, root changes or bursts spanning many subtrees. The worker is cancellable and there is no periodic polling.
- The discovery scanner uses project markers and the existing ProjectDetector. It skips hidden, generated and dependency subdirectories and symlink traversal. Some manifest families, including Node.js and Swift packages, need independent source evidence. A second check after 1.5 seconds compares the identity, sizes and modification times of the evidence. The application reads the manifests as data.
- A scan visits at most 25,000 directories. Very large or unreadable trees report an incomplete scan. Select a narrower watch or add exclusions where appropriate. Confidence is heuristic. A project with an unconventional layout can still be added manually.
- Volume and file identity allow a project to be recognized after a rename on the same volume. A missing location marks a project unavailable and retains its metadata. If a bookmark can still locate a readable moved folder, a later reconciliation can restore access. Moves across volumes may require **Locate Project…**.

## SQLite

Schema version 3 adds `watched_folders` (folder bookmark, import mode, pause status, exclusions, detected paths and scan status), `discovery_candidates` (review and notify queue), and `discovery_ignored` (ignored paths and identities). The transaction preserves prior project, collection and membership rows. Import by either manual or automatic workflow checks for existing path or identity using the same repository actor.

## Manual check in Xcode

1. Run **RollingCodes** on **My Mac** with **⌘R** and create a disposable parent folder.
2. Add the parent under **Watched Folders**. Inside it, add a directory with a nonempty `package.json` containing a name and a JS file. Check **All Projects** after the second scan.
3. Add a folder containing a single SQL file and check **Discovered Projects** for the confirmation. Change the default for a second watch to **Notify Only** to see a reliable candidate wait for manual import. To verify a native banner, enable discovery notifications before creating the candidate.
4. Pause and resume a watch, exclude an example subfolder, rename a watched project and restart the app. Verify the same library item retains its favorite or IDE assignment, and a new project created while the app was closed is picked up on restart.

Run the Core tests with `swift test --package-path RollingCodesCore`.

## Verification results

- The final macOS Debug build succeeded with the macOS 14 deployment target. Both localization bundles and the local app signature were checked.
- Core tests cover marker recognition, nested roots, exclusions, symlinks, directory limits and cancellation, read denial, a two-pass check of changed content, the three import modes, duplicate prevention, ignored projects, persisted state, unavailable project retention, collection membership preservation, and migration from schema version 2.
- A disposable macOS app instance added and reopened the test watch using its saved bookmark. It imported an existing project, a project created while running and a project created while closed. A package-only folder waited for source content. A source-only SQL exercise required confirmation.
- During a live rename, the project kept its identifier and favorite status. Moving a second project out of the watch made it unavailable during that session. Its own bookmark resolved the new readable location after relaunch. A deleted-project scenario was checked in the Core tests.
- A second watch was configured as Notify Only before its first scan. The candidate stayed outside the library. Pause, resume, a saved ignored entry, an excluded subfolder and the recovery from denied filesystem access were exercised. Source file checksums matched before and after the tests.
- Native notification authorization and banner delivery remain a manual check. Notification permission for the isolated test app was left disabled.
