import Foundation
import XCTest
@testable import AsterCore

final class ConversionEngineTests: XCTestCase {
    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aster-engine-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeStub(_ name: String, in directory: URL, output: String = "fake 1.2.3") throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try "#!/bin/sh\necho \"\(output)\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func suiteDefaults() -> (UserDefaults, String) {
        let name = "aster.engine.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    private func customDescriptor(
        id: String,
        archiveName: String = "fake-engine.bin",
        sha256: String,
        sizeBytes: Int64,
        kind: ConversionEnginePackageKind = .binary,
        expectedBinary: String = "soffice"
    ) -> ConversionEngineDescriptor {
        let base = ConversionEngineManifest.descriptor(id: id)!
        let package = ConversionEnginePackage(
            archiveName: archiveName,
            downloadURL: URL(string: "https://example.invalid/\(archiveName)"),
            sha256: sha256,
            sizeBytes: sizeBytes,
            kind: kind,
            expectedBinary: expectedBinary,
            expectedAppName: base.appName,
            version: "9.9.9"
        )
        return ConversionEngineDescriptor(
            id: base.id,
            name: base.name,
            summary: base.summary,
            enabledRoutes: base.enabledRoutes,
            brewCommand: base.brewCommand,
            licenseName: base.licenseName,
            licenseURL: base.licenseURL,
            distribution: .managedDownload,
            binaryName: base.binaryName,
            alternateBinaryNames: base.alternateBinaryNames,
            appName: base.appName,
            package: package,
            requiresPerl: base.requiresPerl,
            isAI: base.isAI
        )
    }

    func testManifestHasTenEnginesAndAIManagedLabel() {
        let names = ConversionEngineManifest.descriptors.map(\.name)
        XCTAssertEqual(names, ["LibreOffice", "Pandoc", "calibre", "ExifTool", "FFmpeg", "Ghostscript", "Tesseract", "rhwp", "Unhwp", "7-Zip"])
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "ghostscript")?.brewCommand, "brew install ghostscript")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "sevenzip")?.brewCommand, "brew install sevenzip")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "sevenzip")?.binaryName, "7zz")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "tesseract")?.brewCommand, "brew install tesseract")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "ffmpeg")?.brewCommand, "brew install ffmpeg")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "pandoc")?.brewCommand, "brew install pandoc")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "libreoffice")?.distribution, .managedDownload)
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "ghostscript")?.distribution, .detectOnly)
        XCTAssertTrue(ConversionEngineManifest.aiDescriptors.allSatisfy(\.isAI))
        XCTAssertTrue(ConversionEngineManifest.aiDescriptors.allSatisfy { $0.distribution == .aiManaged })
        XCTAssertTrue(ConversionEngineGuidance.missingMessage(engineID: "ghostscript").contains("brew install ghostscript"))
        XCTAssertTrue(ConversionEngineGuidance.missingMessage(engineID: "tesseract").contains("Tesseract"))
        XCTAssertTrue(ConversionEngineGuidance.missingMessage(engineID: "pandoc").contains("brew install pandoc"))
    }

    func testDetectionOrderOwnManagedBundleApplicationsHomebrewAndPath() throws {
        let base = try tempDirectory()
        let appSupport = base.appendingPathComponent("engines")
        let bundle = base.appendingPathComponent("bundle")
        let applications = base.appendingPathComponent("Applications")
        let homebrew = base.appendingPathComponent("homebrew/bin")
        let pathDir = base.appendingPathComponent("pathbin")
        let ownDir = base.appendingPathComponent("own")
        let (defaults, _) = suiteDefaults()

        let own = try makeStub("ffmpeg", in: ownDir, output: "own 1.0")
        let managed = try makeStub("ffmpeg", in: appSupport.appendingPathComponent("ffmpeg"), output: "managed 2.0")
        let bundled = try makeStub("ffmpeg", in: bundle, output: "bundle 3.0")
        let system = try makeStub("ffmpeg", in: applications, output: "system 4.0")
        let brew = try makeStub("ffmpeg", in: homebrew, output: "brew 5.0")
        let path = try makeStub("ffmpeg", in: pathDir, output: "path 6.0")

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = pathDir.path
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: bundle,
            searchDirectories: [applications, homebrew],
            environment: env,
            downloader: nil
        )
        try manager.setOwnCopy(path: own.path, for: "ffmpeg")
        let status = try XCTUnwrap(manager.status(for: "ffmpeg"))
        XCTAssertEqual(status.source, .ownCopy)
        XCTAssertEqual(status.path, own.path)
        XCTAssertEqual(status.version, "own 1.0")
        let sources = status.findings.map(\.source)
        XCTAssertEqual(sources, [.ownCopy, .managed, .appBundle, .system, .homebrew, .path])
        XCTAssertEqual(status.findings.map(\.path), [own.path, managed.path, bundled.path, system.path, brew.path, path.path])
        XCTAssertTrue(status.isReady)
        XCTAssertEqual(manager.recordedFindings(for: "ffmpeg").count, 6)

        // Remove the own copy and check that the managed copy becomes selected.
        try manager.clearOwnCopy(for: "ffmpeg")
        let afterClear = try XCTUnwrap(manager.status(for: "ffmpeg"))
        XCTAssertEqual(afterClear.source, .managed)
        XCTAssertEqual(afterClear.path, managed.path)
        XCTAssertEqual(afterClear.version, "managed 2.0")

        // A missing engine records no findings and carries the install message.
        let missing = try XCTUnwrap(manager.status(for: "tesseract"))
        XCTAssertEqual(missing.state, .missing)
        XCTAssertTrue(missing.findings.isEmpty)
        XCTAssertTrue(missing.missingMessage.contains("brew install tesseract"))
    }

    func testOwnCopyValidationAndPerEngineSwitch() throws {
        let base = try tempDirectory()
        let appSupport = base.appendingPathComponent("engines")
        let (defaults, _) = suiteDefaults()
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""]
        )
        let bogus = base.appendingPathComponent("not-an-engine")
        try "hello".write(to: bogus, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try manager.setOwnCopy(path: bogus.path, for: "ffmpeg"))

        let copy = try makeStub("ffmpeg", in: base.appendingPathComponent("mycopy"))
        try manager.setOwnCopy(path: copy.path, for: "ffmpeg")
        XCTAssertEqual(manager.status(for: "ffmpeg")?.source, .ownCopy)
        try manager.setEngineEnabled("ffmpeg", false)
        let disabled = try XCTUnwrap(manager.status(for: "ffmpeg"))
        XCTAssertEqual(disabled.state, .disabled)
        XCTAssertFalse(disabled.enabled)
        XCTAssertEqual(disabled.path, copy.path)
        try manager.setEngineEnabled("ffmpeg", true)
        XCTAssertEqual(manager.status(for: "ffmpeg")?.state, .ready)
    }

    func testPriorityOrderPersistsAndReorders() throws {
        let base = try tempDirectory()
        let (defaults, _) = suiteDefaults()
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: base.appendingPathComponent("engines"),
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""]
        )
        XCTAssertEqual(manager.priority.first, "libreoffice")
        XCTAssertEqual(manager.statuses().map(\.id), manager.priority)
        try manager.movePriorityUp(id: "tesseract")
        XCTAssertEqual(manager.priority[manager.priority.count - 4], "ghostscript")
        XCTAssertEqual(manager.priority[manager.priority.count - 5], "tesseract")
        try manager.movePriority(id: "tesseract", to: 0)
        XCTAssertEqual(manager.priority.first, "tesseract")
        XCTAssertEqual(manager.statuses().first?.id, "tesseract")
        try manager.setPriority(["ghostscript", "tesseract"])
        XCTAssertEqual(manager.priority.prefix(2), ["ghostscript", "tesseract"])
        XCTAssertEqual(manager.priority.count, 10)
        XCTAssertThrowsError(try manager.setPriority(["ghostscript", "ghostscript"]))
        XCTAssertThrowsError(try manager.setPriority(["not-an-engine"]))
        let second = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: base.appendingPathComponent("engines"),
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""]
        )
        XCTAssertEqual(second.priority.prefix(2), ["ghostscript", "tesseract"])
    }

    func testPolicyFileAndManagedPreferenceBlockInstalls() throws {
        let base = try tempDirectory()
        let policy = base.appendingPathComponent("policy.json")
        try "{\"DisableEngineInstall\": true}\n".write(to: policy, atomically: true, encoding: .utf8)
        let (defaults, _) = suiteDefaults()
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: base.appendingPathComponent("engines"),
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            policyFileURLs: [policy]
        )
        let filePolicy = manager.installPolicy()
        XCTAssertTrue(filePolicy.installsDisabled)
        XCTAssertEqual(filePolicy.source, policy.path)
        XCTAssertTrue(filePolicy.summary.contains("disabled by policy"))
        XCTAssertThrowsError(try manager.install(engineID: "libreoffice")) { error in
            guard case ConversionEngineError.policyDisabled = error else {
                return XCTFail("Expected policyDisabled, got \(error)")
            }
        }

        let (defaults2, _) = suiteDefaults()
        defaults2.set(true, forKey: "DisableEngineInstall")
        let prefManager = ConversionEngineManager(
            defaults: defaults2,
            appSupportRoot: base.appendingPathComponent("engines2"),
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            policyFileURLs: []
        )
        XCTAssertTrue(prefManager.installPolicy().installsDisabled)
        XCTAssertTrue(prefManager.installPolicy().summary.contains("managed preference"))
        XCTAssertThrowsError(try prefManager.installOffline(engineID: "libreoffice", from: base)) { error in
            guard case ConversionEngineError.policyDisabled = error else {
                return XCTFail("Expected policyDisabled, got \(error)")
            }
        }
    }

    func testOfflineBinaryInstallUpdateRemoveAndLease() throws {
        let base = try tempDirectory()
        let appSupport = base.appendingPathComponent("engines")
        let (defaults, _) = suiteDefaults()
        let payload = "fake-libreoffice-binary"
        let data = Data(payload.utf8)
        let source = base.appendingPathComponent("fake-engine.bin")
        try data.write(to: source)
        let hash = ConversionSHA256.hex(data: data)
        let descriptor = customDescriptor(id: "libreoffice", sha256: hash, sizeBytes: Int64(data.count), expectedBinary: "soffice")
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [descriptor]
        )
        // Probe alone never installs anything.
        XCTAssertEqual(manager.status(for: "libreoffice")?.state, .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: appSupport.appendingPathComponent("libreoffice").path))

        var phases: [ConversionEngineInstallProgress.Phase] = []
        let installed = try manager.installOffline(engineID: "libreoffice", from: source) { progress in
            phases.append(progress.phase)
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installed.path))
        XCTAssertEqual(try String(contentsOf: installed, encoding: .utf8), payload)
        XCTAssertTrue(phases.contains(.verifying))
        XCTAssertTrue(phases.contains(.unpacking))
        XCTAssertEqual(phases.last, .completed)
        let managed = try XCTUnwrap(manager.status(for: "libreoffice"))
        XCTAssertEqual(managed.source, .managed)
        XCTAssertTrue(managed.hasManagedCopy)
        XCTAssertEqual(managed.state, .ready)

        // Update replaces the managed copy.
        let payload2 = "fake-libreoffice-binary-v2"
        let data2 = Data(payload2.utf8)
        let source2 = base.appendingPathComponent("fake-engine-2.bin")
        try data2.write(to: source2)
        let descriptor2 = customDescriptor(id: "libreoffice", archiveName: "fake-engine-2.bin", sha256: ConversionSHA256.hex(data: data2), sizeBytes: Int64(data2.count), expectedBinary: "soffice")
        let updateManager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [descriptor2]
        )
        let updated = try updateManager.installOffline(engineID: "libreoffice", from: source2)
        XCTAssertEqual(try String(contentsOf: updated, encoding: .utf8), payload2)

        // Hash mismatch is rejected and leaves the verified copy intact.
        let bad = base.appendingPathComponent("fake-engine-2.bin")
        try Data("tampered".utf8).write(to: bad)
        XCTAssertThrowsError(try updateManager.installOffline(engineID: "libreoffice", from: bad)) { error in
            guard case ConversionEngineError.sizeMismatch = error else {
                return XCTFail("Expected size mismatch, got \(error)")
            }
        }
        XCTAssertEqual(try String(contentsOf: updated, encoding: .utf8), payload2)

        let badHash = customDescriptor(id: "libreoffice", archiveName: "fake-engine-2.bin", sha256: String(repeating: "0", count: 64), sizeBytes: Int64(Data("tampered".utf8).count), expectedBinary: "soffice")
        let hashManager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [badHash]
        )
        XCTAssertThrowsError(try hashManager.installOffline(engineID: "libreoffice", from: bad)) { error in
            guard case ConversionEngineError.hashMismatch = error else {
                return XCTFail("Expected hash mismatch, got \(error)")
            }
        }
        XCTAssertEqual(try String(contentsOf: updated, encoding: .utf8), payload2)

        // Wrong package name is rejected before unpacking.
        let wrong = base.appendingPathComponent("wrong-name.bin")
        try data2.write(to: wrong)
        XCTAssertThrowsError(try updateManager.installOffline(engineID: "libreoffice", from: wrong)) { error in
            guard case ConversionEngineError.wrongFile = error else {
                return XCTFail("Expected wrongFile, got \(error)")
            }
        }

        // Lease blocks removal; removing a user/system copy is refused.
        updateManager.acquireLease(id: "libreoffice")
        XCTAssertThrowsError(try updateManager.remove(engineID: "libreoffice")) { error in
            guard case ConversionEngineError.inUse = error else {
                return XCTFail("Expected inUse, got \(error)")
            }
        }
        updateManager.releaseLease(id: "libreoffice")
        XCTAssertTrue(try updateManager.remove(engineID: "libreoffice"))
        XCTAssertEqual(updateManager.status(for: "libreoffice")?.state, .missing)
        XCTAssertThrowsError(try updateManager.remove(engineID: "ghostscript")) { error in
            guard case ConversionEngineError.notManaged = error else {
                return XCTFail("Expected notManaged, got \(error)")
            }
        }
    }

    func testOfflineFolderInstallAndManagedDownloadCancel() throws {
        let base = try tempDirectory()
        let appSupport = base.appendingPathComponent("engines")
        let (defaults, _) = suiteDefaults()
        let folder = base.appendingPathComponent("LibreOffice.app")
        _ = try makeStub("soffice", in: folder.appendingPathComponent("Contents/MacOS"))

        let descriptor = customDescriptor(id: "libreoffice", archiveName: "ignored.dmg", sha256: "", sizeBytes: 0, kind: .folder, expectedBinary: "soffice")
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [descriptor],
            downloader: FakeDownloader()
        )
        let installed = try manager.installOffline(engineID: "libreoffice", from: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))
        XCTAssertEqual(manager.status(for: "libreoffice")?.source, .managed)

        // Explicit managed install downloads through the injected downloader,
        // and cancel leaves the previous managed copy intact.
        let payload = Data("new-download".utf8)
        let archive = base.appendingPathComponent("fake-engine-download.bin")
        try payload.write(to: archive)
        let downloadDescriptor = customDescriptor(id: "libreoffice", archiveName: "fake-engine-download.bin", sha256: ConversionSHA256.hex(data: payload), sizeBytes: Int64(payload.count), expectedBinary: "soffice")
        let downloader = FakeDownloader(source: archive)
        let downloadManager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [downloadDescriptor],
            downloader: downloader
        )
        var progressFractions: [Double] = []
        let downloaded = try downloadManager.install(engineID: "libreoffice") { progress in
            if progress.phase == .downloading { progressFractions.append(progress.fraction) }
        }
        XCTAssertEqual(try String(contentsOf: downloaded, encoding: .utf8), "new-download")
        XCTAssertEqual(downloader.callCount, 1)
        XCTAssertTrue(progressFractions.contains(0.5))
        XCTAssertEqual(progressFractions.last, 1.0)

        let cancelledDownloader = FakeDownloader(source: archive)
        let cancelManager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: appSupport,
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [downloadDescriptor],
            downloader: cancelledDownloader
        )
        var cancelManagerRef: ConversionEngineManager?
        let bucket = CancelBucket()
        cancelledDownloader.onProgress = {
            cancelManagerRef?.cancelInstall(id: "libreoffice")
            bucket.cancelled = true
        }
        cancelManagerRef = cancelManager
        XCTAssertThrowsError(try cancelManager.install(engineID: "libreoffice") { progress in
            if progress.phase == .downloading, progress.fraction == 0.5, !bucket.cancelled {
                cancelManager.cancelInstall(id: "libreoffice")
            }
        }) { error in
            guard case ConversionEngineError.cancelled = error else {
                return XCTFail("Expected cancelled, got \(error)")
            }
        }
        XCTAssertEqual(try String(contentsOf: managedBinary(in: appSupport.appendingPathComponent("libreoffice")), encoding: .utf8), "new-download")
        XCTAssertEqual(cancelManager.installProgress(id: "libreoffice")?.phase, .cancelled)
    }

    private func managedBinary(in directory: URL) -> URL {
        directory.appendingPathComponent("soffice")
    }

    private func makeNoisyTarGz(at url: URL) throws {
        var tar = Data()
        func appendHeader(name: String, size: Int) {
            var header = [UInt8](repeating: 0, count: 512)
            func put(_ text: String, at offset: Int, length: Int) {
                let bytes = Array(text.utf8.prefix(length))
                for (index, byte) in bytes.enumerated() { header[offset + index] = byte }
            }
            put(name, at: 0, length: 100)
            put("0000644", at: 100, length: 8)
            put("0000000", at: 108, length: 8)
            put("0000000", at: 116, length: 8)
            put(String(format: "%011o", size), at: 124, length: 12)
            put("00000000000", at: 136, length: 12)
            for index in 148..<156 { header[index] = 0x20 }
            header[156] = UInt8(ascii: "0")
            put("ustar", at: 257, length: 6)
            put("00", at: 263, length: 2)
            let checksum = header.reduce(0) { $0 + Int($1) }
            put(String(format: "%06o", checksum), at: 148, length: 8)
            header[154] = 0
            header[155] = 0x20
            tar.append(contentsOf: header)
        }
        func appendFile(name: String, content: Data) {
            appendHeader(name: name, size: content.count)
            tar.append(content)
            let remainder = content.count % 512
            if remainder != 0 { tar.append(Data(count: 512 - remainder)) }
        }
        let content = Data("x".utf8)
        appendFile(name: "a", content: content)
        for index in 0..<3000 {
            appendFile(name: "a/b\(index)", content: content)
        }
        tar.append(Data(count: 1024))
        let tarURL = url.deletingLastPathComponent().appendingPathComponent("noisy.tar")
        try tar.write(to: tarURL)
        defer { try? FileManager.default.removeItem(at: tarURL) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = ["-c", tarURL.path]
        gzip.standardOutput = handle
        try gzip.run()
        gzip.waitUntilExit()
        XCTAssertEqual(gzip.terminationStatus, 0)
    }

    func testUnpackProcessDrainsLargeStderr() throws {
        let base = try tempDirectory()
        let archive = base.appendingPathComponent("noisy.tar.gz")
        try makeNoisyTarGz(at: archive)
        let data = try Data(contentsOf: archive)
        let (defaults, _) = suiteDefaults()
        let descriptor = customDescriptor(
            id: "libreoffice",
            archiveName: "noisy.tar.gz",
            sha256: ConversionSHA256.hex(data: data),
            sizeBytes: Int64(data.count),
            kind: .tarGz,
            expectedBinary: "soffice"
        )
        let manager = ConversionEngineManager(
            defaults: defaults,
            appSupportRoot: base.appendingPathComponent("engines"),
            appBundleRoot: base.appendingPathComponent("none"),
            searchDirectories: [],
            environment: ["PATH": ""],
            descriptors: [descriptor]
        )
        let finished = expectation(description: "unpack finishes")
        let outcome = EngineInstallOutcome()
        DispatchQueue.global().async {
            do {
                let url = try manager.installOffline(engineID: "libreoffice", from: archive)
                outcome.set(.success(url))
            } catch let error as ConversionEngineError {
                outcome.set(.failure(error))
            } catch {
                outcome.set(.failure(.unpackFailed(error.localizedDescription)))
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 20)
        guard case .failure(let error)? = outcome.get() else {
            return XCTFail("Expected the noisy package to fail unpacking.")
        }
        guard case .unpackFailed(let message) = error else {
            return XCTFail("Expected unpackFailed, got \(error)")
        }
        XCTAssertFalse(message.isEmpty)
    }

    func testSHA256KnownVector() {
        XCTAssertEqual(ConversionSHA256.hex(data: Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(ConversionSHA256.hex(data: Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testEngineRoutesOnlyAppearForLiveFamiliesAndAvailableEngines() throws {
        let base = try tempDirectory()
        let pdf = base.appendingPathComponent("report.pdf")
        let docx = base.appendingPathComponent("letter.docx")
        let md = base.appendingPathComponent("notes.md")
        let png = base.appendingPathComponent("photo.png")
        let mp4 = base.appendingPathComponent("clip.mp4")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)
        try Data("PK".utf8).write(to: docx)
        try Data("# Title\n".utf8).write(to: md)
        try Data("png".utf8).write(to: png)
        try Data("mp4".utf8).write(to: mp4)

        let noEngines: (String) -> Bool = { _ in false }
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: png, engineAvailable: noEngines).map(\.id), ["jpeg", "heic", "webp", "tiff", "bmp", "pdf", "text"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: md, engineAvailable: noEngines).map(\.id), ["text", "html"])
        XCTAssertNil(ConversionSupport.route(sourceURL: pdf, targetFormatID: "docx", engineAvailable: noEngines))
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "text", engineAvailable: noEngines)?.kind, .visionOCR)
        // Video routes use FFmpeg for containers, audio extraction and frames.
        let allEngines: (String) -> Bool = { _ in true }
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: mp4, engineAvailable: allEngines).map(\.id).contains("mp3"))
        XCTAssertEqual(ConversionSupport.route(sourceURL: mp4, targetFormatID: "mp3", engineAvailable: allEngines)?.kind, .ffmpeg)
        XCTAssertNil(ConversionSupport.route(sourceURL: mp4, targetFormatID: "mp4", engineAvailable: allEngines))

        let libre = ConversionSupport.route(sourceURL: pdf, targetFormatID: "docx", engineAvailable: allEngines)
        XCTAssertEqual(libre?.kind, .libreOffice)
        XCTAssertEqual(libre?.engineID, "libreoffice")
        XCTAssertEqual(ConversionSupport.route(sourceURL: docx, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .libreOffice)
        XCTAssertEqual(ConversionSupport.route(sourceURL: docx, targetFormatID: "odt", engineAvailable: allEngines)?.kind, .libreOffice)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: pdf, engineAvailable: allEngines).map(\.id), ["png", "jpeg", "tiff", "bmp", "docx", "text", "pdfa", "eps", "ps"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "pdfa", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "eps", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "ps", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "docx", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "html", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "html", engineAvailable: noEngines)?.kind, .textCodec)
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "text", engineAvailable: allEngines)?.kind, .tesseract)
        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "pdfa"), "pdf")

        // Missing engine messages name what to install instead of failing silently.
        let pdfDocx = try XCTUnwrap(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "docx", engineAvailable: noEngines))
        XCTAssertTrue(pdfDocx.contains("LibreOffice"))
        XCTAssertTrue(pdfDocx.contains("brew install --cask libreoffice"))
        let pdfEPS = try XCTUnwrap(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "eps", engineAvailable: noEngines))
        XCTAssertTrue(pdfEPS.contains("Ghostscript"))
        XCTAssertTrue(pdfEPS.contains("brew install ghostscript"))
        let mdDocx = try XCTUnwrap(ConversionSupport.missingEngineMessage(sourceURL: md, targetFormatID: "docx", engineAvailable: noEngines))
        XCTAssertTrue(mdDocx.contains("Pandoc"))
        // Vision OCR is the built-in fallback, so image and PDF text never
        // report a missing Tesseract install.
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: png, targetFormatID: "text", engineAvailable: noEngines))
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "text", engineAvailable: noEngines))
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "docx", engineAvailable: allEngines))
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "jpeg", engineAvailable: noEngines))
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: md, targetFormatID: "html", engineAvailable: noEngines))

        let menu = ConversionMenuBuilder.plan(for: [pdf], engineAvailable: allEngines) { _ in true }
        XCTAssertTrue(menu?.targets.contains(where: { $0.formatID == "docx" }) ?? false)
        XCTAssertTrue(menu?.targets.contains(where: { $0.formatID == "pdfa" }) ?? false)
        let menuNoEngines = ConversionMenuBuilder.plan(for: [pdf], engineAvailable: noEngines) { _ in true }
        XCTAssertFalse(menuNoEngines?.targets.contains(where: { $0.formatID == "docx" }) ?? true)
        XCTAssertFalse(menuNoEngines?.targets.contains(where: { $0.formatID == "pdfa" }) ?? true)
    }
}

private final class FakeDownloader: ConversionEngineDownloading {
    let source: URL?
    var callCount = 0
    var onProgress: (() -> Void)?

    init(source: URL? = nil) {
        self.source = source
    }

    func download(
        package: ConversionEnginePackage,
        to destination: URL,
        isCancelled: () -> Bool,
        progress: @escaping (Double) -> Void
    ) throws {
        callCount += 1
        progress(0.5)
        onProgress?()
        if isCancelled() { return }
        if let source {
            try FileManager.default.copyItem(at: source, to: destination)
        } else {
            try Data("downloaded".utf8).write(to: destination)
        }
        if isCancelled() { return }
        progress(1.0)
    }
}

private final class CancelBucket {
    var cancelled = false
}

private final class EngineInstallOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<URL, ConversionEngineError>?

    func set(_ result: Result<URL, ConversionEngineError>) {
        lock.lock()
        value = result
        lock.unlock()
    }

    func get() -> Result<URL, ConversionEngineError>? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
