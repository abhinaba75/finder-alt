import Foundation
import XCTest
@testable import AsterCore

final class ProcessRunnerTests: XCTestCase {
    private final class OutputBox: @unchecked Sendable {
        var output: ProcessRunner.Output?
        var error: Error?
    }

    func testLargeStandardErrorOutputDoesNotDeadlock() throws {
        let script = "i=0; while [ $i -lt 4000 ]; do printf 'zip warning: Permission denied %04d\\n' \"$i\" >&2; i=$((i+1)); done; exit 1"
        let box = OutputBox()
        let finished = expectation(description: "process finished")
        DispatchQueue.global().async {
            do {
                box.output = try ProcessRunner.run(
                    executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", script]
                )
            } catch {
                box.error = error
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        if let error = box.error {
            XCTFail("ProcessRunner threw: \(error)")
            return
        }
        let output = try XCTUnwrap(box.output)
        XCTAssertEqual(output.terminationStatus, 1)
        XCTAssertGreaterThan(output.data.count, 65_536)
        let text = String(decoding: output.data, as: UTF8.self)
        XCTAssertTrue(text.contains("zip warning: Permission denied 0000"))
        XCTAssertTrue(text.contains("zip warning: Permission denied 3999"))
    }

    func testSuccessCapturesOutputAndCurrentDirectory() throws {
        let temp = try TemporaryDirectory()
        let output = try ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "pwd -P; printf done"],
            currentDirectory: temp.url
        )
        XCTAssertEqual(output.terminationStatus, 0)
        let text = String(decoding: output.data, as: UTF8.self)
        XCTAssertTrue(text.contains(temp.url.resolvingSymlinksInPath().path))
        XCTAssertTrue(text.hasSuffix("done"))
    }
}
