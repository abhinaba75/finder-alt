import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import AsterCore

final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("aster-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func directory(_ path: String) throws -> URL {
        let target = url.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    @discardableResult
    func file(_ path: String, data: Data = Data("hello".utf8)) throws -> URL {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        return target
    }

    func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }
}

actor ProgressCollector {
    private(set) var updates: [TransferProgress] = []

    func append(_ progress: TransferProgress) {
        updates.append(progress)
    }

    func last() -> TransferProgress? { updates.last }
    func count() -> Int { updates.count }
}

actor MutableFlag {
    private(set) var value = false
    private(set) var count = 0

    @discardableResult
    func set() -> Bool {
        count += 1
        if value { return false }
        value = true
        return true
    }
}

func keepingAlive<T, Result>(_ value: T, during body: () async throws -> Result) async throws -> Result {
    let result = try await body()
    withExtendedLifetime(value) {}
    return result
}

func filesystemDeviceID(at url: URL) -> UInt64? {
    #if canImport(Darwin) || canImport(Glibc)
    var info = stat()
    let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
        guard let path else { return -1 }
        return lstat(path, &info)
    }
    guard result == 0 else { return nil }
    return UInt64(info.st_dev)
    #else
    return nil
    #endif
}

func directoryIsCaseSensitive(_ directory: URL) -> Bool {
    let fm = FileManager.default
    let name = "aster-case-probe-\(UUID().uuidString)"
    let probe = directory.appendingPathComponent(name)
    let upper = directory.appendingPathComponent(name.uppercased())
    do {
        try Data().write(to: probe)
        defer { try? fm.removeItem(at: probe) }
        return !fm.fileExists(atPath: upper.path)
    } catch {
        return false
    }
}

@discardableResult
func runTestProcess(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String)? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

final class TemporaryVolume {
    let mountURL: URL
    private let rootURL: URL
    private let mountPoint: URL

    init?(fileSystem: String) {
        #if os(macOS)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aster-volume-\(UUID().uuidString)", isDirectory: true)
        let mount = root.appendingPathComponent("mnt", isDirectory: true)
        let image = root.appendingPathComponent("volume.dmg")
        do {
            try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let volumeName = "AsterTest-\(UUID().uuidString.prefix(8))"
        guard let create = runTestProcess("/usr/bin/hdiutil", [
            "create", "-size", "30m", "-fs", fileSystem, "-volname", volumeName, "-quiet", image.path
        ]), create.status == 0 else {
            try? fm.removeItem(at: root)
            return nil
        }
        guard let attach = runTestProcess("/usr/bin/hdiutil", [
            "attach", "-nobrowse", "-mountpoint", mount.path, "-quiet", image.path
        ]), attach.status == 0 else {
            try? fm.removeItem(at: root)
            return nil
        }
        rootURL = root
        mountPoint = mount
        mountURL = mount
        #else
        return nil
        #endif
    }

    deinit {
        #if os(macOS)
        let detach = runTestProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
        if detach?.status != 0 {
            _ = runTestProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet", "-force"])
        }
        try? FileManager.default.removeItem(at: rootURL)
        #endif
    }
}

final class VolumeFixture {
    let directory: URL
    private let volume: TemporaryVolume?
    private let cleanupDirectory: URL?

    init(directory: URL, volume: TemporaryVolume? = nil, cleanupDirectory: URL? = nil) {
        self.directory = directory
        self.volume = volume
        self.cleanupDirectory = cleanupDirectory
    }

    deinit {
        if let cleanupDirectory {
            try? FileManager.default.removeItem(at: cleanupDirectory)
        }
    }
}

func makeCaseSensitiveFixture(sameAs local: URL) -> VolumeFixture? {
    let fm = FileManager.default
    if let env = ProcessInfo.processInfo.environment["ASTER_CASE_VOL"], !env.isEmpty {
        let base = URL(fileURLWithPath: env, isDirectory: true)
        if directoryIsCaseSensitive(base) {
            let dir = base.appendingPathComponent("aster-case-\(UUID().uuidString)", isDirectory: true)
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                return VolumeFixture(directory: dir, cleanupDirectory: dir)
            }
        }
    }
    if directoryIsCaseSensitive(local) {
        let dir = local.appendingPathComponent("aster-case-\(UUID().uuidString)", isDirectory: true)
        if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
            return VolumeFixture(directory: dir, cleanupDirectory: dir)
        }
    }
    #if os(macOS)
    if let volume = TemporaryVolume(fileSystem: "Case-sensitive APFS") {
        return VolumeFixture(directory: volume.mountURL, volume: volume)
    }
    #endif
    return nil
}

func makeCrossVolumeFixture(sameAs local: URL) -> VolumeFixture? {
    let fm = FileManager.default
    guard let localDevice = filesystemDeviceID(at: local) else { return nil }
    if let env = ProcessInfo.processInfo.environment["ASTER_OTHER_VOL"], !env.isEmpty {
        let base = URL(fileURLWithPath: env, isDirectory: true)
        if let device = filesystemDeviceID(at: base), device != localDevice {
            let dir = base.appendingPathComponent("aster-cross-\(UUID().uuidString)", isDirectory: true)
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                return VolumeFixture(directory: dir, cleanupDirectory: dir)
            }
        }
    }
    #if os(Linux)
    for candidate in ["/dev/shm", "/run/shm"] {
        let base = URL(fileURLWithPath: candidate, isDirectory: true)
        guard let device = filesystemDeviceID(at: base), device != localDevice else { continue }
        let dir = base.appendingPathComponent("aster-cross-\(UUID().uuidString)", isDirectory: true)
        if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
            return VolumeFixture(directory: dir, cleanupDirectory: dir)
        }
    }
    #elseif os(macOS)
    if let volume = TemporaryVolume(fileSystem: "APFS") {
        return VolumeFixture(directory: volume.mountURL, volume: volume)
    }
    #endif
    return nil
}

func otherDevicePath(sameAs local: URL) -> URL? {
    guard let localDevice = filesystemDeviceID(at: local) else { return nil }
    if let env = ProcessInfo.processInfo.environment["ASTER_OTHER_VOL"], !env.isEmpty {
        let base = URL(fileURLWithPath: env, isDirectory: true)
        if let device = filesystemDeviceID(at: base), device != localDevice { return base }
    }
    for candidate in ["/System/Volumes/VM", "/dev", "/proc", "/sys"] {
        let url = URL(fileURLWithPath: candidate, isDirectory: true)
        if let device = filesystemDeviceID(at: url), device != localDevice {
            return url
        }
    }
    return nil
}
