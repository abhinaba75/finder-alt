import SwiftUI
import AppKit
import PDFKit
import AsterCore

/// PDF Finishing panel: compress, flatten or repair a PDF with a clear preview
/// and exact reason when Ghostscript is missing for repair.
@MainActor
struct PDFFinishingView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: PDFFinishingModel
    @State private var document: PDFDocument?
    @State private var status: String?
    @State private var isWorking = false

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let bytes = Int64(values?.fileSize ?? 0)
        _model = State(initialValue: PDFFinishingModel(sourceURL: url, fileSizeBytes: bytes))
    }

    private var ghostscriptAvailable: Bool {
        center.isEngineAvailable(ConversionEngineID.ghostscript)
    }

    private var readiness: EditorReadiness {
        model.readiness(settings: center.settings, ghostscriptAvailable: ghostscriptAvailable)
    }

    private var saveReason: String? {
        model.saveDisabledReason(settings: center.settings, ghostscriptAvailable: ghostscriptAvailable)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Undo") { model.undo() }
                    .disabled(!model.canUndo || isWorking)
                Button("Reset") { model.reset() }
                    .disabled(!model.canUndo || isWorking)
            }
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Finishing Preview")
                        .font(.headline)
                    if let image = previewImage {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 320)
                            .asterGlassSurface(
                                in: RoundedRectangle(cornerRadius: 8),
                                fallbackFill: Color(nsColor: .controlBackgroundColor),
                                fallbackStroke: Color.secondary.opacity(0.25)
                            )
                    }
                    Text(model.previewSummary)
                        .font(.callout)
                        .accessibilityLabel("Finishing preview summary")
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Source size", value: byteText(model.fileSizeBytes))
                        if let estimate = model.preview.estimatedBytes {
                            LabeledContent("Estimated size", value: byteText(estimate))
                        } else {
                            LabeledContent("Estimated size", value: "Depends on the repair")
                        }
                        LabeledContent("Output", value: model.outputURL.lastPathComponent)
                        LabeledContent("Original", value: model.originalUntouched ? "Kept unchanged" : "Protected")
                    }
                    .font(.callout)
                }
                .frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Operation") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Operation", selection: Binding(
                                get: { model.operation },
                                set: { _ = model.setOperation($0) }
                            )) {
                                ForEach(PDFFinishingOperation.allCases, id: \.self) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            Text(model.operation.summary)
                                .font(.callout)
                            Text(model.operation.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                    }

                    if model.operation == .compress {
                        GroupBox("Compression") {
                            HStack {
                                Text("Quality")
                                Slider(value: Binding(
                                    get: { model.compressionQuality },
                                    set: { _ = model.setCompressionQuality($0) }
                                ), in: 0.1...1.0)
                                Text("\(Int(model.compressionQuality * 100))%")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .frame(width: 42, alignment: .trailing)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if model.operation == .flatten {
                        GroupBox("Flattening") {
                            HStack {
                                Text("Resolution")
                                Slider(value: Binding(
                                    get: { Double(model.flattenDPI) },
                                    set: { _ = model.setFlattenDPI(Int($0.rounded())) }
                                ), in: 72...300, step: 6)
                                Text("\(model.flattenDPI) DPI")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .frame(width: 56, alignment: .trailing)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if model.operation == .repair {
                        GroupBox("Repair Engine") {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ghostscriptAvailable ? "Ghostscript is ready." : "Install Ghostscript to repair damaged PDFs.")
                                    .font(.callout)
                                Text("Other finishing operations work without an external tool.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .frame(minWidth: 270)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Save Finished PDF…") { save() }
                    .disabled(saveReason != nil || isWorking)
                    .help(saveReason ?? "Write the finished PDF and keep the original")
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 520)
        .onAppear {
            document = PDFDocument(url: url)
            if let page = document?.page(at: 0) {
                previewImage = page.thumbnail(of: page.bounds(for: .mediaBox).size, for: .mediaBox)
            }
        }
    }

    @State private var previewImage: NSImage?

    private func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func save() {
        guard saveReason == nil else {
            status = saveReason
            return
        }
        let output = EditorOutputNaming.availableURL(model.outputURL) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !EditorOutputNaming.isProtectedSource(source: url, output: output) else {
            status = EditorToolAvailability.originalProtectedReason
            return
        }
        switch model.operation {
        case .compress, .flatten:
            guard let source = document ?? PDFDocument(url: url),
                  let rendered = PDFFinishingRenderer.render(source: source, model: model) else {
                status = "Could not build the finished PDF."
                return
            }
            guard rendered.write(to: output) else {
                status = "Could not write \(output.lastPathComponent)."
                return
            }
            status = "Saved \(output.lastPathComponent). The original is unchanged."
        case .repair:
            guard let binary = center.engineManager.status(for: ConversionEngineID.ghostscript)?.path else {
                status = EditorToolAvailability.missingEngineReason(engineID: ConversionEngineID.ghostscript)
                return
            }
            isWorking = true
            status = "Repairing \(url.lastPathComponent)…"
            let arguments = model.repairArguments(output: output)
            Task {
                let result = await Task.detached {
                    EditorProcessRunner.run(binary: binary, arguments: arguments)
                }.value
                isWorking = false
                switch result {
                case .success:
                    status = "Saved \(output.lastPathComponent). The original is unchanged."
                case .failure(let error):
                    status = error.message
                }
            }
        }
    }
}

/// Compresses pages into JPEG images or flattens pages into images, then
/// writes the result as a new PDF.
enum PDFFinishingRenderer {
    static func render(source: PDFDocument, model: PDFFinishingModel) -> PDFDocument? {
        guard source.pageCount > 0 else { return nil }
        let result = PDFDocument()
        for index in 0..<source.pageCount {
            guard let page = source.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let thumbnail = page.thumbnail(of: bounds.size, for: .mediaBox)
            let image: NSImage
            if model.operation == .compress, let compressed = compressedImage(thumbnail, quality: model.compressionQuality) {
                image = compressed
            } else {
                image = thumbnail
            }
            guard let pdfPage = PDFPage(image: image) else { return nil }
            result.insert(pdfPage, at: result.pageCount)
        }
        return result
    }

    private static func compressedImage(_ image: NSImage, quality: Double) -> NSImage? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]),
              let compressed = NSImage(data: jpeg) else {
            return nil
        }
        return compressed
    }
}
