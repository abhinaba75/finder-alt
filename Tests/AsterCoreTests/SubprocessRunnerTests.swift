import Foundation
import XCTest
@testable import AsterCore

final class SubprocessRunnerTests: XCTestCase {
    func testDrainsLargeStdoutAndStderr() throws {
        let start = Date()
        let result = try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 200000 /dev/zero | tr '\\0' 'x' >&2; head -c 150000 /dev/zero | tr '\\0' 'y'; exit 3"]
        )
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.stderr.count, 200000)
        XCTAssertEqual(result.stdout.count, 150000)
        XCTAssertFalse(result.cancelled)
        XCTAssertFalse(result.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testCancellationTerminatesRunningProcess() throws {
        let start = Date()
        let result = try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["30"],
            isCancelled: { Date().timeIntervalSince(start) > 0.2 }
        )
        XCTAssertTrue(result.cancelled)
        XCTAssertFalse(result.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testTimeoutTerminatesRunningProcess() throws {
        let start = Date()
        let result = try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["30"],
            timeout: 0.2
        )
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testStdoutFileReceivesOutput() throws {
        let directory = try TemporaryDirectory()
        let destination = try directory.file("out.txt", data: Data())
        let handle = try FileHandle(forWritingTo: destination)
        let result = try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'hello'"],
            stdoutFile: handle
        )
        try handle.close()
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdout.isEmpty)
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "hello")
    }

    func testEnvironmentAndCurrentDirectory() throws {
        let directory = try TemporaryDirectory()
        let result = try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "pwd; printf '%s' \"$ASTER_TEST_VALUE\""],
            currentDirectory: directory.url,
            environment: ["PATH": "/usr/bin:/bin", "ASTER_TEST_VALUE": "ok"]
        )
        XCTAssertEqual(result.status, 0)
        let text = String(decoding: result.stdout, as: UTF8.self)
        XCTAssertTrue(text.contains(directory.url.resolvingSymlinksInPath().path))
        XCTAssertTrue(text.hasSuffix("ok"))
    }

    func testLaunchFailureThrows() {
        XCTAssertThrowsError(try SubprocessRunner.run(
            executable: URL(fileURLWithPath: "/nonexistent/aster-missing-binary"),
            arguments: []
        )) { error in
            guard case SubprocessRunner.Failure.launchFailed = error else {
                return XCTFail("Expected launchFailed, got \(error)")
            }
        }
    }
}
