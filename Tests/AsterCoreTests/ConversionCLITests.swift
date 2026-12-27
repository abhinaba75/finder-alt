import Foundation
import XCTest
@testable import AsterCore

final class ConversionCLITests: XCTestCase {
    private static let onePixelPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var outText = ""
        private var errText = ""
        var out: String {
            lock.lock()
            defer { lock.unlock() }
            return outText
        }
        var err: String {
            lock.lock()
            defer { lock.unlock() }
            return errText
        }
        func appendOut(_ text: String) {
            lock.lock()
            outText += text
            lock.unlock()
        }
        func appendErr(_ text: String) {
            lock.lock()
            errText += text
            lock.unlock()
        }
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int32 = -1
        var code: Int32 {
            get { lock.lock(); defer { lock.unlock() }; return value }
            set { lock.lock(); value = newValue; lock.unlock() }
        }
    }

    private struct RunResult {
        let code: Int32
        let out: String
        let err: String
        var lines: [[String: Any]] {
            out.split(separator: "\n").compactMap { line in
                guard let data = line.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                return object
            }
        }
    }

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aster-cli-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func suiteDefaults() -> (UserDefaults, String) {
        let name = "aster.cli.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    private func makePNG(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(base64Encoded: Self.onePixelPNG)!.write(to: url)
    }

    private func makePDF(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n".utf8).write(to: url)
    }

    private func makeFakeHelper(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("fake-helper")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *'"type":"cancel"'*) continue ;;
          esac
          id=$(printf '%s\\n' "$line" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p' | tr -d '\\\\')
          source=$(printf '%s\\n' "$line" | sed -n 's/.*"source":"\\([^"]*\\)".*/\\1/p' | tr -d '\\\\')
          output=$(printf '%s\\n' "$line" | sed -n 's/.*"output":"\\([^"]*\\)".*/\\1/p' | tr -d '\\\\')
          case "$source" in
            *slow*)
              sleep 5
              ;;
          esac
          printf '{"type":"progress","id":"%s","fraction":0.5}\\n' "$id"
          case "$source" in
            *fail*)
              printf '{"type":"result","id":"%s","status":"failed","error":"Fake helper failed.","code":"conversion.invalid"}\\n' "$id"
              ;;
            *)
              cp "$source" "$output"
              printf '{"type":"result","id":"%s","status":"succeeded","output":"%s"}\\n' "$id" "$output"
              ;;
          esac
        done
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func makeManager(
        defaults: UserDefaults,
        root: URL,
        policyFiles: [URL] = []
    ) -> ConversionEngineManager {
        ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: root.appendingPathComponent("engines", isDirectory: true),
            appBundleRoot: root.appendingPathComponent("bundle", isDirectory: true),
            searchDirectories: [],
            environment: [:],
            policyFileURLs: policyFiles
        )
    }

    private func runCLI(
        _ arguments: [String],
        defaults: UserDefaults,
        workDirectory: URL,
        helper: URL?,
        environment: [String: String] = [:],
        manager: ConversionEngineManager? = nil,
        control: CLIRunControl = CLIRunControl(),
        watchPollInterval: TimeInterval = 0.05,
        watchSettle: TimeInterval = 0
    ) -> RunResult {
        let box = OutputBox()
        let installation = CLIInstallation(
            realExecutableURL: workDirectory.appendingPathComponent("aster"),
            helperURL: helper,
            appBundleURL: nil,
            resourcesURL: nil
        )
        let env = CLIEnvironment(
            defaults: defaults,
            output: { box.appendOut($0) },
            errorOutput: { box.appendErr($0) },
            environment: environment,
            installation: installation,
            helperURL: helper,
            engineManager: manager,
            currentDirectory: workDirectory,
            watchPollInterval: watchPollInterval,
            watchSettle: watchSettle,
            cancelGrace: 0.4
        )
        let code = ConversionCLI.run(arguments: ["aster"] + arguments, environment: env, control: control)
        return RunResult(code: code, out: box.out, err: box.err)
    }

    // MARK: - Help, version, formats, presets, engines

    func testHelpAndVersion() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)

        let help = runCLI(["help"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(help.code, 0)
        XCTAssertTrue(help.out.contains("convert"))
        XCTAssertTrue(help.out.contains("watch"))
        XCTAssertTrue(help.out.contains("presets check"))

        let jsonHelp = runCLI(["help", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(jsonHelp.code, 0)
        let helpLine = try XCTUnwrap(jsonHelp.lines.first)
        XCTAssertEqual(helpLine["event"] as? String, "help")
        XCTAssertEqual(helpLine["name"] as? String, "aster")

        let version = runCLI(["version", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(version.code, 0)
        let versionLine = try XCTUnwrap(version.lines.first)
        XCTAssertEqual(versionLine["event"] as? String, "version")
        XCTAssertEqual(versionLine["name"] as? String, "aster")
        XCTAssertEqual(versionLine["version"] as? String, ConversionCLI.toolVersion)
        XCTAssertEqual(versionLine["protocol"] as? Int, ConversionCLI.protocolVersion)

        let unknown = runCLI(["frobnicate", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(unknown.code, 2)
        XCTAssertEqual(unknown.lines.first?["event"] as? String, "error")
        XCTAssertEqual(unknown.lines.first?["code"] as? String, "cli.usage")
    }

    func testFormatsCategoryAndJSONFraming() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)

        let formats = runCLI(["formats", "--category", "image", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(formats.code, 0)
        XCTAssertFalse(formats.lines.isEmpty)
        XCTAssertEqual(formats.lines.count, formats.out.split(separator: "\n").count)
        for line in formats.lines {
            XCTAssertEqual(line["event"] as? String, "format")
            XCTAssertEqual(line["category"] as? String, "image")
            XCTAssertNotNil(line["id"] as? String)
            XCTAssertNotNil(line["extensions"] as? [String])
        }

        let single = runCLI(["formats", "png", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(single.code, 0)
        XCTAssertEqual(single.lines.count, 1)
        XCTAssertEqual(single.lines.first?["id"] as? String, "png")

        let unknown = runCLI(["formats", "--category", "nonsense", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(unknown.code, 2)
        XCTAssertEqual(unknown.lines.first?["code"] as? String, "cli.usage")

        let badFormat = runCLI(["formats", "nonsense", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(badFormat.code, 2)
    }

    func testPresetsListAndCheck() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)

        let presets = runCLI(["presets", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(presets.code, 0)
        XCTAssertTrue(presets.lines.contains { ($0["event"] as? String) == "preset" && ($0["id"] as? String) == "builtin.images.pdf" })

        let validFile = root.appendingPathComponent("valid-settings.json")
        let validData = try ConversionSettingsArchive.exportData(defaults: defaults)
        try validData.write(to: validFile)
        let valid = runCLI(["presets", "check", validFile.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(valid.code, 0)
        let validLine = try XCTUnwrap(valid.lines.first)
        XCTAssertEqual(validLine["event"] as? String, "presetsCheck")
        XCTAssertEqual(validLine["ok"] as? Bool, true)
        XCTAssertEqual((validLine["errors"] as? [String])?.count, 0)

        let invalidFile = root.appendingPathComponent("invalid-settings.json")
        var archive = ConversionSettingsArchive.capture(defaults: defaults)
        archive.toggles["bogus.switch"] = true
        try JSONEncoder().encode(archive).write(to: invalidFile)
        let invalid = runCLI(["presets", "check", invalidFile.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(invalid.code, 1)
        let invalidLine = try XCTUnwrap(invalid.lines.first)
        XCTAssertEqual(invalidLine["ok"] as? Bool, false)
        XCTAssertFalse((invalidLine["errors"] as? [String] ?? []).isEmpty)

        let missing = runCLI(["presets", "check", root.appendingPathComponent("missing.json").path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(missing.code, 2)
        XCTAssertEqual(missing.lines.first?["event"] as? String, "presetsCheck")
    }

    func testEnginesListShowsOptionalAndAI() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)

        let engines = runCLI(["engines", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(engines.code, 0)
        let optional = engines.lines.filter { ($0["collection"] as? String) == "optional" }
        XCTAssertEqual(optional.count, ConversionEngineManifest.descriptors.count)
        let ai = engines.lines.filter { ($0["collection"] as? String) == "ai" }
        XCTAssertEqual(ai.count, ConversionEngineManifest.aiDescriptors.count)
        XCTAssertTrue(ai.allSatisfy { ($0["state"] as? String) == "managedByAI" })
        for line in engines.lines {
            XCTAssertEqual(line["event"] as? String, "engine")
            XCTAssertNotNil(line["id"] as? String)
            XCTAssertNotNil(line["state"] as? String)
        }

        let human = runCLI(["engines"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(human.code, 0)
        XCTAssertTrue(human.out.contains("Whisper, Upscayl: Managed by AI features."))
    }

    // MARK: - Installation and symlinks

    func testInstallationResolvesSymlinkToAppBundle() throws {
        let root = try tempDirectory()
        let app = root.appendingPathComponent("Aster.app", isDirectory: true)
        let helpers = app.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let realCLI = helpers.appendingPathComponent("aster")
        let realHelper = helpers.appendingPathComponent("AsterConvert")
        try "#!/bin/sh\n".write(to: realCLI, atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: realHelper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: realCLI.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: realHelper.path)

        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let link = bin.appendingPathComponent("aster")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realCLI)

        let resolved = CLIInstallation.resolve(executablePath: link.path, environment: [:])
        XCTAssertEqual(resolved.realExecutableURL.path, realCLI.path)
        XCTAssertEqual(resolved.appBundleURL?.path, app.path)
        XCTAssertEqual(resolved.helperURL?.path, realHelper.path)
        XCTAssertEqual(resolved.resourcesURL?.path, resources.path)
    }

    // MARK: - Convert

    func testConvertSuccessHumanAndJSON() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let source = root.appendingPathComponent("src/photo.png")
        try makePNG(source)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let jsonRun = runCLI(["convert", source.path, "--to", "jpeg", "-o", outDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(jsonRun.code, 0, jsonRun.out + jsonRun.err)
        let output = outDir.appendingPathComponent("photo.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        let summary = try XCTUnwrap(jsonRun.lines.last)
        XCTAssertEqual(summary["event"] as? String, "summary")
        XCTAssertEqual(summary["ok"] as? Bool, true)
        XCTAssertEqual(summary["exitCode"] as? Int, 0)
        let counts = try XCTUnwrap(summary["counts"] as? [String: Any])
        XCTAssertEqual(counts["succeeded"] as? Int, 1)
        XCTAssertEqual((summary["outputs"] as? [String]), [output.path])
        let jobLine = try XCTUnwrap(jsonRun.lines.first { ($0["event"] as? String) == "job" && ($0["state"] as? String) == "succeeded" })
        XCTAssertEqual(jobLine["output"] as? String, output.path)
        XCTAssertEqual(jobLine["target"] as? String, "jpeg")
        XCTAssertNotNil(jobLine["source"] as? String)

        let source2 = root.appendingPathComponent("src/photo2.png")
        try makePNG(source2)
        let human = runCLI(["convert", source2.path, "--to", "jpeg"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(human.code, 0, human.err)
        XCTAssertTrue(human.out.contains("Done:"))
        XCTAssertTrue(human.out.contains("Converted 1 file(s)."))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("src/photo2.jpg").path))
    }

    func testConvertPresetAndFolderRecursive() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        try makePNG(folder.appendingPathComponent("one.png"))
        try makePNG(folder.appendingPathComponent("nested/two.png"))
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let recursive = runCLI(["convert", folder.path, "--preset", "builtin.images.small-jpeg", "-o", outDir.path, "-r", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(recursive.code, 0, recursive.out + recursive.err)
        let summary = try XCTUnwrap(recursive.lines.last)
        XCTAssertEqual((summary["counts"] as? [String: Any])?["succeeded"] as? Int, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("one.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("two.jpg").path))
    }

    func testConvertDuplicateBasenamesGetDistinctOutputs() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let first = root.appendingPathComponent("a/photo.png")
        let second = root.appendingPathComponent("b/photo.png")
        try makePNG(first)
        try makePNG(second)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(["convert", first.path, second.path, "--to", "jpeg", "-o", outDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 0, run.out + run.err)
        let summary = try XCTUnwrap(run.lines.last)
        XCTAssertEqual(summary["event"] as? String, "summary")
        let outputs = try XCTUnwrap(summary["outputs"] as? [String])
        XCTAssertEqual(outputs.count, 2)
        XCTAssertEqual(Set(outputs).count, 2, "outputs collided: \(outputs)")
        let expected = [
            outDir.appendingPathComponent("photo.jpg").path,
            outDir.appendingPathComponent("photo (2).jpg").path
        ]
        XCTAssertEqual(Set(outputs), Set(expected))
        for path in expected {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "missing output \(path)")
        }
    }

    func testConvertSameFolderDifferentExtensionsGetDistinctOutputs() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let folder = root.appendingPathComponent("src", isDirectory: true)
        let png = folder.appendingPathComponent("photo.png")
        let tiff = folder.appendingPathComponent("photo.tiff")
        try makePNG(png)
        try makePNG(tiff)

        let run = runCLI(["convert", png.path, tiff.path, "--to", "jpeg", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 0, run.out + run.err)
        let summary = try XCTUnwrap(run.lines.last)
        let outputs = try XCTUnwrap(summary["outputs"] as? [String])
        let expected = [
            folder.appendingPathComponent("photo.jpg").path,
            folder.appendingPathComponent("photo (2).jpg").path
        ]
        XCTAssertEqual(Set(outputs), Set(expected))
        for path in expected {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "missing output \(path)")
        }
    }

    func testConvertRecursiveDuplicateBasenamesGetDistinctOutputs() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let folder = root.appendingPathComponent("tree", isDirectory: true)
        try makePNG(folder.appendingPathComponent("a/photo.png"))
        try makePNG(folder.appendingPathComponent("b/photo.png"))
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(["convert", folder.path, "--to", "jpeg", "-o", outDir.path, "-r", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 0, run.out + run.err)
        let summary = try XCTUnwrap(run.lines.last)
        let outputs = try XCTUnwrap(summary["outputs"] as? [String])
        let expected = [
            outDir.appendingPathComponent("photo.jpg").path,
            outDir.appendingPathComponent("photo (2).jpg").path
        ]
        XCTAssertEqual(Set(outputs), Set(expected))
        for path in expected {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "missing output \(path)")
        }
    }

    func testConvertIndexAndCounterTokensIncrementAcrossSources() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let first = root.appendingPathComponent("src/a.png")
        let second = root.appendingPathComponent("src/b.png")
        try makePNG(first)
        try makePNG(second)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(
            ["convert", first.path, second.path, "--to", "jpeg", "-o", outDir.path, "--name-pattern", "out-{index}-{counter}.{ext}", "--json"],
            defaults: defaults,
            workDirectory: root,
            helper: helper,
            manager: manager
        )
        XCTAssertEqual(run.code, 0, run.out + run.err)
        let summary = try XCTUnwrap(run.lines.last)
        let outputs = try XCTUnwrap(summary["outputs"] as? [String])
        let expected = [
            outDir.appendingPathComponent("out-1-1.jpg").path,
            outDir.appendingPathComponent("out-2-2.jpg").path
        ]
        XCTAssertEqual(Set(outputs), Set(expected))
        for path in expected {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "missing output \(path)")
        }
    }

    func testConvertFailureCleanupKeepsEarlierSucceededOutput() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let ok = root.appendingPathComponent("a/photo.png")
        let failing = root.appendingPathComponent("b/fail/photo.png")
        try makePNG(ok)
        try makePNG(failing)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(["convert", ok.path, failing.path, "--to", "jpeg", "-o", outDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 1)
        let firstOutput = outDir.appendingPathComponent("photo.jpg")
        let secondOutput = outDir.appendingPathComponent("photo (2).jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstOutput.path), "cleanup removed the succeeded output")
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondOutput.path))
        let summary = try XCTUnwrap(run.lines.last)
        XCTAssertEqual(summary["ok"] as? Bool, false)
        XCTAssertEqual(summary["outputs"] as? [String], [firstOutput.path])
    }

    func testConvertOverwriteFailureCleanupKeepsSharedSucceededOutput() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let ok = root.appendingPathComponent("a/photo.png")
        let failing = root.appendingPathComponent("b/fail/photo.png")
        try makePNG(ok)
        try makePNG(failing)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(["convert", ok.path, failing.path, "--to", "jpeg", "-o", outDir.path, "--overwrite", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 1)
        let sharedOutput = outDir.appendingPathComponent("photo.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sharedOutput.path), "cleanup removed an output shared with a succeeded job")
        let summary = try XCTUnwrap(run.lines.last)
        XCTAssertEqual(summary["ok"] as? Bool, false)
        XCTAssertEqual(summary["outputs"] as? [String], [sharedOutput.path])
    }

    func testConvertRespectsBatchJoinSwitch() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let settings = ConversionSettingsStore(defaults: defaults)
        let first = root.appendingPathComponent("src/one.png")
        let second = root.appendingPathComponent("src/two.png")
        try makePNG(first)
        try makePNG(second)
        let joinedDir = root.appendingPathComponent("joined", isDirectory: true)
        let splitDir = root.appendingPathComponent("split", isDirectory: true)

        let joined = runCLI(["convert", first.path, second.path, "--to", "pdf", "-o", joinedDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(joined.code, 0, joined.out + joined.err)
        let joinedSummary = try XCTUnwrap(joined.lines.last)
        XCTAssertEqual((joinedSummary["counts"] as? [String: Any])?["succeeded"] as? Int, 1)
        XCTAssertEqual(joinedSummary["outputs"] as? [String], [joinedDir.appendingPathComponent("one.pdf").path])

        settings.set(false, forKey: "batch.enabled")
        let split = runCLI(["convert", first.path, second.path, "--to", "pdf", "-o", splitDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(split.code, 0, split.out + split.err)
        let splitSummary = try XCTUnwrap(split.lines.last)
        XCTAssertEqual((splitSummary["counts"] as? [String: Any])?["succeeded"] as? Int, 2)
        XCTAssertEqual(
            Set(splitSummary["outputs"] as? [String] ?? []),
            Set([
                splitDir.appendingPathComponent("one.pdf").path,
                splitDir.appendingPathComponent("two.pdf").path
            ])
        )
    }

    func testConvertFailureAndPartialOutputRemoved() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let source = root.appendingPathComponent("src/fail.png")
        try makePNG(source)
        let outDir = root.appendingPathComponent("out", isDirectory: true)

        let run = runCLI(["convert", source.path, "--to", "jpeg", "-o", outDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(run.code, 1)
        let summary = try XCTUnwrap(run.lines.last)
        XCTAssertEqual(summary["ok"] as? Bool, false)
        XCTAssertEqual((summary["counts"] as? [String: Any])?["failed"] as? Int, 1)
        let output = outDir.appendingPathComponent("fail.jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let failedJob = try XCTUnwrap(run.lines.first { ($0["event"] as? String) == "job" && ($0["state"] as? String) == "failed" })
        XCTAssertEqual(failedJob["error"] as? String, "Fake helper failed.")
    }

    func testConvertBadUsageAndMissingInput() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let source = root.appendingPathComponent("src/photo.png")
        try makePNG(source)

        XCTAssertEqual(runCLI(["convert", "--to", "jpeg"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "jpeg", "--preset", "builtin.images.pdf"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "jpeg", "--overwrite", "--skip"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "nonsense"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "jpeg", "--quality", "0"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "jpeg", "--preset", "x"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", root.appendingPathComponent("missing.png").path, "--to", "jpeg"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--preset", "no.such.preset"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)
        XCTAssertEqual(runCLI(["convert", source.path, "--to", "docx"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 2)

        let helperMissing = runCLI(["convert", source.path, "--to", "jpeg", "--json"], defaults: defaults, workDirectory: root, helper: nil, manager: manager)
        XCTAssertEqual(helperMissing.code, 2)
        XCTAssertEqual(helperMissing.lines.first?["code"] as? String, "cli.helper_missing")

        let pdf = root.appendingPathComponent("src/doc.pdf")
        try makePDF(pdf)
        let missingEngine = runCLI(["convert", pdf.path, "--to", "docx", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(missingEngine.code, 2)
        XCTAssertEqual(missingEngine.lines.first?["code"] as? String, "engine.missing:libreoffice")
        XCTAssertTrue((missingEngine.lines.first?["message"] as? String ?? "").contains("LibreOffice"))
    }

    // MARK: - Gates

    func testGatesExit3ForMasterSwitchAndCLIEntry() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let source = root.appendingPathComponent("src/photo.png")
        try makePNG(source)
        let settings = ConversionSettingsStore(defaults: defaults)

        settings.set(false, forKey: "enabled")
        let master = runCLI(["convert", source.path, "--to", "jpeg", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(master.code, 3)
        XCTAssertEqual(master.lines.first?["code"] as? String, "conversion.disabled")
        XCTAssertTrue((master.lines.first?["message"] as? String ?? "").contains("enabled"))
        // Read-only commands still work.
        XCTAssertEqual(runCLI(["formats", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 0)
        settings.set(true, forKey: "enabled")

        settings.set(false, forKey: "entry.cli")
        let entry = runCLI(["convert", source.path, "--to", "jpeg"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(entry.code, 3)
        XCTAssertTrue(entry.err.contains("entry.cli"))
        XCTAssertEqual(runCLI(["help"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 0)
        XCTAssertEqual(runCLI(["version"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 0)
    }

    func testGatesExit3ForFamiliesAndEngineSwitch() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let settings = ConversionSettingsStore(defaults: defaults)
        let png = root.appendingPathComponent("src/photo.png")
        let pdf = root.appendingPathComponent("src/doc.pdf")
        try makePNG(png)
        try makePDF(pdf)

        settings.set(false, forKey: "family.images")
        let sourceFamily = runCLI(["convert", png.path, "--to", "pdf", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(sourceFamily.code, 3)
        XCTAssertTrue((sourceFamily.lines.first?["message"] as? String ?? "").contains("family.images"))
        settings.set(true, forKey: "family.images")

        settings.set(false, forKey: "family.pdf")
        let targetFamily = runCLI(["convert", png.path, "--to", "pdf", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(targetFamily.code, 3)
        XCTAssertTrue((targetFamily.lines.first?["message"] as? String ?? "").contains("family.pdf"))
        settings.set(true, forKey: "family.pdf")

        settings.set(false, forKey: "engines.optional")
        let engineSwitch = runCLI(["convert", pdf.path, "--to", "docx", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(engineSwitch.code, 3)
        XCTAssertTrue((engineSwitch.lines.first?["message"] as? String ?? "").contains("engines.optional"))
        settings.set(true, forKey: "engines.optional")

        settings.set(false, forKey: "output.location")
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        let outputLocation = runCLI(["convert", png.path, "--to", "jpeg", "-o", outDir.path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(outputLocation.code, 3)
        XCTAssertTrue((outputLocation.lines.first?["message"] as? String ?? "").contains("output.location"))
        settings.set(true, forKey: "output.location")

        settings.set(false, forKey: "output.collision")
        let collision = runCLI(["convert", png.path, "--to", "jpeg", "--overwrite", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(collision.code, 3)
        settings.set(true, forKey: "output.collision")

        settings.set(false, forKey: "presets.custom")
        let presetGate = runCLI(["convert", png.path, "--preset", "builtin.images.small-jpeg", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(presetGate.code, 3)
        settings.set(true, forKey: "presets.custom")
    }

    func testGatesExit3ForAISwitchAndManagedPolicy() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let policyFile = root.appendingPathComponent("policy.json")
        try Data("{\"DisableEngineInstall\": true}".utf8).write(to: policyFile)
        let manager = makeManager(defaults: defaults, root: root, policyFiles: [policyFile])
        let settings = ConversionSettingsStore(defaults: defaults)

        settings.set(false, forKey: "ai.enabled")
        let aiGate = runCLI(["engines", "install", "whisper", "--from", root.appendingPathComponent("whisper.zip").path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(aiGate.code, 3)
        XCTAssertTrue((aiGate.lines.first?["message"] as? String ?? "").contains("ai.enabled"))
        settings.set(true, forKey: "ai.enabled")

        let aiManaged = runCLI(["engines", "install", "upscayl", "--from", root.appendingPathComponent("upscayl.zip").path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(aiManaged.code, 3)
        XCTAssertTrue((aiManaged.lines.first?["message"] as? String ?? "").contains("managed by AI features"))

        let policy = runCLI(["engines", "install", "libreoffice", "--from", root.appendingPathComponent("libreoffice.dmg").path, "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager)
        XCTAssertEqual(policy.code, 3)
        XCTAssertEqual(policy.lines.first?["code"] as? String, "policy.managed_off")
        XCTAssertTrue((policy.lines.first?["message"] as? String ?? "").contains("policy.json"))

        // The policy file must stop the command before any install work.
        let engineRoot = root.appendingPathComponent("engines", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: engineRoot.appendingPathComponent("libreoffice").path))
        XCTAssertEqual(runCLI(["engines", "remove", "libreoffice", "--json"], defaults: defaults, workDirectory: root, helper: helper, manager: manager).code, 3)
    }

    // MARK: - Cancel and watch

    func testSIGINTCancelRemovesPartialOutputAndExits1() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let source = root.appendingPathComponent("src/slow.png")
        try makePNG(source)
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        let control = CLIRunControl()
        let box = OutputBox()
        let finished = expectation(description: "conversion cancelled")
        let exitBox = ResultBox()
        let installation = CLIInstallation(
            realExecutableURL: root.appendingPathComponent("aster"),
            helperURL: helper,
            appBundleURL: nil,
            resourcesURL: nil
        )
        let env = CLIEnvironment(
            defaults: defaults,
            output: { box.appendOut($0) },
            errorOutput: { box.appendErr($0) },
            environment: [:],
            installation: installation,
            helperURL: helper,
            engineManager: manager,
            currentDirectory: root,
            watchPollInterval: 0.05,
            watchSettle: 0,
            cancelGrace: 0.4
        )
        DispatchQueue.global().async {
            exitBox.code = ConversionCLI.run(
                arguments: ["aster", "convert", source.path, "--to", "jpeg", "-o", outDir.path, "--json"],
                environment: env,
                control: control
            )
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.35)
        control.cancel()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(exitBox.code, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("slow.jpg").path))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: outDir.path)) ?? []
        XCTAssertFalse(leftovers.contains { $0.hasPrefix(".aster-tmp-") })
        let lines = box.out.split(separator: "\n").compactMap { line -> [String: Any]? in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let summary = try XCTUnwrap(lines.last)
        XCTAssertEqual(summary["event"] as? String, "summary")
        XCTAssertEqual(summary["ok"] as? Bool, false)
        XCTAssertEqual(summary["cancelled"] as? Bool, true)
    }

    func testWatchConvertsNewFilesAndStopsCleanly() throws {
        let root = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let helper = try makeFakeHelper(in: root)
        let manager = makeManager(defaults: defaults, root: root)
        let folder = root.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let initial = folder.appendingPathComponent("first.png")
        try makePNG(initial)
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        let control = CLIRunControl()
        let box = OutputBox()
        let finished = expectation(description: "watch stopped")
        let exitBox = ResultBox()
        let installation = CLIInstallation(
            realExecutableURL: root.appendingPathComponent("aster"),
            helperURL: helper,
            appBundleURL: nil,
            resourcesURL: nil
        )
        let env = CLIEnvironment(
            defaults: defaults,
            output: { box.appendOut($0) },
            errorOutput: { box.appendErr($0) },
            environment: [:],
            installation: installation,
            helperURL: helper,
            engineManager: manager,
            currentDirectory: root,
            watchPollInterval: 0.05,
            watchSettle: 0,
            cancelGrace: 0.4
        )
        DispatchQueue.global().async {
            exitBox.code = ConversionCLI.run(
                arguments: ["aster", "watch", folder.path, "--to", "jpeg", "-o", outDir.path, "--settle", "0", "--json"],
                environment: env,
                control: control
            )
            finished.fulfill()
        }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline && !box.out.contains("\"event\":\"started\"") {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let second = folder.appendingPathComponent("second.png")
        try makePNG(second)
        let output = outDir.appendingPathComponent("second.jpg")
        let outputDeadline = Date().addingTimeInterval(3)
        while Date() < outputDeadline && !FileManager.default.fileExists(atPath: output.path) {
            Thread.sleep(forTimeInterval: 0.03)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path), box.out + box.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("first.jpg").path))
        control.cancel()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(exitBox.code, 0, box.out + box.err)
        let events = box.out.split(separator: "\n").compactMap { line -> [String: Any]? in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        XCTAssertTrue(events.contains { ($0["event"] as? String) == "started" })
        XCTAssertTrue(events.contains { ($0["event"] as? String) == "stopped" })
    }
}
