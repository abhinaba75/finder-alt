import Foundation
import XCTest
@testable import AsterCore

final class WindowsPathTests: XCTestCase {
    private func makeVolumes(in temp: TemporaryDirectory) throws -> URL {
        let volumes = try temp.directory("Volumes")
        try temp.directory("Volumes/Backup Drive")
        try temp.directory("Volumes/USB")
        try temp.directory("Volumes/.HiddenVolume")
        try temp.file("Volumes/readme.txt")
        try FileManager.default.createSymbolicLink(
            atPath: volumes.appendingPathComponent("Macintosh HD").path,
            withDestinationPath: "/"
        )
        return volumes
    }

    func testDrivesMapRootToCAndVolumesToLaterLetters() throws {
        let temp = try TemporaryDirectory()
        let volumes = try makeVolumes(in: temp)
        let drives = WindowsPath.drives(volumesDirectory: volumes)

        XCTAssertEqual(drives.map(\.letter), ["C", "D", "E"])
        XCTAssertEqual(drives[0].url.path, "/")
        XCTAssertEqual(drives[1].name, "Backup Drive")
        XCTAssertEqual(drives[1].url.lastPathComponent, "Backup Drive")
        XCTAssertEqual(drives[2].name, "USB")
        XCTAssertEqual(drives[2].url.lastPathComponent, "USB")
    }

    func testWindowsPathUsesDriveLettersAndBackslashes() throws {
        let temp = try TemporaryDirectory()
        let volumes = try makeVolumes(in: temp)
        let backup = volumes.appendingPathComponent("Backup Drive", isDirectory: true)

        XCTAssertEqual(WindowsPath.windowsPath(for: URL(fileURLWithPath: "/"), volumesDirectory: volumes), "C:\\")
        XCTAssertEqual(
            WindowsPath.windowsPath(for: URL(fileURLWithPath: "/Users/alex/Documents"), volumesDirectory: volumes),
            "C:\\Users\\alex\\Documents"
        )
        XCTAssertEqual(
            WindowsPath.windowsPath(for: URL(fileURLWithPath: "/Users/alex/My Folder/notes.txt"), volumesDirectory: volumes),
            "C:\\Users\\alex\\My Folder\\notes.txt"
        )
        XCTAssertEqual(
            WindowsPath.windowsPath(for: backup, volumesDirectory: volumes),
            "D:\\"
        )
        XCTAssertEqual(
            WindowsPath.windowsPath(for: backup.appendingPathComponent("Photos/2026/img.jpg"), volumesDirectory: volumes),
            "D:\\Photos\\2026\\img.jpg"
        )
        XCTAssertEqual(
            WindowsPath.windowsPath(for: volumes.appendingPathComponent("USB", isDirectory: true), volumesDirectory: volumes),
            "E:\\"
        )
        // A case variant of a mounted volume name still maps to that drive.
        XCTAssertEqual(
            WindowsPath.windowsPath(
                for: volumes.appendingPathComponent("usb/Photos", isDirectory: true),
                volumesDirectory: volumes
            ),
            "E:\\Photos"
        )
        XCTAssertEqual(
            WindowsPath.windowsPath(
                for: volumes.appendingPathComponent("backup drive/Photos/2026", isDirectory: true),
                volumesDirectory: volumes
            ),
            "D:\\Photos\\2026"
        )
        // A path that only shares a name prefix with a volume stays on C:.
        XCTAssertEqual(
            WindowsPath.windowsPath(for: URL(fileURLWithPath: "/Volumes/Backup Drive Extra/File"), volumesDirectory: volumes),
            "C:\\Volumes\\Backup Drive Extra\\File"
        )
    }

    func testWindowsPathParsingRoundTrips() throws {
        let temp = try TemporaryDirectory()
        let volumes = try makeVolumes(in: temp)
        let backup = volumes.appendingPathComponent("Backup Drive", isDirectory: true).standardizedFileURL
        let usb = volumes.appendingPathComponent("USB", isDirectory: true).standardizedFileURL

        func parse(_ input: String) -> URL? {
            WindowsPath.url(fromWindowsPath: input, volumesDirectory: volumes)
        }

        XCTAssertEqual(parse("C:\\Users\\alex\\Documents")?.path, "/Users/alex/Documents")
        XCTAssertEqual(parse("c:/Users/alex/../bob")?.path, "/Users/bob")
        XCTAssertEqual(parse("\"C:\\Users\\alex\\My File.txt\"")?.path, "/Users/alex/My File.txt")
        XCTAssertEqual(parse("C:Users\\alex")?.path, "/Users/alex")
        XCTAssertEqual(parse("C:")?.path, "/")
        XCTAssertEqual(parse("C:\\")?.path, "/")
        XCTAssertEqual(parse("\\Users\\alex")?.path, "/Users/alex")
        XCTAssertEqual(parse("Users\\alex")?.path, "/Users/alex")

        XCTAssertEqual(parse("D:\\Photos\\2026")?.path, backup.appendingPathComponent("Photos/2026").path)
        XCTAssertEqual(parse("d:/Photos/../Music")?.path, backup.appendingPathComponent("Music").path)
        XCTAssertEqual(parse("D:")?.path, backup.path)
        XCTAssertEqual(parse("E:\\")?.path, usb.path)
        XCTAssertEqual(parse("\\\\Backup Drive\\Photos")?.path, backup.appendingPathComponent("Photos").path)
        XCTAssertEqual(parse("\\\\usb\\Movies")?.path, usb.appendingPathComponent("Movies").path)
        XCTAssertEqual(parse("\\\\?\\C:\\Users\\alex")?.path, "/Users/alex")
        XCTAssertEqual(parse("\\\\?\\D:\\Notes")?.path, backup.appendingPathComponent("Notes").path)

        XCTAssertNil(parse("Z:\\Archive"))
        XCTAssertNil(parse("\\\\Unknown Volume\\Photos"))
        XCTAssertNil(parse("\\\\?\\UNC\\server\\share\\folder"))
        XCTAssertNil(parse("\\\\?\\unc/server/share"))
        XCTAssertNil(parse("\\\\.\\C:\\Users\\alex"))
        XCTAssertNil(parse("Documents"))
        XCTAssertNil(parse("/Users/alex"))
        XCTAssertNil(parse(""))
    }

    func testWindowsPathRoundTripForEveryMappedDrive() throws {
        let temp = try TemporaryDirectory()
        let volumes = try makeVolumes(in: temp)
        let samples = [
            "/Users/alex/Project/file name.swift",
            volumes.appendingPathComponent("Backup Drive/Photos").path,
            volumes.appendingPathComponent("USB/DCIM/100").path
        ]
        for path in samples {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let windows = WindowsPath.windowsPath(for: url, volumesDirectory: volumes)
            let parsed = WindowsPath.url(fromWindowsPath: windows, volumesDirectory: volumes)
            XCTAssertEqual(parsed?.path, url.path, "Round trip failed for \(windows)")
        }
    }

    func testPathInputResolverAcceptsWindowsAndMacInput() throws {
        let temp = try TemporaryDirectory()
        let volumes = try makeVolumes(in: temp)
        let base = URL(fileURLWithPath: "/Users/alex/Documents", isDirectory: true)
        let backup = volumes.appendingPathComponent("Backup Drive", isDirectory: true).standardizedFileURL

        XCTAssertEqual(
            PathInputResolver.resolve("C:\\Users\\alex\\Pictures", relativeTo: base, volumesDirectory: volumes)?.path,
            "/Users/alex/Pictures"
        )
        XCTAssertEqual(
            PathInputResolver.resolve("D:\\Photos", relativeTo: base, volumesDirectory: volumes)?.path,
            backup.appendingPathComponent("Photos").path
        )
        XCTAssertEqual(
            PathInputResolver.resolve("  \"/Users/alex/Desktop\"  ", relativeTo: base, volumesDirectory: volumes)?.path,
            "/Users/alex/Desktop"
        )
        XCTAssertEqual(
            PathInputResolver.resolve("Projects/2026", relativeTo: base, volumesDirectory: volumes)?.path,
            "/Users/alex/Documents/Projects/2026"
        )
        XCTAssertEqual(
            PathInputResolver.resolve("/Users/alex/odd\\name.txt", relativeTo: base, volumesDirectory: volumes)?.path,
            "/Users/alex/odd\\name.txt"
        )
        // Mistyped Windows paths are rejected, never treated as relative names.
        XCTAssertNil(PathInputResolver.resolve("Z:\\Archive", relativeTo: base, volumesDirectory: volumes))
        XCTAssertNil(PathInputResolver.resolve("  \"Z:\\Archive\"  ", relativeTo: base, volumesDirectory: volumes))
        XCTAssertNil(PathInputResolver.resolve("\\\\Unknown Volume\\Photos", relativeTo: base, volumesDirectory: volumes))
        XCTAssertNil(PathInputResolver.resolve("\\\\?\\UNC\\server\\share", relativeTo: base, volumesDirectory: volumes))
        XCTAssertNil(PathInputResolver.resolve("\\\\.\\C:\\Users\\alex", relativeTo: base, volumesDirectory: volumes))
        XCTAssertNil(PathInputResolver.resolve("   ", relativeTo: base, volumesDirectory: volumes))
    }
}
