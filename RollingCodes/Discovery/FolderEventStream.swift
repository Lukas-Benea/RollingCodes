import CoreServices
import Foundation

struct FolderEvent: Sendable {
    let path: String
    let flags: FSEventStreamEventFlags

    var requiresFullScan: Bool {
        flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagEventIdsWrapped) != 0
    }

    var rootChanged: Bool {
        flags & UInt32(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount) != 0
    }

    var isDirectory: Bool { flags & UInt32(kFSEventStreamEventFlagItemIsDir) != 0 }
    var created: Bool { flags & UInt32(kFSEventStreamEventFlagItemCreated) != 0 }

    var directoryMetadataChanged: Bool {
        let metadata = kFSEventStreamEventFlagItemInodeMetaMod | kFSEventStreamEventFlagItemChangeOwner
        return isDirectory && flags & UInt32(metadata) != 0
    }

    var involvesContents: Bool {
        let relevant = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
            | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified
        return flags & UInt32(relevant) != 0
    }
}

final class FolderEventStream {
    private final class Callback {
        let handle: ([FolderEvent]) -> Void
        init(_ handle: @escaping ([FolderEvent]) -> Void) { self.handle = handle }
    }

    private let stream: FSEventStreamRef
    private let callback: Callback

    init?(path: String, handle: @escaping ([FolderEvent]) -> Void) {
        let callback = Callback(handle)
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(callback).toOpaque()
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagIgnoreSelf)

        guard let created = FSEventStreamCreate(nil, { _, info, count, rawPaths, flags, _ in
            guard let info, count > 0 else { return }
            let callback = Unmanaged<Callback>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as NSArray
            let events = (0..<count).compactMap { index -> FolderEvent? in
                guard let path = paths[index] as? String else { return nil }
                return FolderEvent(path: path, flags: flags[index])
            }
            if !events.isEmpty { callback.handle(events) }
        }, &context, [path] as CFArray, UInt64(kFSEventStreamEventIdSinceNow), 0.45, flags) else { return nil }

        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        self.callback = callback
        stream = created
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        withExtendedLifetime(callback) {}
    }
}
