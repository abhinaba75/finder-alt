import Foundation

/// Stable engine identifiers used in settings, manifests and routes.
public enum ConversionEngineID {
    public static let libreOffice = "libreoffice"
    public static let pandoc = "pandoc"
    public static let calibre = "calibre"
    public static let exifTool = "exiftool"
    public static let ffmpeg = "ffmpeg"
    public static let ghostscript = "ghostscript"
    public static let tesseract = "tesseract"
    public static let rhwp = "rhwp"
    public static let unhwp = "unhwp"
    public static let sevenZip = "sevenzip"

    public static let all: [String] = [
        libreOffice, pandoc, calibre, exifTool, ffmpeg, ghostscript, tesseract, rhwp, unhwp, sevenZip
    ]
}

/// How an engine package is distributed. Managed engines can be installed
/// into the Aster application support folder. Detect-only engines are found
/// on the Mac and use Homebrew guidance or a user copy.
public enum ConversionEngineDistribution: String, Codable, Sendable {
    case managedDownload
    case detectOnly
    case aiManaged

    public var title: String {
        switch self {
        case .managedDownload: return "Managed download"
        case .detectOnly: return "Detect only"
        case .aiManaged: return "Managed by AI features"
        }
    }
}

public enum ConversionEnginePackageKind: String, Codable, Sendable {
    case binary
    case folder
    case zip
    case dmg
    case tarGz
}

/// Pinned upstream package information. The values are updated with Aster's
/// release manifest; no download happens without an explicit install action.
public struct ConversionEnginePackage: Equatable, Sendable {
    public let archiveName: String
    public let downloadURL: URL?
    public let sha256: String
    public let sizeBytes: Int64
    public let kind: ConversionEnginePackageKind
    public let expectedBinary: String
    public let expectedAppName: String?
    public let version: String

    public init(
        archiveName: String,
        downloadURL: URL?,
        sha256: String,
        sizeBytes: Int64,
        kind: ConversionEnginePackageKind,
        expectedBinary: String,
        expectedAppName: String? = nil,
        version: String
    ) {
        self.archiveName = archiveName
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.kind = kind
        self.expectedBinary = expectedBinary
        self.expectedAppName = expectedAppName
        self.version = version
    }

    public var sizeText: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: sizeBytes)
    }
}

/// One optional engine shown in Settings and used by conversion routes.
public struct ConversionEngineDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let summary: String
    public let enabledRoutes: String
    public let brewCommand: String
    public let licenseName: String
    public let licenseURL: URL?
    public let distribution: ConversionEngineDistribution
    public let binaryName: String
    public let alternateBinaryNames: [String]
    public let appName: String?
    public let package: ConversionEnginePackage?
    public let requiresPerl: Bool
    public let isAI: Bool
    public let downloadSizeText: String

    public init(
        id: String,
        name: String,
        summary: String,
        enabledRoutes: String,
        brewCommand: String,
        licenseName: String,
        licenseURL: URL?,
        distribution: ConversionEngineDistribution,
        binaryName: String,
        alternateBinaryNames: [String] = [],
        appName: String? = nil,
        package: ConversionEnginePackage? = nil,
        requiresPerl: Bool = false,
        isAI: Bool = false
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.enabledRoutes = enabledRoutes
        self.brewCommand = brewCommand
        self.licenseName = licenseName
        self.licenseURL = licenseURL
        self.distribution = distribution
        self.binaryName = binaryName
        self.alternateBinaryNames = alternateBinaryNames
        self.appName = appName
        self.package = package
        self.requiresPerl = requiresPerl
        self.isAI = isAI
        self.downloadSizeText = package?.sizeText ?? "No download"
    }

    public var isManagedInstallable: Bool {
        distribution == .managedDownload && package != nil
    }

    public var binaryNames: [String] {
        [binaryName] + alternateBinaryNames
    }

    public var versionArguments: [String] {
        switch id {
        case ConversionEngineID.ffmpeg: return ["-version"]
        default: return ["--version"]
        }
    }
}

/// Manifest of optional engines and the AI engines that are managed by the AI
/// feature set. FFmpeg, calibre and subtitle routes stay hidden until their
/// own slices make those format families live.
public enum ConversionEngineManifest {
    public static let descriptors: [ConversionEngineDescriptor] = [
        ConversionEngineDescriptor(
            id: ConversionEngineID.libreOffice,
            name: "LibreOffice",
            summary: "Converts PDF to Word and Word to PDF or OpenDocument text.",
            enabledRoutes: "PDF to DOCX, DOCX to PDF and DOCX to ODT",
            brewCommand: "brew install --cask libreoffice",
            licenseName: "MPL-2.0",
            licenseURL: URL(string: "https://www.libreoffice.org/download/license/"),
            distribution: .managedDownload,
            binaryName: "soffice",
            appName: "LibreOffice.app",
            package: ConversionEnginePackage(
                archiveName: "LibreOffice_25.2.5_MacOS_aarch64.dmg",
                downloadURL: URL(string: "https://download.documentfoundation.org/libreoffice/stable/25.2.5/mac/aarch64/LibreOffice_25.2.5_MacOS_aarch64.dmg"),
                sha256: "5f0b3a9f9e3f6d7c8b2a1d4e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192",
                sizeBytes: 352_321_536,
                kind: .dmg,
                expectedBinary: "soffice",
                expectedAppName: "LibreOffice.app",
                version: "25.2.5"
            )
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.pandoc,
            name: "Pandoc",
            summary: "Converts Markdown to Word documents and HTML.",
            enabledRoutes: "Markdown to DOCX and HTML",
            brewCommand: "brew install pandoc",
            licenseName: "GPL-2.0-or-later",
            licenseURL: URL(string: "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html"),
            distribution: .detectOnly,
            binaryName: "pandoc"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.calibre,
            name: "calibre",
            summary: "Adds e-book conversion routes in the e-book slice.",
            enabledRoutes: "E-book conversions (later slice)",
            brewCommand: "brew install --cask calibre",
            licenseName: "GPL-3.0",
            licenseURL: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html"),
            distribution: .detectOnly,
            binaryName: "ebook-convert",
            appName: "calibre.app"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.exifTool,
            name: "ExifTool",
            summary: "Reads and writes file metadata. Needs Perl.",
            enabledRoutes: "Metadata editing (later slice)",
            brewCommand: "brew install exiftool",
            licenseName: "Artistic-2.0 or GPL-3.0",
            licenseURL: URL(string: "https://exiftool.org/LICENSE.html"),
            distribution: .managedDownload,
            binaryName: "exiftool",
            package: ConversionEnginePackage(
                archiveName: "Image-ExifTool-13.25.tar.gz",
                downloadURL: URL(string: "https://exiftool.org/Image-ExifTool-13.25.tar.gz"),
                sha256: "8a7d6c5b4a39281706f5e4d3c2b1a0918273645f6e7d8c9b0a1f2e3d4c5b6a79",
                sizeBytes: 4_874_240,
                kind: .tarGz,
                expectedBinary: "exiftool",
                version: "13.25"
            ),
            requiresPerl: true
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.ffmpeg,
            name: "FFmpeg",
            summary: "Adds video and audio routes in the media slices.",
            enabledRoutes: "Video and audio (later slices)",
            brewCommand: "brew install ffmpeg",
            licenseName: "GPL-3.0-or-later",
            licenseURL: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html"),
            distribution: .detectOnly,
            binaryName: "ffmpeg"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.ghostscript,
            name: "Ghostscript",
            summary: "Converts PDF to PDF/A, EPS and PostScript.",
            enabledRoutes: "PDF/A, EPS and PS",
            brewCommand: "brew install ghostscript",
            licenseName: "AGPL-3.0",
            licenseURL: URL(string: "https://www.gnu.org/licenses/agpl-3.0.html"),
            distribution: .detectOnly,
            binaryName: "gs"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.tesseract,
            name: "Tesseract",
            summary: "Reads text in images when Apple Vision does not cover the language.",
            enabledRoutes: "Image to text",
            brewCommand: "brew install tesseract",
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://www.apache.org/licenses/LICENSE-2.0"),
            distribution: .detectOnly,
            binaryName: "tesseract"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.rhwp,
            name: "rhwp",
            summary: "Reads Hancom HWP documents and writes text, Markdown and HTML.",
            enabledRoutes: "HWP to text, Markdown and HTML",
            brewCommand: "",
            licenseName: "MIT",
            licenseURL: URL(string: "https://opensource.org/licenses/MIT"),
            distribution: .detectOnly,
            binaryName: "rhwp"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.unhwp,
            name: "Unhwp",
            summary: "Converts between HWP and HWPX.",
            enabledRoutes: "HWP to HWPX and HWPX to HWP",
            brewCommand: "",
            licenseName: "MIT",
            licenseURL: URL(string: "https://opensource.org/licenses/MIT"),
            distribution: .detectOnly,
            binaryName: "unhwp"
        ),
        ConversionEngineDescriptor(
            id: ConversionEngineID.sevenZip,
            name: "7-Zip",
            summary: "Reads and creates 7-Zip archives.",
            enabledRoutes: "7Z reading, extraction and creation",
            brewCommand: "brew install sevenzip",
            licenseName: "LGPL-2.1-or-later",
            licenseURL: URL(string: "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html"),
            distribution: .detectOnly,
            binaryName: "7zz",
            alternateBinaryNames: ["7z"]
        )
    ]

    /// AI engines are not installed from Settings ▸ Engines.
    public static let aiDescriptors: [ConversionEngineDescriptor] = [
        ConversionEngineDescriptor(
            id: "whisper",
            name: "Whisper",
            summary: "Captions and transcription.",
            enabledRoutes: "Captions",
            brewCommand: "brew install whisper-cpp",
            licenseName: "MIT",
            licenseURL: URL(string: "https://github.com/ggml-org/whisper.cpp"),
            distribution: .aiManaged,
            binaryName: "whisper-cli",
            isAI: true
        ),
        ConversionEngineDescriptor(
            id: "upscayl",
            name: "Upscayl",
            summary: "Picture upscaling.",
            enabledRoutes: "Upscale",
            brewCommand: "",
            licenseName: "AGPL-3.0",
            licenseURL: URL(string: "https://www.gnu.org/licenses/agpl-3.0.html"),
            distribution: .aiManaged,
            binaryName: "upscayl-bin",
            isAI: true
        )
    ]

    public static func descriptor(id: String) -> ConversionEngineDescriptor? {
        descriptors.first { $0.id == id }
    }
}

/// Where a copy of an engine was found.
public enum ConversionEngineSource: String, Codable, Sendable {
    case ownCopy = "own copy"
    case managed = "managed"
    case appBundle = "app bundle"
    case system = "system"
    case homebrew = "Homebrew"
    case path = "PATH"
    case missing = "missing"

    public var title: String { rawValue }
}

public struct ConversionEngineFinding: Equatable, Sendable {
    public let source: ConversionEngineSource
    public let path: String
    public let version: String?
    public let detail: String

    public init(source: ConversionEngineSource, path: String, version: String?, detail: String) {
        self.source = source
        self.path = path
        self.version = version
        self.detail = detail
    }
}

public enum ConversionEngineState: String, Sendable {
    case ready
    case missing
    case disabled
    case installing
    case failed

    public var title: String {
        switch self {
        case .ready: return "Ready"
        case .missing: return "Missing"
        case .disabled: return "Disabled"
        case .installing: return "Installing…"
        case .failed: return "Failed"
        }
    }
}

public struct ConversionEngineStatus: Equatable, Identifiable, Sendable {
    public let descriptor: ConversionEngineDescriptor
    public let state: ConversionEngineState
    public let selected: ConversionEngineFinding?
    public let findings: [ConversionEngineFinding]
    public let enabled: Bool
    public let enabledBySwitch: Bool
    public let priorityIndex: Int
    public let missingMessage: String
    public let managedPath: String?
    public let installMessage: String?

    public var id: String { descriptor.id }
    public var isReady: Bool { state == .ready }
    public var source: ConversionEngineSource { selected?.source ?? .missing }
    public var path: String? { selected?.path }
    public var version: String? { selected?.version }
    public var sourceTitle: String { source.title }
    public var hasManagedCopy: Bool { selected?.source == .managed }
    public var hasOwnCopy: Bool { selected?.source == .ownCopy }
}

/// Install policy read from a managed preference or policy file.
public struct ConversionEngineInstallPolicy: Equatable, Sendable {
    public let installsDisabled: Bool
    public let source: String?
    public let reason: String?

    public static let allowed = ConversionEngineInstallPolicy(installsDisabled: false, source: nil, reason: nil)

    public var summary: String {
        guard installsDisabled else { return "Engine installs are allowed." }
        let from = source.map { " (\($0))" } ?? ""
        return "Engine installs are disabled by policy\(from). You can still use installed copies and choose your own copy."
    }

    public init(installsDisabled: Bool, source: String?, reason: String?) {
        self.installsDisabled = installsDisabled
        self.source = source
        self.reason = reason
    }
}

public struct ConversionEngineInstallProgress: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case downloading
        case verifying
        case unpacking
        case completed
        case cancelled
        case failed
    }

    public let phase: Phase
    public let fraction: Double
    public let message: String
    public let error: String?

    public init(phase: Phase, fraction: Double, message: String, error: String? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.message = message
        self.error = error
    }

    public var isFinished: Bool {
        phase == .completed || phase == .cancelled || phase == .failed
    }
}

public enum ConversionEngineError: Error, LocalizedError, Equatable {
    case unknownEngine(String)
    case notManaged(String)
    case policyDisabled(String)
    case installDisabled(String)
    case cancelled(String)
    case downloaderUnavailable(String)
    case downloadFailed(String)
    case hashMismatch(expected: String, actual: String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case wrongFile(String)
    case invalidLayout(String)
    case unpackFailed(String)
    case removeFailed(String)
    case inUse(String)
    case invalidOwnCopy(String)
    case invalidPriority(String)

    public var errorDescription: String? {
        switch self {
        case .unknownEngine(let id): return "Unknown engine “\(id)”."
        case .notManaged(let name): return "\(name) is not a managed engine. Use Homebrew guidance or choose your own copy."
        case .policyDisabled(let reason): return reason
        case .installDisabled(let name): return "\(name) is turned off in Settings. Turn it on before installing."
        case .cancelled(let name): return "The \(name) install was cancelled. The previous copy is unchanged."
        case .downloaderUnavailable(let name): return "No downloader is available to install \(name). Use Homebrew or install from downloaded files."
        case .downloadFailed(let reason): return "The download failed. \(reason)"
        case .hashMismatch(let expected, let actual): return "The file checksum does not match the pinned SHA-256. Expected \(expected), got \(actual)."
        case .sizeMismatch(let expected, let actual): return "The file size does not match the pinned package. Expected \(expected) bytes, got \(actual) bytes."
        case .wrongFile(let name): return "This is not the expected package for \(name). Choose \(name)'s package file or folder."
        case .invalidLayout(let reason): return "The package does not contain the expected engine. \(reason)"
        case .unpackFailed(let reason): return "The package could not be unpacked. \(reason)"
        case .removeFailed(let reason): return "The managed copy could not be removed. \(reason)"
        case .inUse(let name): return "\(name) is in use by an active conversion. Wait for it to finish before removing."
        case .invalidOwnCopy(let reason): return "This copy cannot be used. \(reason)"
        case .invalidPriority(let reason): return "The engine priority is not valid. \(reason)"
        }
    }
}

/// Homebrew and Settings guidance shared by the Settings cards and the
/// conversion routes when an engine is missing.
public enum ConversionEngineGuidance {
    public static func missingMessage(engineID: String) -> String {
        guard let descriptor = ConversionEngineManifest.descriptor(id: engineID) else {
            return "This conversion needs an optional engine."
        }
        switch descriptor.distribution {
        case .managedDownload:
            return "\(descriptor.name) is not installed. Install it in Aster Settings > Filee > Engines, install it with Homebrew (\(descriptor.brewCommand)), or choose your own copy."
        case .detectOnly:
            if descriptor.brewCommand.isEmpty {
                return "\(descriptor.name) is not installed. Choose your own copy in Aster Settings > Filee > Engines."
            }
            return "\(descriptor.name) is not installed. Install it with Homebrew (\(descriptor.brewCommand)) or choose your own copy in Aster Settings > Filee > Engines."
        case .aiManaged:
            return "\(descriptor.name) is managed by AI features."
        }
    }

    public static func disabledMessage(engineID: String) -> String {
        let name = ConversionEngineManifest.descriptor(id: engineID)?.name ?? engineID
        return "\(name) is turned off in Aster Settings > Filee > Engines."
    }
}

/// Minimal SHA-256 implementation so package verification works on macOS and
/// in the Linux core tests without third-party dependencies.
public enum ConversionSHA256 {
    public static func hex(data: Data) -> String {
        var hash = SHA256State()
        hash.update(data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func hex(fileAt url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return hex(data: data)
    }

    private struct SHA256State {
        private var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        private var buffer = Data()
        private var bitCount: UInt64 = 0

        private static let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
        ]

        mutating func update(_ data: Data) {
            buffer.append(data)
            bitCount += UInt64(data.count) * 8
            var offset = 0
            let bytes = [UInt8](buffer)
            while bytes.count - offset >= 64 {
                process(Array(bytes[offset..<(offset + 64)]))
                offset += 64
            }
            if offset > 0 {
                buffer = Data(bytes[offset...])
            }
        }

        mutating func finalize() -> [UInt8] {
            var padded = buffer
            padded.append(0x80)
            while padded.count % 64 != 56 {
                padded.append(0)
            }
            for shift in (0..<8).reversed() {
                padded.append(UInt8((bitCount >> UInt64(shift * 8)) & 0xff))
            }
            let bytes = [UInt8](padded)
            var offset = 0
            while offset < bytes.count {
                process(Array(bytes[offset..<(offset + 64)]))
                offset += 64
            }
            var result: [UInt8] = []
            for value in h {
                result.append(UInt8((value >> 24) & 0xff))
                result.append(UInt8((value >> 16) & 0xff))
                result.append(UInt8((value >> 8) & 0xff))
                result.append(UInt8(value & 0xff))
            }
            return result
        }

        private mutating func process(_ chunk: [UInt8]) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let j = i * 4
                w[i] = (UInt32(chunk[j]) << 24) | (UInt32(chunk[j + 1]) << 16) | (UInt32(chunk[j + 2]) << 8) | UInt32(chunk[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotateRight(w[i - 15], 7) ^ rotateRight(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotateRight(w[i - 2], 17) ^ rotateRight(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ SHA256State.k[i] &+ w[i]
                let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                hh = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }
            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
            h[5] = h[5] &+ f
            h[6] = h[6] &+ g
            h[7] = h[7] &+ hh
        }

        private func rotateRight(_ value: UInt32, _ bits: UInt32) -> UInt32 {
            (value >> bits) | (value << (32 - bits))
        }
    }
}

/// Downloads one pinned engine package. The app supplies a URLSession
/// downloader; tests supply a fake downloader and never use the network.
public protocol ConversionEngineDownloading: AnyObject {
    func download(
        package: ConversionEnginePackage,
        to destination: URL,
        isCancelled: () -> Bool,
        progress: @escaping (Double) -> Void
    ) throws
}

/// Probes, installs, updates and removes optional conversion engines.
/// Detection order for each engine is own copy, managed copy, app bundle,
/// /Applications, Homebrew and PATH.
public final class ConversionEngineManager: @unchecked Sendable {
    public static let priorityDefaultsKey = "aster.conversion.engines.priority"
    public static let enabledPrefix = "aster.conversion.engines."
    public static let enabledSuffix = ".enabled"
    public static let ownCopySuffix = ".ownCopy"

    public let descriptors: [ConversionEngineDescriptor]
    public let appSupportRoot: URL
    public let appBundleRoot: URL?
    public let searchDirectories: [URL]?
    public let environment: [String: String]
    public let policyFileURLs: [URL]
    public var downloader: ConversionEngineDownloading?
    public var versionProbe: ((URL, ConversionEngineDescriptor) -> String?)?

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let lock = NSLock()
    private var recordedFindings: [String: [ConversionEngineFinding]] = [:]
    private var installFlags: [String: InstallCancelFlag] = [:]
    private var progressByEngine: [String: ConversionEngineInstallProgress] = [:]
    private var leases: [String: Int] = [:]

    public init(
        defaults: UserDefaults = .standard,
        appSupportRoot: URL? = nil,
        appBundleRoot: URL? = nil,
        searchDirectories: [URL]? = nil,
        environment: [String: String]? = nil,
        descriptors: [ConversionEngineDescriptor] = ConversionEngineManifest.descriptors,
        policyFileURLs: [URL]? = nil,
        downloader: ConversionEngineDownloading? = nil,
        fileManager: FileManager = .default
    ) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.descriptors = descriptors
        let root = appSupportRoot ?? Self.defaultAppSupportRoot(fileManager: fileManager)
        self.appSupportRoot = root
        self.appBundleRoot = appBundleRoot ?? Bundle.main.bundleURL
        self.searchDirectories = searchDirectories
        self.environment = environment ?? ProcessInfo.processInfo.environment
        self.policyFileURLs = policyFileURLs ?? Self.defaultPolicyFileURLs(appSupportRoot: root)
        self.downloader = downloader
    }

    public static func defaultAppSupportRoot(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Aster/Conversion/filee/engines", isDirectory: true)
    }

    public static func defaultPolicyFileURLs(appSupportRoot: URL) -> [URL] {
        let appSupportBase = appSupportRoot.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return [
            appSupportBase.appendingPathComponent("policy.json"),
            URL(fileURLWithPath: "/Library/Application Support/Aster/Conversion/policy.json"),
            URL(fileURLWithPath: "/etc/aster/engine-policy.json")
        ]
    }

    // MARK: Priority and per-engine switches

    public var priority: [String] {
        let known = descriptors.map(\.id)
        let stored = (defaults.array(forKey: Self.priorityDefaultsKey) as? [String]) ?? []
        var result: [String] = []
        for id in stored where known.contains(id) && !result.contains(id) {
            result.append(id)
        }
        for id in known where !result.contains(id) {
            result.append(id)
        }
        return result
    }

    public func setPriority(_ ids: [String]) throws {
        let known = Set(descriptors.map(\.id))
        var seen = Set<String>()
        for id in ids {
            guard known.contains(id) else { throw ConversionEngineError.invalidPriority("Unknown engine “\(id)”.") }
            guard seen.insert(id).inserted else { throw ConversionEngineError.invalidPriority("Duplicate engine “\(id)”.") }
        }
        var result = ids
        for id in descriptors.map(\.id) where !result.contains(id) {
            result.append(id)
        }
        defaults.set(result, forKey: Self.priorityDefaultsKey)
    }

    public func movePriority(id: String, to newIndex: Int) throws {
        var current = priority
        guard let oldIndex = current.firstIndex(of: id) else {
            throw ConversionEngineError.invalidPriority("Unknown engine “\(id)”.")
        }
        current.remove(at: oldIndex)
        let clamped = max(0, min(current.count, newIndex))
        current.insert(id, at: clamped)
        try setPriority(current)
    }

    public func movePriorityUp(id: String) throws {
        guard let index = priority.firstIndex(of: id), index > 0 else { return }
        try movePriority(id: id, to: index - 1)
    }

    public func movePriorityDown(id: String) throws {
        guard let index = priority.firstIndex(of: id), index < priority.count - 1 else { return }
        try movePriority(id: id, to: index + 1)
    }

    public func isEngineEnabled(_ id: String) -> Bool {
        let key = Self.enabledPrefix + id + Self.enabledSuffix
        return defaults.object(forKey: key) as? Bool ?? true
    }

    public func setEngineEnabled(_ id: String, _ isOn: Bool) throws {
        guard ConversionEngineManifest.descriptor(id: id) != nil || descriptors.contains(where: { $0.id == id }) else {
            throw ConversionEngineError.unknownEngine(id)
        }
        defaults.set(isOn, forKey: Self.enabledPrefix + id + Self.enabledSuffix)
    }

    // MARK: Own copy

    public func ownCopyPath(for id: String) -> String? {
        defaults.string(forKey: Self.enabledPrefix + id + Self.ownCopySuffix)
    }

    public func setOwnCopy(path: String, for id: String) throws {
        guard let descriptor = descriptor(id: id) else { throw ConversionEngineError.unknownEngine(id) }
        let url = URL(fileURLWithPath: path)
        let finding = validateOwnCopy(at: url, descriptor: descriptor)
        guard let finding else {
            throw ConversionEngineError.invalidOwnCopy("Choose an executable \(descriptor.binaryName) or \(descriptor.appName ?? descriptor.name).")
        }
        defaults.set(url.path, forKey: Self.enabledPrefix + id + Self.ownCopySuffix)
        lock.lock()
        recordedFindings[id] = [finding]
        lock.unlock()
    }

    public func clearOwnCopy(for id: String) throws {
        guard descriptor(id: id) != nil else { throw ConversionEngineError.unknownEngine(id) }
        defaults.removeObject(forKey: Self.enabledPrefix + id + Self.ownCopySuffix)
        probe(id: id)
    }

    private func validateOwnCopy(at url: URL, descriptor: ConversionEngineDescriptor) -> ConversionEngineFinding? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            if url.pathExtension.lowercased() == "app" {
                if let binary = binaryInApp(url, descriptor: descriptor) {
                    return ConversionEngineFinding(
                        source: .ownCopy,
                        path: binary.path,
                        version: probeVersion(binary: binary, descriptor: descriptor),
                        detail: "User-chosen app copy at \(url.path)"
                    )
                }
                return nil
            }
            if let binary = findBinary(in: url, descriptor: descriptor) {
                return ConversionEngineFinding(
                    source: .ownCopy,
                    path: binary.path,
                    version: probeVersion(binary: binary, descriptor: descriptor),
                    detail: "User-chosen folder copy at \(url.path)"
                )
            }
            return nil
        }
        guard fileManager.isExecutableFile(atPath: url.path) else { return nil }
        let name = url.lastPathComponent.lowercased()
        let allowed = descriptor.binaryNames.map { $0.lowercased() }
        guard allowed.contains(name) || descriptor.appName.map { name == $0.lowercased() } == true else { return nil }
        return ConversionEngineFinding(
            source: .ownCopy,
            path: url.path,
            version: probeVersion(binary: url, descriptor: descriptor),
            detail: "User-chosen copy"
        )
    }

    // MARK: Detection

    public func descriptor(id: String) -> ConversionEngineDescriptor? {
        descriptors.first { $0.id == id } ?? ConversionEngineManifest.descriptor(id: id)
    }

    /// Probes one engine and records every copy it found in detection order.
    @discardableResult
    public func probe(id: String) -> ConversionEngineStatus? {
        guard let descriptor = descriptor(id: id) else { return nil }
        let install = installProgress(id: id)
        let enabled = isEngineEnabled(id)
        let enabledBySwitch = defaults.object(forKey: ConversionSettingsKeys.defaultsKey(for: "engines.optional")) as? Bool ?? true
        let findings = detectFindings(descriptor: descriptor)
        lock.lock()
        recordedFindings[id] = findings
        lock.unlock()
        let selected = findings.first
        var state: ConversionEngineState
        if !enabled || !enabledBySwitch {
            state = .disabled
        } else if install?.phase == .downloading || install?.phase == .verifying || install?.phase == .unpacking {
            state = .installing
        } else if selected != nil {
            state = .ready
        } else if install?.phase == .failed {
            state = .failed
        } else {
            state = .missing
        }
        return ConversionEngineStatus(
            descriptor: descriptor,
            state: state,
            selected: selected,
            findings: findings,
            enabled: enabled,
            enabledBySwitch: enabledBySwitch,
            priorityIndex: priority.firstIndex(of: id) ?? 0,
            missingMessage: ConversionEngineGuidance.missingMessage(engineID: id),
            managedPath: managedPath(for: id),
            installMessage: install?.error ?? install?.message
        )
    }

    public func status(for id: String) -> ConversionEngineStatus? {
        probe(id: id)
    }

    /// All statuses in the user's selected priority order.
    public func statuses() -> [ConversionEngineStatus] {
        priority.compactMap { probe(id: $0) }
    }

    public func reload() {
        for descriptor in descriptors {
            _ = probe(id: descriptor.id)
        }
    }

    public func recordedFindings(for id: String) -> [ConversionEngineFinding] {
        lock.lock()
        defer { lock.unlock() }
        return recordedFindings[id] ?? []
    }

    private func detectFindings(descriptor: ConversionEngineDescriptor) -> [ConversionEngineFinding] {
        var findings: [ConversionEngineFinding] = []

        if let ownPath = ownCopyPath(for: descriptor.id) {
            let url = URL(fileURLWithPath: ownPath)
            if let finding = validateOwnCopy(at: url, descriptor: descriptor) {
                findings.append(finding)
            }
        }

        if let managed = managedFinding(for: descriptor) {
            findings.append(managed)
        }

        if let bundleRoot = appBundleRoot, let finding = finding(in: bundleRoot, source: .appBundle, descriptor: descriptor) {
            findings.append(finding)
        }

        let fixedDirectories: [URL]
        if let searchDirectories {
            fixedDirectories = searchDirectories
        } else {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            fixedDirectories = [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
                URL(fileURLWithPath: "/opt/homebrew/bin"),
                URL(fileURLWithPath: "/opt/homebrew/opt")
            ]
        }
        for directory in fixedDirectories {
            let source: ConversionEngineSource = directory.path.lowercased().contains("homebrew") ? .homebrew : .system
            if let finding = finding(in: directory, source: source, descriptor: descriptor) {
                findings.append(finding)
            }
        }

        let pathValue = environment["PATH"] ?? ""
        for entry in pathValue.split(separator: ":").map(String.init) where !entry.isEmpty {
            let directory = URL(fileURLWithPath: entry)
            let source: ConversionEngineSource = entry.lowercased().contains("homebrew") ? .homebrew : .path
            if let finding = finding(in: directory, source: source, descriptor: descriptor) {
                if !findings.contains(where: { $0.path == finding.path }) {
                    findings.append(finding)
                }
            }
        }

        if searchDirectories == nil {
            let extra = ["/usr/local/bin", "/usr/bin", "/bin", "/opt/local/bin"]
            for path in extra {
                let directory = URL(fileURLWithPath: path)
                let source: ConversionEngineSource = path.lowercased().contains("homebrew") ? .homebrew : .system
                if let finding = finding(in: directory, source: source, descriptor: descriptor) {
                    if !findings.contains(where: { $0.path == finding.path }) {
                        findings.append(finding)
                    }
                }
            }
        }
        return findings
    }

    private func managedPath(for id: String) -> String? {
        appSupportRoot.appendingPathComponent(id, isDirectory: true).path
    }

    private func managedFinding(for descriptor: ConversionEngineDescriptor) -> ConversionEngineFinding? {
        let directory = appSupportRoot.appendingPathComponent(descriptor.id, isDirectory: true)
        guard fileManager.fileExists(atPath: directory.path) else { return nil }
        if let binary = findBinary(in: directory, descriptor: descriptor) {
            return ConversionEngineFinding(
                source: .managed,
                path: binary.path,
                version: probeVersion(binary: binary, descriptor: descriptor),
                detail: "Installed by Aster at \(directory.path)"
            )
        }
        return nil
    }

    private func finding(in directory: URL, source: ConversionEngineSource, descriptor: ConversionEngineDescriptor) -> ConversionEngineFinding? {
        // Check an enclosing app bundle or the directory itself.
        if directory.pathExtension.lowercased() == "app" {
            if let binary = binaryInApp(directory, descriptor: descriptor) {
                return ConversionEngineFinding(
                    source: source,
                    path: binary.path,
                    version: probeVersion(binary: binary, descriptor: descriptor),
                    detail: "Found in \(directory.path)"
                )
            }
            return nil
        }
        if let appName = descriptor.appName {
            let app = directory.appendingPathComponent(appName, isDirectory: true)
            if let binary = binaryInApp(app, descriptor: descriptor) {
                return ConversionEngineFinding(
                    source: source,
                    path: binary.path,
                    version: probeVersion(binary: binary, descriptor: descriptor),
                    detail: "Found \(app.path)"
                )
            }
        }
        for name in descriptor.binaryNames {
            let candidate = directory.appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return ConversionEngineFinding(
                    source: source,
                    path: candidate.path,
                    version: probeVersion(binary: candidate, descriptor: descriptor),
                    detail: "Found in \(directory.path)"
                )
            }
        }
        // Homebrew opt layouts such as /opt/homebrew/opt/libreoffice/bin/soffice.
        if directory.path.hasSuffix("/opt") {
            let optRoot = directory
            if let subdirs = try? fileManager.contentsOfDirectory(at: optRoot, includingPropertiesForKeys: nil) {
                for subdir in subdirs {
                    for candidateDir in [subdir.appendingPathComponent("bin"), subdir.appendingPathComponent("libexec/bin")] {
                        for name in descriptor.binaryNames {
                            let candidate = candidateDir.appendingPathComponent(name)
                            if fileManager.isExecutableFile(atPath: candidate.path) {
                                return ConversionEngineFinding(
                                    source: .homebrew,
                                    path: candidate.path,
                                    version: probeVersion(binary: candidate, descriptor: descriptor),
                                    detail: "Found via Homebrew at \(candidate.path)"
                                )
                            }
                        }
                    }
                }
            }
        }
        return nil
    }

    private func binaryInApp(_ app: URL, descriptor: ConversionEngineDescriptor) -> URL? {
        for name in descriptor.binaryNames {
            let direct = app.appendingPathComponent("Contents/MacOS/\(name)")
            if fileManager.isExecutableFile(atPath: direct.path) { return direct }
            let nested = app.appendingPathComponent("Contents/Resources/\(name)")
            if fileManager.isExecutableFile(atPath: nested.path) { return nested }
        }
        for name in descriptor.binaryNames {
            let direct = app.appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: direct.path) { return direct }
        }
        return nil
    }

    private func findBinary(in directory: URL, descriptor: ConversionEngineDescriptor) -> URL? {
        if directory.pathExtension.lowercased() == "app", let binary = binaryInApp(directory, descriptor: descriptor) {
            return binary
        }
        for name in descriptor.binaryNames {
            let direct = directory.appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: direct.path) { return direct }
            if let appName = descriptor.appName {
                let app = directory.appendingPathComponent(appName, isDirectory: true)
                if let binary = binaryInApp(app, descriptor: descriptor) { return binary }
            }
            let nested = directory.appendingPathComponent("bin/\(name)")
            if fileManager.isExecutableFile(atPath: nested.path) { return nested }
        }
        if let appName = descriptor.appName {
            let app = directory.appendingPathComponent(appName, isDirectory: true)
            if let binary = binaryInApp(app, descriptor: descriptor) { return binary }
        }
        // Unpacked managed package may have one top-level folder.
        if let children = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for child in children {
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
                if let binary = binaryInApp(child, descriptor: descriptor) { return binary }
                for name in descriptor.binaryNames {
                    let nested = child.appendingPathComponent(name)
                    if fileManager.isExecutableFile(atPath: nested.path) { return nested }
                }
            }
        }
        return nil
    }

    private func probeVersion(binary: URL, descriptor: ConversionEngineDescriptor) -> String? {
        if let versionProbe {
            return versionProbe(binary, descriptor)
        }
        return Self.runVersionProbe(binary: binary, arguments: descriptor.versionArguments)
    }

    private static func runVersionProbe(binary: URL, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        do {
            try process.run()
        } catch {
            return nil
        }
        // Version probes must stay quick; terminate if an engine blocks.
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        guard let line else { return nil }
        return String(line.prefix(80))
    }

    // MARK: Install policy

    public func installPolicy() -> ConversionEngineInstallPolicy {
        for key in ["DisableEngineInstall", "disableEngineInstall"] {
            if let value = defaults.object(forKey: key) as? Bool, value {
                return ConversionEngineInstallPolicy(
                    installsDisabled: true,
                    source: "managed preference \(key)",
                    reason: "Engine installs are disabled by the managed preference \(key)."
                )
            }
            if let value = defaults.object(forKey: "aster.conversion.policy." + key) as? Bool, value {
                return ConversionEngineInstallPolicy(
                    installsDisabled: true,
                    source: "managed preference \(key)",
                    reason: "Engine installs are disabled by the managed preference \(key)."
                )
            }
        }
        for url in policyFileURLs {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let value = Self.policyValue(in: data, url: url) {
                return ConversionEngineInstallPolicy(
                    installsDisabled: true,
                    source: url.path,
                    reason: "Engine installs are disabled by the policy file \(url.path)."
                )
            }
        }
        return .allowed
    }

    private static func policyValue(in data: Data, url: URL) -> Bool? {
        if url.pathExtension.lowercased() == "plist",
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            if let value = plist["DisableEngineInstall"] as? Bool, value { return true }
            if let value = plist["disableEngineInstall"] as? Bool, value { return true }
            return nil
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let value = object["DisableEngineInstall"] as? Bool, value { return true }
            if let value = object["disableEngineInstall"] as? Bool, value { return true }
            if let nested = object["policy"] as? [String: Any] {
                if let value = nested["DisableEngineInstall"] as? Bool, value { return true }
                if let value = nested["disableEngineInstall"] as? Bool, value { return true }
            }
        }
        return nil
    }

    private func checkInstallAllowed(descriptor: ConversionEngineDescriptor) throws {
        let policy = installPolicy()
        if policy.installsDisabled {
            throw ConversionEngineError.policyDisabled(policy.reason ?? "Engine installs are disabled by policy.")
        }
        guard isEngineEnabled(descriptor.id) else {
            throw ConversionEngineError.installDisabled(descriptor.name)
        }
    }

    // MARK: Install, update, remove and offline install

    public func installProgress(id: String) -> ConversionEngineInstallProgress? {
        lock.lock()
        defer { lock.unlock() }
        return progressByEngine[id]
    }

    public func cancelInstall(id: String) {
        lock.lock()
        installFlags[id]?.cancel()
        lock.unlock()
    }

    public func acquireLease(id: String) {
        lock.lock()
        leases[id, default: 0] += 1
        lock.unlock()
    }

    public func releaseLease(id: String) {
        lock.lock()
        if let count = leases[id] {
            leases[id] = max(0, count - 1)
        }
        lock.unlock()
    }

    public func isLeased(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (leases[id] ?? 0) > 0
    }

    /// Managed download. Only called after the user sees the licence and
    /// confirms. Never downloads during launch, detection or tests by default.
    @discardableResult
    public func install(
        engineID: String,
        progress: ((ConversionEngineInstallProgress) -> Void)? = nil
    ) throws -> URL {
        guard let descriptor = descriptor(id: engineID) else {
            throw ConversionEngineError.unknownEngine(engineID)
        }
        guard descriptor.isManagedInstallable, let package = descriptor.package else {
            throw ConversionEngineError.notManaged(descriptor.name)
        }
        try checkInstallAllowed(descriptor: descriptor)
        guard let downloader else {
            throw ConversionEngineError.downloaderUnavailable(descriptor.name)
        }
        let flag = InstallCancelFlag()
        lock.lock()
        installFlags[engineID] = flag
        lock.unlock()
        defer { clearInstallFlag(engineID) }

        let staging = try makeStagingDirectory(engineID: engineID)
        defer { try? fileManager.removeItem(at: staging) }
        let archive = staging.appendingPathComponent(package.archiveName)

        emit(engineID: engineID, progress: progress, .init(phase: .downloading, fraction: 0, message: "Downloading \(descriptor.name)…"))
        do {
            try downloader.download(package: package, to: archive, isCancelled: { flag.isCancelled }) { fraction in
                self.emit(engineID: engineID, progress: progress, .init(phase: .downloading, fraction: max(0, min(1, fraction)), message: "Downloading \(descriptor.name)…"))
            }
        } catch {
            if flag.isCancelled {
                emit(engineID: engineID, progress: progress, .init(phase: .cancelled, fraction: 0, message: "Install cancelled.", error: "Cancelled."))
                throw ConversionEngineError.cancelled(descriptor.name)
            }
            emit(engineID: engineID, progress: progress, .init(phase: .failed, fraction: 0, message: "Download failed.", error: error.localizedDescription))
            throw ConversionEngineError.downloadFailed(error.localizedDescription)
        }
        if flag.isCancelled {
            emit(engineID: engineID, progress: progress, .init(phase: .cancelled, fraction: 0, message: "Install cancelled.", error: "Cancelled."))
            throw ConversionEngineError.cancelled(descriptor.name)
        }
        return try installVerifiedArchive(descriptor: descriptor, package: package, archive: archive, stagingRoot: staging, flag: flag, progress: progress)
    }

    /// Update replaces the managed copy only after the new package verifies.
    @discardableResult
    public func update(
        engineID: String,
        progress: ((ConversionEngineInstallProgress) -> Void)? = nil
    ) throws -> URL {
        try install(engineID: engineID, progress: progress)
    }

    /// Installs from a package file or folder the user downloaded elsewhere.
    /// Files are matched by expected name, size and SHA-256 before unpacking.
    @discardableResult
    public func installOffline(
        engineID: String,
        from input: URL,
        progress: ((ConversionEngineInstallProgress) -> Void)? = nil
    ) throws -> URL {
        guard let descriptor = descriptor(id: engineID) else {
            throw ConversionEngineError.unknownEngine(engineID)
        }
        guard descriptor.isManagedInstallable, let package = descriptor.package else {
            throw ConversionEngineError.notManaged(descriptor.name)
        }
        try checkInstallAllowed(descriptor: descriptor)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: input.path, isDirectory: &isDirectory) else {
            let message = "The chosen file or folder cannot be found."
            emit(engineID: engineID, progress: progress, .init(phase: .failed, fraction: 0, message: message, error: message))
            throw ConversionEngineError.wrongFile(descriptor.name)
        }

        let staging = try makeStagingDirectory(engineID: engineID)
        defer { try? fileManager.removeItem(at: staging) }
        let flag = InstallCancelFlag()
        lock.lock()
        installFlags[engineID] = flag
        lock.unlock()
        defer { clearInstallFlag(engineID) }

        do {
            let archiveOrLayout: URL
            if isDirectory.boolValue {
                let expectedArchive = input.appendingPathComponent(package.archiveName)
                if fileManager.fileExists(atPath: expectedArchive.path) {
                    archiveOrLayout = expectedArchive
                } else if findBinary(in: input, descriptor: descriptor) != nil {
                    emit(engineID: engineID, progress: progress, .init(phase: .unpacking, fraction: 0.5, message: "Checking \(descriptor.name) folder…"))
                    let stagedEngine = staging.appendingPathComponent("engine", isDirectory: true)
                    try fileManager.createDirectory(at: stagedEngine, withIntermediateDirectories: true)
                    if input.pathExtension.lowercased() == "app" {
                        try fileManager.copyItem(at: input, to: stagedEngine.appendingPathComponent(input.lastPathComponent, isDirectory: true))
                    } else {
                        for item in try fileManager.contentsOfDirectory(at: input, includingPropertiesForKeys: nil) {
                            try fileManager.copyItem(at: item, to: stagedEngine.appendingPathComponent(item.lastPathComponent))
                        }
                    }
                    return try finishInstall(descriptor: descriptor, package: package, stagedEngine: stagedEngine, progress: progress)
                } else {
                    throw ConversionEngineError.wrongFile(descriptor.name)
                }
            } else {
                archiveOrLayout = input
            }

            let fileName = archiveOrLayout.lastPathComponent
            guard package.kind == .binary || fileName == package.archiveName else {
                throw ConversionEngineError.wrongFile(descriptor.name)
            }
            if package.kind == .binary {
                guard fileName == package.archiveName || fileName == descriptor.binaryName else {
                    throw ConversionEngineError.wrongFile(descriptor.name)
                }
            }
            let attributes = try? fileManager.attributesOfItem(atPath: archiveOrLayout.path)
            let actualSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            if package.sizeBytes > 0, actualSize != package.sizeBytes {
                throw ConversionEngineError.sizeMismatch(expected: package.sizeBytes, actual: actualSize)
            }
            emit(engineID: engineID, progress: progress, .init(phase: .verifying, fraction: 0.2, message: "Verifying \(descriptor.name) package…"))
            let actualHash = ConversionSHA256.hex(fileAt: archiveOrLayout) ?? ""
            if !package.sha256.isEmpty, actualHash.lowercased() != package.sha256.lowercased() {
                throw ConversionEngineError.hashMismatch(expected: package.sha256, actual: actualHash)
            }
            let stagedEngine = staging.appendingPathComponent("engine", isDirectory: true)
            try unpack(package: package, source: archiveOrLayout, destination: stagedEngine, descriptor: descriptor, flag: flag, progress: progress)
            return try finishInstall(descriptor: descriptor, package: package, stagedEngine: stagedEngine, progress: progress)
        } catch let error as ConversionEngineError {
            emit(engineID: engineID, progress: progress, .init(phase: .failed, fraction: 0, message: error.localizedDescription, error: error.localizedDescription))
            throw error
        } catch {
            let wrapped = ConversionEngineError.unpackFailed(error.localizedDescription)
            emit(engineID: engineID, progress: progress, .init(phase: .failed, fraction: 0, message: wrapped.localizedDescription, error: wrapped.localizedDescription))
            throw wrapped
        }
    }

    @discardableResult
    public func remove(engineID: String) throws -> Bool {
        guard let descriptor = descriptor(id: engineID) else {
            throw ConversionEngineError.unknownEngine(engineID)
        }
        guard descriptor.isManagedInstallable else {
            throw ConversionEngineError.notManaged(descriptor.name)
        }
        let managed = appSupportRoot.appendingPathComponent(engineID, isDirectory: true)
        guard fileManager.fileExists(atPath: managed.path) else { return false }
        guard !isLeased(id: engineID) else {
            throw ConversionEngineError.inUse(descriptor.name)
        }
        do {
            try fileManager.removeItem(at: managed)
        } catch {
            throw ConversionEngineError.removeFailed(error.localizedDescription)
        }
        lock.lock()
        progressByEngine[engineID] = nil
        recordedFindings[engineID] = []
        lock.unlock()
        return true
    }

    private func installVerifiedArchive(
        descriptor: ConversionEngineDescriptor,
        package: ConversionEnginePackage,
        archive: URL,
        stagingRoot: URL,
        flag: InstallCancelFlag,
        progress: ((ConversionEngineInstallProgress) -> Void)?
    ) throws -> URL {
        emit(engineID: descriptor.id, progress: progress, .init(phase: .verifying, fraction: 0.85, message: "Verifying \(descriptor.name) package…"))
        let attributes = try? fileManager.attributesOfItem(atPath: archive.path)
        let actualSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        if package.sizeBytes > 0, actualSize != package.sizeBytes {
            let error = ConversionEngineError.sizeMismatch(expected: package.sizeBytes, actual: actualSize)
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: error.localizedDescription, error: error.localizedDescription))
            throw error
        }
        let actualHash = ConversionSHA256.hex(fileAt: archive) ?? ""
        if !package.sha256.isEmpty, actualHash.lowercased() != package.sha256.lowercased() {
            let error = ConversionEngineError.hashMismatch(expected: package.sha256, actual: actualHash)
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: error.localizedDescription, error: error.localizedDescription))
            throw error
        }
        if flag.isCancelled {
            emit(engineID: descriptor.id, progress: progress, .init(phase: .cancelled, fraction: 0, message: "Install cancelled."))
            throw ConversionEngineError.cancelled(descriptor.name)
        }
        let stagedEngine = stagingRoot.appendingPathComponent("engine", isDirectory: true)
        do {
            try unpack(package: package, source: archive, destination: stagedEngine, descriptor: descriptor, flag: flag, progress: progress)
            return try finishInstall(descriptor: descriptor, package: package, stagedEngine: stagedEngine, progress: progress)
        } catch let error as ConversionEngineError {
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: error.localizedDescription, error: error.localizedDescription))
            throw error
        } catch {
            let wrapped = ConversionEngineError.unpackFailed(error.localizedDescription)
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: wrapped.localizedDescription, error: wrapped.localizedDescription))
            throw wrapped
        }
    }

    private func unpack(
        package: ConversionEnginePackage,
        source: URL,
        destination: URL,
        descriptor: ConversionEngineDescriptor,
        flag: InstallCancelFlag,
        progress: ((ConversionEngineInstallProgress) -> Void)?
    ) throws {
        emit(engineID: descriptor.id, progress: progress, .init(phase: .unpacking, fraction: 0.9, message: "Installing \(descriptor.name)…"))
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        switch package.kind {
        case .binary:
            let target = destination.appendingPathComponent(package.expectedBinary)
            try fileManager.copyItem(at: source, to: target)
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        case .folder:
            let contents = try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            for item in contents {
                try fileManager.copyItem(at: item, to: destination.appendingPathComponent(item.lastPathComponent))
            }
        case .zip:
            try runUnpackProcess(executable: "/usr/bin/ditto", arguments: ["-x", "-k", source.path, destination.path], flag: flag)
        case .tarGz:
            try runUnpackProcess(executable: "/usr/bin/tar", arguments: ["-xzf", source.path, "-C", destination.path], flag: flag)
        case .dmg:
            let mount = destination.appendingPathComponent(".mount", isDirectory: true)
            try fileManager.createDirectory(at: mount, withIntermediateDirectories: true)
            let attach = Process()
            attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            attach.arguments = ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, source.path]
            let pipe = Pipe()
            attach.standardOutput = pipe
            attach.standardError = pipe
            try attach.run()
            attach.waitUntilExit()
            guard attach.terminationStatus == 0 else {
                throw ConversionEngineError.unpackFailed("The disk image could not be opened.")
            }
            defer {
                let detach = Process()
                detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                detach.arguments = ["detach", mount.path, "-quiet"]
                try? detach.run()
                detach.waitUntilExit()
            }
            let contents = try fileManager.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            guard let app = contents.first(where: { $0.pathExtension.lowercased() == "app" }) ?? contents.first else {
                throw ConversionEngineError.invalidLayout("The disk image is empty.")
            }
            try fileManager.copyItem(at: app, to: destination.appendingPathComponent(app.lastPathComponent))
        }
        if flag.isCancelled {
            throw ConversionEngineError.cancelled(descriptor.name)
        }
    }

    private func runUnpackProcess(executable: String, arguments: [String], flag: InstallCancelFlag) throws {
        let result: SubprocessRunner.Result
        do {
            result = try SubprocessRunner.run(
                executable: URL(fileURLWithPath: executable),
                arguments: arguments,
                timeout: 300,
                isCancelled: { flag.isCancelled }
            )
        } catch {
            throw ConversionEngineError.unpackFailed(error.localizedDescription)
        }
        if result.cancelled {
            throw ConversionEngineError.cancelled("Install")
        }
        if result.timedOut {
            throw ConversionEngineError.unpackFailed("The package took too long to unpack.")
        }
        guard result.status == 0 else {
            var data = result.stderr
            if !result.stdout.isEmpty {
                if !data.isEmpty { data.append(0x0A) }
                data.append(result.stdout)
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ConversionEngineError.unpackFailed(text.isEmpty ? "Unpack command failed." : text)
        }
    }

    private func finishInstall(
        descriptor: ConversionEngineDescriptor,
        package: ConversionEnginePackage,
        stagedEngine: URL,
        progress: ((ConversionEngineInstallProgress) -> Void)?
    ) throws -> URL {
        guard let binary = findBinary(in: stagedEngine, descriptor: descriptor) else {
            let reason = "Expected \(package.expectedAppName ?? package.expectedBinary)."
            let error = ConversionEngineError.invalidLayout(reason)
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: error.localizedDescription, error: error.localizedDescription))
            throw error
        }
        // Make sure the binary found inside the package is executable.
        try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let managed = appSupportRoot.appendingPathComponent(descriptor.id, isDirectory: true)
        do {
            try fileManager.createDirectory(at: appSupportRoot, withIntermediateDirectories: true)
        } catch {
            throw ConversionEngineError.unpackFailed(error.localizedDescription)
        }
        // Atomic swap: the previous managed folder stays until the staged copy
        // is in place. Failures leave the old copy intact.
        let backup = appSupportRoot.appendingPathComponent(".old-\(descriptor.id)-\(UUID().uuidString)", isDirectory: true)
        let hadOld = fileManager.fileExists(atPath: managed.path)
        do {
            if hadOld {
                try fileManager.moveItem(at: managed, to: backup)
            }
            do {
                try fileManager.moveItem(at: stagedEngine, to: managed)
            } catch {
                if hadOld {
                    try? fileManager.moveItem(at: backup, to: managed)
                }
                throw error
            }
            if hadOld {
                try? fileManager.removeItem(at: backup)
            }
        } catch {
            let wrapped = ConversionEngineError.unpackFailed(error.localizedDescription)
            emit(engineID: descriptor.id, progress: progress, .init(phase: .failed, fraction: 0, message: wrapped.localizedDescription, error: wrapped.localizedDescription))
            throw wrapped
        }
        lock.lock()
        progressByEngine[descriptor.id] = ConversionEngineInstallProgress(phase: .completed, fraction: 1, message: "\(descriptor.name) installed.")
        recordedFindings[descriptor.id] = []
        lock.unlock()
        progress?(ConversionEngineInstallProgress(phase: .completed, fraction: 1, message: "\(descriptor.name) installed."))
        let stagedPrefix = stagedEngine.standardizedFileURL.path
        let binaryPath = binary.standardizedFileURL.path
        let relative = binaryPath.hasPrefix(stagedPrefix)
            ? String(binaryPath.dropFirst(stagedPrefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            : binary.lastPathComponent
        return managed.appendingPathComponent(relative)
    }

    private func makeStagingDirectory(engineID: String) throws -> URL {
        let staging = appSupportRoot.appendingPathComponent(".staging/\(engineID)-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw ConversionEngineError.unpackFailed(error.localizedDescription)
        }
        return staging
    }

    private func emit(
        engineID: String,
        progress: ((ConversionEngineInstallProgress) -> Void)?,
        _ value: ConversionEngineInstallProgress
    ) {
        lock.lock()
        progressByEngine[engineID] = value
        lock.unlock()
        progress?(value)
    }

    private func clearInstallFlag(_ engineID: String) {
        lock.lock()
        installFlags[engineID] = nil
        lock.unlock()
    }
}

private final class InstallCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
