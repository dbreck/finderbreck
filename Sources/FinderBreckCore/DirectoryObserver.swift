import Foundation
import Darwin

/// Watches direct contents and the immediate parent's entry for this path. A parent identity
/// change requests a reload/rebind; it does not silently follow a moved directory elsewhere.
public final class DirectoryObserver: @unchecked Sendable {
    private let sources: [DispatchSourceFileSystemObject]
    public init?(url: URL, changed: @escaping @Sendable () -> Void) {
        var observers: [DispatchSourceFileSystemObject] = []
        func watch(_ path: URL, handler: @escaping @Sendable () -> Void) {
            let descriptor = open(path.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .attrib, .extend, .link, .revoke],
                queue: DispatchQueue.global(qos: .utility))
            source.setEventHandler(handler: handler)
            source.setCancelHandler { close(descriptor) }
            observers.append(source)
        }
        let original = try? FileIdentity(url: url)
        watch(url, handler: changed)
        let parent = url.deletingLastPathComponent()
        if parent.standardizedFileURL != url.standardizedFileURL {
            watch(parent) {
                if (try? FileIdentity(url: url)) != original { changed() }
            }
        }
        guard !observers.isEmpty else { return nil }
        sources = observers
        for source in sources { source.resume() }
    }
    deinit { for source in sources { source.cancel() } }
}
