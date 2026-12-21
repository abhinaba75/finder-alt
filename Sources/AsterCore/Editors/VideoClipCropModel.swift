import Foundation

public enum VideoCropPreset: String, CaseIterable, Codable, Sendable {
    case original
    case square
    case widescreen
    case vertical
    case standard
    case custom

    public var title: String {
        switch self {
        case .original: return "Original"
        case .square: return "Square 1:1"
        case .widescreen: return "Widescreen 16:9"
        case .vertical: return "Vertical 9:16"
        case .standard: return "Standard 4:3"
        case .custom: return "Custom"
        }
    }

    /// Width divided by height, or nil for the uncropped source.
    public var aspectRatio: Double? {
        switch self {
        case .original, .custom: return nil
        case .square: return 1
        case .widescreen: return 16.0 / 9.0
        case .vertical: return 9.0 / 16.0
        case .standard: return 4.0 / 3.0
        }
    }

    public static let presets: [VideoCropPreset] = [.original, .square, .widescreen, .vertical, .standard]
}

public enum VideoClipMode: String, CaseIterable, Codable, Sendable {
    case exact
    case fast

    public var title: String {
        switch self {
        case .exact: return "Exact (re-encode)"
        case .fast: return "Fast (stream copy)"
        }
    }
}

/// Snapshot shown in the clip and crop preview before any file is written.
public struct VideoClipCropPreview: Equatable, Sendable {
    public let trimText: String
    public let trimDuration: Double
    public let cropText: String
    public let outputWidth: Int
    public let outputHeight: Int
    public let keepsAudio: Bool
    public let sourceUntouched: Bool
}

public struct VideoClipCropModel: Equatable {
    private struct State: Equatable {
        var trimStart: Double
        var trimEnd: Double
        var cropRect: EditorRect
        var cropPreset: VideoCropPreset
        var clipMode: VideoClipMode
    }

    public let sourceURL: URL
    public let duration: Double
    public let sourceSize: EditorPoint
    public let keepsAudio = true

    private let initial: State
    private var history: EditorUndoStack<State>

    public init(sourceURL: URL, duration: Double, width: Double, height: Double) {
        let safeDuration = max(0, duration)
        self.sourceURL = sourceURL
        self.duration = safeDuration
        self.sourceSize = EditorPoint(x: max(1, width), y: max(1, height))
        let state = State(
            trimStart: 0,
            trimEnd: safeDuration,
            cropRect: .unit,
            cropPreset: .original,
            clipMode: .exact
        )
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var trimStart: Double { state.trimStart }
    public var trimEnd: Double { state.trimEnd }
    public var cropRect: EditorRect { state.cropRect }
    public var cropPreset: VideoCropPreset { state.cropPreset }
    public var clipMode: VideoClipMode { state.clipMode }
    public var trimDuration: Double { max(0, trimEnd - trimStart) }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }
    public var hasTrim: Bool { trimStart > 0.001 || trimEnd < duration - 0.001 }
    public var hasCrop: Bool { cropRect != .unit }

    /// Minimum clip length in seconds. Shorter selections are clamped so the
    /// clip always has a frame and audio.
    public static let minimumClipDuration = 0.1

    @discardableResult
    public mutating func setTrim(start: Double, end: Double) -> Bool {
        let lower = min(max(start, 0), max(0, duration - Self.minimumClipDuration))
        let upper = min(max(end, lower + Self.minimumClipDuration), duration)
        var next = state
        next.trimStart = lower
        next.trimEnd = upper
        return commit(next)
    }

    @discardableResult
    public mutating func setTrimStart(_ value: Double) -> Bool {
        setTrim(start: value, end: trimEnd)
    }

    @discardableResult
    public mutating func setTrimEnd(_ value: Double) -> Bool {
        setTrim(start: trimStart, end: value)
    }

    @discardableResult
    public mutating func setClipMode(_ mode: VideoClipMode) -> Bool {
        var next = state
        next.clipMode = mode
        return commit(next)
    }

    /// Applies a centered crop for the preset. Original resets to the full frame.
    @discardableResult
    public mutating func applyCropPreset(_ preset: VideoCropPreset) -> Bool {
        var next = state
        next.cropPreset = preset == .custom ? .original : preset
        guard let ratio = next.cropPreset.aspectRatio else {
            next.cropRect = .unit
            return commit(next)
        }
        let sourceAspect = sourceSize.x / sourceSize.y
        let width: Double
        let height: Double
        if sourceAspect > ratio {
            height = 1
            width = ratio / sourceAspect
        } else {
            width = 1
            height = sourceAspect / ratio
        }
        next.cropRect = EditorRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height).clampedUnit()
        return commit(next)
    }

    /// Sets a normalized crop rectangle and clamps it to the source frame.
    @discardableResult
    public mutating func setCropRect(_ rect: EditorRect) -> Bool {
        var next = state
        next.cropRect = rect.clampedUnit()
        next.cropPreset = .custom
        return commit(next)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard history.undo() else { return false }
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard history.redo() else { return false }
        return true
    }

    @discardableResult
    public mutating func reset() -> Bool {
        commit(initial)
    }

    /// Crop rectangle in source pixels, rounded to even values so FFmpeg's
    /// 4:2:0 encoders never reject the filter.
    public var cropPixels: EditorRect {
        let rect = cropRect.clampedUnit()
        let x = floor(rect.x * sourceSize.x / 2) * 2
        let y = floor(rect.y * sourceSize.y / 2) * 2
        let maxWidth = max(2, sourceSize.x - x)
        let maxHeight = max(2, sourceSize.y - y)
        let width = min(max(2, floor(rect.width * sourceSize.x / 2) * 2), floor(maxWidth / 2) * 2)
        let height = min(max(2, floor(rect.height * sourceSize.y / 2) * 2), floor(maxHeight / 2) * 2)
        return EditorRect(x: x, y: y, width: width, height: height)
    }

    public var outputWidth: Int { Int(cropPixels.width) }
    public var outputHeight: Int { Int(cropPixels.height) }

    private static func timeLabel(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let minutes = Int(clamped) / 60
        let secs = clamped - Double(minutes * 60)
        return String(format: "%02d:%04.1f", minutes, secs)
    }

    public var preview: VideoClipCropPreview {
        let crop = cropPixels
        return VideoClipCropPreview(
            trimText: "\(Self.timeLabel(trimStart)) – \(Self.timeLabel(trimEnd))",
            trimDuration: trimDuration,
            cropText: "\(Int(crop.width)) × \(Int(crop.height)) at (\(Int(crop.x)), \(Int(crop.y)))",
            outputWidth: Int(crop.width),
            outputHeight: Int(crop.height),
            keepsAudio: keepsAudio,
            sourceUntouched: true
        )
    }

    public var previewSummary: String {
        "\(preview.trimText) • \(preview.cropText) • \(clipMode.title)"
    }

    /// FFmpeg arguments for a clip export. Audio is always kept, including fast
    /// stream copy mode. Cropping re-encodes video and copies or encodes audio.
    public func clipArguments(output: URL) -> [String] {
        var args = ["-y"]
        if trimStart > 0.001 { args += ["-ss", String(format: "%.3f", trimStart)] }
        args += ["-i", sourceURL.path]
        if trimEnd > 0.001 && trimEnd < duration - 0.001 {
            args += ["-t", String(format: "%.3f", trimDuration)]
        }
        args += ["-map", "0:v:0", "-map", "0:a?"]
        let needsEncode = clipMode == .exact || hasCrop
        if hasCrop {
            let crop = cropPixels
            args += ["-vf", "crop=\(Int(crop.width)):\(Int(crop.height)):\(Int(crop.x)):\(Int(crop.y))"]
        }
        if needsEncode {
            args += ["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p"]
            args += ["-c:a", "aac", "-b:a", "192k"]
        } else {
            args += ["-c:v", "copy", "-c:a", "copy", "-avoid_negative_ts", "make_zero"]
        }
        args += ["-movflags", "+faststart", output.path]
        return args
    }

    /// FFmpeg arguments for a crop export over the full clip range.
    public func cropArguments(output: URL) -> [String] {
        var args = ["-y"]
        if trimStart > 0.001 { args += ["-ss", String(format: "%.3f", trimStart)] }
        args += ["-i", sourceURL.path]
        if trimEnd > 0.001 && trimEnd < duration - 0.001 {
            args += ["-t", String(format: "%.3f", trimDuration)]
        }
        let crop = cropPixels
        args += ["-map", "0:v:0", "-map", "0:a?"]
        args += ["-vf", "crop=\(Int(crop.width)):\(Int(crop.height)):\(Int(crop.x)):\(Int(crop.y))"]
        args += ["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p"]
        args += ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", output.path]
        return args
    }

    public var clipOutputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_clip")
    }

    public var cropOutputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_cropped")
    }

    /// Exact switch and FFmpeg gating for one of the two video tools.
    public func readiness(
        tool: EditorToolID,
        settings: ConversionSettingsStore,
        ffmpegAvailable: Bool
    ) -> EditorReadiness {
        guard tool == .videoClip || tool == .videoCrop else {
            return .blocked(EditorToolAvailability.unsupportedSelectionReason)
        }
        if let reason = EditorToolAvailability.reason(for: tool, settings: settings) {
            return .blocked(reason)
        }
        guard ffmpegAvailable else {
            return .missingEngine(EditorToolAvailability.missingEngineReason(engineID: ConversionEngineID.ffmpeg))
        }
        guard duration > 0 else { return .blocked("Video duration is unknown") }
        return .ready()
    }

    private mutating func commit(_ next: State) -> Bool {
        guard history.commit(next) else { return false }
        return true
    }
}
