import Foundation
import XCTest
@testable import AsterCore

final class PathInputTests: XCTestCase {
    func testRealMacPathsResolveWithoutDriveLetters() {
        let base = URL(fileURLWithPath: "/Users/e075/Downloads", isDirectory: true)
        let home = URL(fileURLWithPath: "/Users/e075", isDirectory: true)

        func path(_ input: String) -> String? {
            try? PathInputResolver.resolve(input, relativeTo: base, homeDirectory: home).get().path
        }
        XCTAssertEqual(path("/Users/e075/Downloads"), "/Users/e075/Downloads")
        XCTAssertEqual(path("  /Applications  "), "/Applications")
        XCTAssertEqual(path("~/Documents/Notes"), "/Users/e075/Documents/Notes")
        XCTAssertEqual(path("~"), "/Users/e075")
        XCTAssertEqual(path("Projects/../Reports"), "/Users/e075/Downloads/Reports")
        XCTAssertEqual(path("\"/Users/e075/My Folder\""), "/Users/e075/My Folder")
    }

    func testWindowsDriveAndBackslashPathsAreRejectedWithClearError() {
        let base = URL(fileURLWithPath: "/Users/e075/Downloads", isDirectory: true)
        let home = URL(fileURLWithPath: "/Users/e075", isDirectory: true)
        let windowsInputs = [
            "C:\\Users\\e075\\Downloads",
            "c:/Users/e075/Downloads",
            "D:\\",
            "Z:",
            "\\\\server\\share\\folder",
            "\\Users\\e075",
            "Users\\e075\\Downloads",
            "\"C:\\Users\\e075\""
        ]
        for input in windowsInputs {
            XCTAssertEqual(
                PathInputResolver.resolve(input, relativeTo: base, homeDirectory: home),
                .failure(.windowsPathUnsupported),
                "Expected rejection for \(input)"
            )
        }
        XCTAssertTrue(PathInputResolver.looksLikeWindowsPath("C:\\Users\\e075"))
        XCTAssertTrue(PathInputResolver.looksLikeWindowsPath("c:/Users/e075"))
        XCTAssertFalse(PathInputResolver.looksLikeWindowsPath("/Users/e075/Downloads"))

        let message = PathInputError.windowsPathUnsupported.errorDescription ?? ""
        XCTAssertTrue(message.contains("do not exist on this Mac"))
        XCTAssertTrue(message.contains("/Users"))
        XCTAssertFalse(message.contains("C:\\Users\\e075\\Downloads"))
    }

    func testEmptyAndOtherTildePathsFail() {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
        XCTAssertEqual(PathInputResolver.resolve("   ", relativeTo: base), .failure(.empty))
        XCTAssertEqual(PathInputResolver.resolve("~someone/Documents", relativeTo: base), .failure(.invalid))
        // A POSIX path may contain a backslash in a real filename.
        XCTAssertEqual(
            try? PathInputResolver.resolve("/Users/e075/odd\\name.txt", relativeTo: base, homeDirectory: base).get().path,
            "/Users/e075/odd\\name.txt"
        )
    }

    func testBreadcrumbSegmentsUseRealPath() {
        let url = URL(fileURLWithPath: "/Users/e075/Downloads", isDirectory: true)
        let segments = PathBreadcrumb.segments(for: url, volumeName: { _ in "Macintosh HD" })
        XCTAssertEqual(segments.map(\.title), ["Macintosh HD", "Users", "e075", "Downloads"])
        XCTAssertEqual(segments.map(\.url.path), ["/", "/Users", "/Users/e075", "/Users/e075/Downloads"])
        XCTAssertFalse(segments.contains { $0.title.contains(":") || $0.title.contains("\\") })

        let rootSegments = PathBreadcrumb.segments(for: URL(fileURLWithPath: "/", isDirectory: true), volumeName: { _ in "Macintosh HD" })
        XCTAssertEqual(rootSegments.map(\.title), ["Macintosh HD"])
        XCTAssertEqual(rootSegments.map(\.url.path), ["/"])
        XCTAssertEqual(PathBreadcrumb.parentFolders(of: URL(fileURLWithPath: "/")).map(\.path), ["/"])
    }
}
