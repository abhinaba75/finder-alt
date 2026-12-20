import Foundation

/// Small wrapper around NSFileCoordinator on macOS. Other platforms run the
/// work directly so the core stays testable on Linux.
public enum CoordinatedFile {
    public static func read<T>(at url: URL, _ work: () throws -> T) throws -> T {
        #if canImport(Darwin)
        var coordinatorError: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { _ in
            result = Result { try work() }
        }
        if let coordinatorError {
            throw FileSystemError.underlying(coordinatorError.localizedDescription)
        }
        guard let result else {
            throw FileSystemError.underlying("The file could not be coordinated for reading.")
        }
        return try result.get()
        #else
        return try work()
        #endif
    }

    public static func write<T>(at url: URL, _ work: () throws -> T) throws -> T {
        #if canImport(Darwin)
        var coordinatorError: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { _ in
            result = Result { try work() }
        }
        if let coordinatorError {
            throw FileSystemError.underlying(coordinatorError.localizedDescription)
        }
        guard let result else {
            throw FileSystemError.underlying("The file could not be coordinated for writing.")
        }
        return try result.get()
        #else
        return try work()
        #endif
    }
}
