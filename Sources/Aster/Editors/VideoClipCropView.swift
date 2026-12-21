import SwiftUI
import AVKit
import AVFoundation
import AsterCore

/// Native clip and crop editor with an AVKit preview, trim points, crop
/// presets and an optional FFmpeg export.
@MainActor
struct VideoClipCropView: View {
    let url: URL
    let center: ConversionCenter
    let initialTool: EditorToolID

    @State private var model: VideoClipCropModel
    @State private var player: AVPlayer
    @State private var status: String?
    @State private var isExporting = false

    init(url: URL, center: ConversionCenter, initialTool: EditorToolID = .videoClip) {
        self.url = url
        self.center = center
        self.initialTool = initialTool
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        let duration = seconds.isFinite ? seconds : 0
        let track = asset.tracks(withMediaType: .video).first
        let size = track?.naturalSize ?? .zero
        _model = State(initialValue: VideoClipCropModel(
            sourceURL: url,
            duration: duration,
            width: Double(size.width),
            height: Double(size.height)
        ))
        _player = State(initialValue: AVPlayer(url: url))
    }

    private var settings: ConversionSettingsStore { center.settings }

    private var ffmpegAvailable: Bool {
        center.isEngineAvailable(ConversionEngineID.ffmpeg)
    }

    private var clipReadiness: EditorReadiness {
        model.readiness(tool: .videoClip, settings: settings, ffmpegAvailable: ffmpegAvailable)
    }

    private var cropReadiness: EditorReadiness {
        model.readiness(tool: .videoCrop, settings: settings, ffmpegAvailable: ffmpegAvailable)
    }

    private var activeReadiness: EditorReadiness {
        initialTool == .videoCrop && cropReadiness.enabled ? cropReadiness : clipReadiness
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Undo") { model.undo() }
                    .disabled(!model.canUndo)
                Button("Reset") { model.reset() }
                    .disabled(!model.canUndo)
            }

            EditorReasonBanner(reason: activeReadiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack {
                        VideoPlayer(player: player)
                            .frame(minWidth: 320, minHeight: 220)
                        GeometryReader { proxy in
                            let rect = model.cropRect
                            Rectangle()
                                .stroke(Color.accentColor, lineWidth: 2)
                                .background(Color.accentColor.opacity(0.08))
                                .frame(width: proxy.size.width * CGFloat(rect.width), height: proxy.size.height * CGFloat(rect.height))
                                .position(
                                    x: proxy.size.width * CGFloat(rect.minX) + proxy.size.width * CGFloat(rect.width) / 2,
                                    y: proxy.size.height * CGFloat(rect.minY) + proxy.size.height * CGFloat(rect.height) / 2
                                )
                        }
                        .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(model.previewSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clip and crop preview")
                }
                .frame(minWidth: 330)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Trim") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("In")
                                Slider(value: Binding(
                                    get: { model.trimStart },
                                    set: { _ = model.setTrimStart($0) }
                                ), in: 0...max(0.2, model.duration - 0.1))
                                Text(String(format: "%.1fs", model.trimStart))
                                    .monospacedDigit()
                                    .frame(width: 46, alignment: .trailing)
                            }
                            HStack {
                                Text("Out")
                                Slider(value: Binding(
                                    get: { model.trimEnd },
                                    set: { _ = model.setTrimEnd($0) }
                                ), in: 0.1...max(0.2, model.duration))
                                Text(String(format: "%.1fs", model.trimEnd))
                                    .monospacedDigit()
                                    .frame(width: 46, alignment: .trailing)
                            }
                            Text("\(String(format: "%.1f", model.trimDuration)) seconds • audio kept")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("Mode", selection: Binding(
                                get: { model.clipMode },
                                set: { _ = model.setClipMode($0) }
                            )) {
                                ForEach(VideoClipMode.allCases, id: \.self) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("Crop") {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Preset", selection: Binding(
                                get: { model.cropPreset },
                                set: { _ = model.applyCropPreset($0) }
                            )) {
                                ForEach(VideoCropPreset.presets, id: \.self) { preset in
                                    Text(preset.title).tag(preset)
                                }
                            }
                            if model.cropPreset == .custom {
                                Text("Custom")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(model.preview.cropText)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text("Output \(model.outputWidth) × \(model.outputHeight)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .frame(minWidth: 260)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Export Clip…") {
                    export(tool: .videoClip)
                }
                .disabled(isExporting || !clipReadiness.canRun || !model.hasTrim)
                .help(clipReadiness.reason ?? "Write the trimmed clip and keep audio")
                Button("Export Cropped…") {
                    export(tool: .videoCrop)
                }
                .disabled(isExporting || !cropReadiness.canRun || !model.hasCrop)
                .help(cropReadiness.reason ?? "Write the cropped video and keep audio")
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 680, minHeight: 480)
        .onDisappear { player.pause() }
    }

    private func export(tool: EditorToolID) {
        guard let binary = center.engineManager.status(for: ConversionEngineID.ffmpeg)?.path else {
            status = EditorToolAvailability.missingEngineReason(engineID: ConversionEngineID.ffmpeg)
            return
        }
        let proposed = tool == .videoClip ? model.clipOutputURL : model.cropOutputURL
        let output = EditorOutputNaming.availableURL(proposed) { FileManager.default.fileExists(atPath: $0.path) }
        let arguments = tool == .videoClip ? model.clipArguments(output: output) : model.cropArguments(output: output)
        guard !EditorOutputNaming.isProtectedSource(source: url, output: output) else {
            status = EditorToolAvailability.originalProtectedReason
            return
        }
        isExporting = true
        status = "Exporting \(output.lastPathComponent)…"
        Task {
            let result = await Task.detached {
                EditorProcessRunner.run(binary: binary, arguments: arguments)
            }.value
            isExporting = false
            switch result {
            case .success:
                status = "Saved \(output.lastPathComponent). The original is unchanged."
            case .failure(let error):
                status = error.message
            }
        }
    }
}
