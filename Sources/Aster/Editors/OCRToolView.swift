import SwiftUI
import AppKit
import PDFKit
import Vision
import AsterCore

/// OCR tool panel for PDFs and images. It previews the source, recognizes text
/// with Tesseract when installed (Vision fallback for text) and exports text
/// or a searchable PDF.
@MainActor
struct OCRToolView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: OCRToolModel
    @State private var previewImage: NSImage?
    @State private var recognizedText: String = ""
    @State private var recognizedPages: [Data] = []
    @State private var hasRecognized = false
    @State private var status: String?
    @State private var isWorking = false

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let pageCount = OCRSourceKind.from(url: url) == .pdf ? (PDFDocument(url: url)?.pageCount ?? 0) : 1
        _model = State(initialValue: OCRToolModel(sourceURL: url, pageCount: pageCount))
    }

    private var tesseractAvailable: Bool {
        center.isEngineAvailable(ConversionEngineID.tesseract)
    }

    private var readiness: EditorReadiness {
        model.readiness(settings: center.settings, tesseractAvailable: tesseractAvailable)
    }

    private var previewInfo: OCRPreview {
        model.preview(tesseractAvailable: tesseractAvailable)
    }

    private var saveReason: String? {
        if let reason = model.saveDisabledReason(settings: center.settings, tesseractAvailable: tesseractAvailable) {
            return reason
        }
        if !hasRecognized { return "Run Recognize first to preview the text" }
        if model.outputFormat == .searchablePDF && recognizedPages.isEmpty { return "Run Recognize first to preview the pages" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Undo") {
                    model.undo()
                    hasRecognized = false
                    recognizedText = ""
                    recognizedPages = []
                }
                .disabled(!model.canUndo || isWorking)
                Button("Reset") {
                    model.reset()
                    hasRecognized = false
                    recognizedText = ""
                    recognizedPages = []
                }
                .disabled(!model.canUndo || isWorking)
            }
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    EditorPreviewFrame(title: "Source Preview") {
                        if let image = previewImage {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .padding(8)
                        } else {
                            Text("No preview is available for this file.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(previewInfo.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("OCR preview summary")
                }
                .frame(minWidth: 260)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Recognition") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Output", selection: Binding(
                                get: { model.outputFormat },
                                set: { _ = model.setOutputFormat($0); resetRecognition() }
                            )) {
                                ForEach(OCROutputFormat.allCases, id: \.self) { format in
                                    Text(format.title).tag(format)
                                }
                            }
                            .pickerStyle(.segmented)
                            if model.sourceKind == .pdf && model.pageCount > 1 {
                                HStack {
                                    Stepper("From page \(model.pageStart + 1)", value: Binding(
                                        get: { model.pageStart },
                                        set: { _ = model.setPageRange(start: $0, end: max($0, model.pageEnd)); resetRecognition() }
                                    ), in: 0...max(0, model.pageCount - 1))
                                    Stepper("To page \(model.pageEnd + 1)", value: Binding(
                                        get: { model.pageEnd },
                                        set: { _ = model.setPageRange(start: min(model.pageStart, $0), end: $0); resetRecognition() }
                                    ), in: 0...max(0, model.pageCount - 1))
                                }
                            }
                            Text(previewInfo.summary)
                                .font(.callout)
                            if tesseractAvailable {
                                Text("Tesseract is installed and used first.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Vision recognizes text when Tesseract is not installed. Searchable PDF needs Tesseract.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("Recognized Text Preview") {
                        ScrollView {
                            Text(recognizedText.isEmpty ? "Press Recognize to preview the text before saving." : recognizedText)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(recognizedText.isEmpty ? .secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(6)
                        }
                        .frame(minHeight: 150)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(minWidth: 330)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Recognize") { recognize() }
                    .disabled(isWorking || readiness.reason != nil)
                    .help(readiness.reason ?? "Recognize the selected pages for preview")
                Button("Save \(model.outputFormat.title)…") { save() }
                    .disabled(saveReason != nil || isWorking)
                    .help(saveReason ?? "Write the OCR output and keep the original")
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 740, minHeight: 560)
        .onAppear { loadPreview() }
    }

    private func resetRecognition() {
        hasRecognized = false
        recognizedText = ""
        recognizedPages = []
        status = nil
    }

    private func loadPreview() {
        if model.sourceKind == .pdf {
            if let document = PDFDocument(url: url), let page = document.page(at: 0) {
                previewImage = page.asterDisplayThumbnail()
            }
        } else {
            previewImage = NSImage(contentsOf: url)
        }
    }

    private func recognize() {
        guard readiness.reason == nil else {
            status = readiness.reason
            return
        }
        isWorking = true
        status = "Recognizing \(model.pageRangeText)…"
        let sourceURL = url
        let sourceKind = model.sourceKind
        let pageStart = model.pageStart
        let pageEnd = model.pageEnd
        let outputFormat = model.outputFormat
        let binary = tesseractAvailable ? center.engineManager.status(for: ConversionEngineID.tesseract)?.path : nil
        Task {
            let result = await Task.detached {
                OCRRunner.recognize(
                    url: sourceURL,
                    kind: sourceKind,
                    pageStart: pageStart,
                    pageEnd: pageEnd,
                    format: outputFormat,
                    tesseractBinary: binary
                )
            }.value
            isWorking = false
            switch result {
            case .success(let output):
                recognizedText = output.text
                recognizedPages = output.pagePDFData
                hasRecognized = true
                status = "Recognized \(output.text.count) characters with \(output.engine.title). Preview is ready."
            case .failure(let error):
                hasRecognized = false
                status = error.message
            }
        }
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
        switch model.outputFormat {
        case .text:
            do {
                try recognizedText.write(to: output, atomically: true, encoding: .utf8)
                status = "Saved \(output.lastPathComponent). The original is unchanged."
            } catch {
                status = "Could not write \(output.lastPathComponent): \(error.localizedDescription)"
            }
        case .searchablePDF:
            guard let merged = OCRRunner.mergePDFPages(recognizedPages) else {
                status = "Could not build the searchable PDF."
                return
            }
            guard merged.write(to: output) else {
                status = "Could not write \(output.lastPathComponent)."
                return
            }
            status = "Saved \(output.lastPathComponent). The original is unchanged."
        }
    }
}

/// Result of recognizing one file.
struct OCRRecognitionOutput: Sendable {
    let text: String
    let pagePDFData: [Data]
    let engine: OCREngineKind
}

/// Runs Tesseract when installed, falling back to Vision for text output.
enum OCRRunner {
    static func recognize(
        url: URL,
        kind: OCRSourceKind,
        pageStart: Int,
        pageEnd: Int,
        format: OCROutputFormat,
        tesseractBinary: String?
    ) -> Result<OCRRecognitionOutput, EditorProcessError> {
        let pageImages: [NSImage]
        switch loadPageImages(url: url, kind: kind, pageStart: pageStart, pageEnd: pageEnd) {
        case .success(let images):
            pageImages = images
        case .failure(let error):
            return .failure(error)
        }

        if let tesseractBinary {
            let tesseractResult = runTesseract(
                images: pageImages,
                binary: tesseractBinary,
                format: format
            )
            if let tesseractResult { return tesseractResult }
            if format == .searchablePDF {
                return .failure(EditorProcessError(message: "Tesseract could not build the searchable PDF."))
            }
        } else if format == .searchablePDF {
            return .failure(EditorProcessError(message: "Install Tesseract"))
        }

        // Vision fallback for text output.
        var pages: [String] = []
        for image in pageImages {
            guard let text = visionText(from: image) else { continue }
            pages.append(text)
        }
        return .success(OCRRecognitionOutput(text: pages.joined(separator: "\n\n"), pagePDFData: [], engine: .vision))
    }

    static func loadPageImages(
        url: URL,
        kind: OCRSourceKind,
        pageStart: Int,
        pageEnd: Int
    ) -> Result<[NSImage], EditorProcessError> {
        var pageImages: [NSImage] = []
        if kind == .pdf {
            guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                return .failure(EditorProcessError(message: "Could not open the PDF."))
            }
            let lower = min(max(pageStart, 0), document.pageCount - 1)
            let upper = min(max(pageEnd, lower), document.pageCount - 1)
            for index in lower...upper {
                guard let page = document.page(at: index) else { continue }
                pageImages.append(page.asterDisplayThumbnail())
            }
        } else {
            guard let image = NSImage(contentsOf: url) else {
                return .failure(EditorProcessError(message: "Could not open the image."))
            }
            pageImages.append(image)
        }
        guard !pageImages.isEmpty else {
            return .failure(EditorProcessError(message: "No pages to recognize."))
        }
        return .success(pageImages)
    }

    private static func runTesseract(images: [NSImage], binary: String, format: OCROutputFormat) -> Result<OCRRecognitionOutput, EditorProcessError>? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aster-ocr-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        var texts: [String] = []
        var pdfs: [Data] = []
        for (index, image) in images.enumerated() {
            let imageURL = directory.appendingPathComponent("page-\(index).png")
            let baseURL = directory.appendingPathComponent("out-\(index)")
            guard let png = pngData(from: image) else { continue }
            do {
                try png.write(to: imageURL)
            } catch {
                continue
            }
            var arguments = [imageURL.path, baseURL.path]
            if format == .searchablePDF { arguments.append("pdf") }
            let result = EditorProcessRunner.run(binary: binary, arguments: arguments)
            guard case .success = result else { return nil }
            switch format {
            case .text:
                if let text = try? String(contentsOf: baseURL.appendingPathExtension("txt"), encoding: .utf8) {
                    texts.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            case .searchablePDF:
                if let data = try? Data(contentsOf: baseURL.appendingPathExtension("pdf")) {
                    pdfs.append(data)
                }
            }
        }
        if format == .searchablePDF {
            guard pdfs.count == images.count, !pdfs.isEmpty else { return nil }
            return .success(OCRRecognitionOutput(text: "", pagePDFData: pdfs, engine: .tesseract))
        }
        guard !texts.isEmpty else { return nil }
        return .success(OCRRecognitionOutput(text: texts.joined(separator: "\n\n"), pagePDFData: [], engine: .tesseract))
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return png
    }

    private static func visionText(from image: NSImage) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    static func mergePDFPages(_ pages: [Data]) -> PDFDocument? {
        guard !pages.isEmpty else { return nil }
        let result = PDFDocument()
        for data in pages {
            guard let source = PDFDocument(data: data) else { return nil }
            for index in 0..<source.pageCount {
                guard let page = source.page(at: index) else { continue }
                result.insert(page, at: result.pageCount)
            }
        }
        return result
    }
}
