import Foundation
import RollingCodesCore

final class DiscoveryAccess: @unchecked Sendable {
    let folder: WatchedFolder
    let root: URL
    private let scopedURL: URL

    init(_ saved: WatchedFolder) throws {
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: saved.bookmark,
                          options: [.withSecurityScope, .withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            let fallback = URL(fileURLWithPath: saved.path)
            do { _ = try fallback.resourceValues(forKeys: [.isDirectoryKey]) }
            catch {
                if Self.isMissing(error) { throw DiscoveryError.missing }
            }
            throw DiscoveryError.permission
        }

        let active = url.startAccessingSecurityScopedResource()
        guard active else { throw DiscoveryError.permission }
        do {
            let root = url.resolvingSymlinksInPath().standardizedFileURL
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                  FileManager.default.isReadableFile(atPath: root.path) else {
                throw DiscoveryError.permission
            }
            var refreshed = saved
            refreshed.path = root.path
            if stale { refreshed.bookmark = try Self.makeBookmark(url) }
            self.folder = refreshed
            self.root = root
            scopedURL = url
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw Self.isMissing(error) ? DiscoveryError.missing : DiscoveryError.permission
        }
    }

    deinit { scopedURL.stopAccessingSecurityScopedResource() }

    static func select(_ url: URL, replacing previous: WatchedFolder? = nil) throws -> WatchedFolder {
        let active = url.startAccessingSecurityScopedResource()
        defer { if active { url.stopAccessingSecurityScopedResource() } }
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw DiscoveryError.missing }
        let bookmark = try makeBookmark(url)
        var folder = previous ?? WatchedFolder(path: root.path, bookmark: bookmark)
        folder.path = root.path
        folder.bookmark = bookmark
        return folder
    }

    static func makeBookmark(_ url: URL) throws -> Data {
        do {
            return try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch { throw DiscoveryError.permission }
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }
}
