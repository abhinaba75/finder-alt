import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Watches one folder with a dispatch source. The callback runs on a private
/// queue; callers hop to the main actor and debounce refreshes.
final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "app.aster.directory-watcher")

    init?(url: URL, onChange: @escaping @Sendable () -> Void) {
        let path = url.standardizedFileURL.path
        #if canImport(Darwin)
        let flags = O_EVTONLY
        #else
        let flags = O_RDONLY
        #endif
        let descriptor = open(path, flags)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .attrib, .extend],
            queue: queue
        )
        source.setEventHandler(handler: onChange)
        source.setCancelHandler {
            close(descriptor)
        }
        self.source = source
        source.resume()
    }

    func cancel() {
        source?.cancel()
        source = nil
    }

    deinit {
        source?.cancel()
    }
}
