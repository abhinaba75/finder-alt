import SwiftUI
import AppKit
import PDFKit
import AsterCore

/// PDF Sign panel: previews the page, takes a drawn or typed signature, lets
/// the user place and resize it and flattens it into a new `_signed` PDF.
@MainActor
struct PDFSignView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: PDFSignModel
    @State private var document: PDFDocument?
    @State private var previewImage: NSImage?
    @State private var typedText: String = ""
    @State private var status: String?

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let doc = PDFDocument(url: url)
        _document = State(initialValue: doc)
        _model = State(initialValue: PDFSignModel(sourceURL: url, pageCount: doc?.pageCount ?? 1))
    }

    private var readiness: EditorReadiness {
        PDFSignModel.readiness(settings: center.settings)
    }

    private var saveReason: String? {
        if let reason = readiness.reason { return reason }
        return model.saveDisabledReason
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Undo") { refreshPreview() }
                    .disabled(!model.canUndo)
                Button("Clear Signature") {
                    model.clearSignature()
                    typedText = ""
                    refreshPreview()
                }
                .disabled(model.draft.isEmpty)
            }
            EditorReasonBanner(reason: readiness.reason)
            if let warning = model.warning {
                Text(warning)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    EditorPreviewFrame(title: "Page \(model.pageNumber) Preview") {
                        ZStack {
                            if let image = previewImage {
                                Image(nsImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            } else {
                                Text("This PDF could not be previewed.")
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { proxy in
                                let rect = model.placement
                                let width = proxy.size.width * rect.width
                                let height = proxy.size.height * rect.height
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.accentColor, lineWidth: 2)
                                    .background(Color.accentColor.opacity(0.12))
                                    .frame(width: width, height: height)
                                    .position(
                                        x: proxy.size.width * (rect.minX + rect.width / 2),
                                        y: proxy.size.height * (rect.minY + rect.height / 2)
                                    )
                                    .overlay(
                                        Text(signatureOverlayText)
                                            .font(.system(size: max(8, height * 0.45), weight: .medium, design: .serif))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.2)
                                            .frame(width: max(20, width - 8), height: max(12, height - 4))
                                            .position(
                                                x: proxy.size.width * (rect.minX + rect.width / 2),
                                                y: proxy.size.height * (rect.minY + rect.height / 2)
                                            )
                                    )
                            }
                            .aspectRatio(previewAspectRatio, contentMode: .fit)
                        }
                        .padding(8)
                    }
                    Text(model.previewSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Signature") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Kind", selection: Binding(
                                get: { model.signatureKind },
                                set: { model.setSignatureKind($0) }
                            )) {
                                ForEach(PDFSignatureKind.allCases, id: \.self) { kind in
                                    Text(kind.title).tag(kind)
                                }
                            }
                            .pickerStyle(.segmented)
                            if model.signatureKind == .typed {
                                TextField("Type your name", text: $typedText)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: typedText) { _, newValue in
                                        model.setTypedText(newValue)
                                    }
                            } else {
                                SignaturePad(strokes: model.strokes) { strokes in
                                    model.setDrawnStrokes(strokes)
                                }
                                .frame(height: 90)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                                Text("Draw your signature above with the mouse or trackpad.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("Placement on Page") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Stepper("Page \(model.pageNumber) of \(model.pageCount)", value: Binding(
                                    get: { model.pageIndex },
                                    set: { model.setPage($0); refreshPreview() }
                                ), in: 0...max(0, model.pageCount - 1))
                            }
                            slider(title: "X", value: model.placement.x, range: 0...max(0.05, 1 - model.placement.width)) { value in
                                model.movePlacement(x: value, y: model.placement.y)
                            }
                            slider(title: "Y", value: model.placement.y, range: 0...max(0.05, 1 - model.placement.height)) { value in
                                model.movePlacement(x: model.placement.x, y: value)
                            }
                            slider(title: "Width", value: model.placement.width, range: 0.06...1) { value in
                                model.resizePlacement(width: value, height: model.placement.height)
                            }
                            slider(title: "Height", value: model.placement.height, range: 0.04...1) { value in
                                model.resizePlacement(width: model.placement.width, height: value)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .frame(minWidth: 280)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Save Signed PDF…") { save() }
                    .disabled(saveReason != nil)
                    .help(saveReason ?? "Flatten the signature into a new PDF and keep the original")
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 520)
        .onAppear {
            refreshPreview()
            typedText = model.typedText
        }
    }

    private var previewAspectRatio: CGFloat {
        if let page = document?.page(at: model.pageIndex) {
            let size = page.bounds(for: .mediaBox).size
            if size.width > 0 && size.height > 0 { return size.width / size.height }
        }
        return 0.707
    }

    private var signatureOverlayText: String {
        if model.signatureKind == .typed {
            let trimmed = model.typedText.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Signature" : trimmed
        }
        return model.draft.isEmpty ? "Draw signature" : "Signature"
    }

    private func slider(title: String, value: Double, range: ClosedRange<Double>, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
                .frame(width: 46, alignment: .leading)
            Slider(value: Binding(
                get: { min(max(value, range.lowerBound), range.upperBound) },
                set: { onChange($0) }
            ), in: range)
            Text(String(format: "%.2f", value))
                .font(.caption)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func refreshPreview() {
        if document == nil {
            document = PDFDocument(url: url)
        }
        guard let page = document?.page(at: model.pageIndex) else {
            previewImage = nil
            return
        }
        let bounds = page.bounds(for: .mediaBox)
        previewImage = page.thumbnail(of: bounds.size, for: .mediaBox)
    }

    private func save() {
        guard saveReason == nil else {
            status = saveReason
            return
        }
        guard let source = document ?? PDFDocument(url: url) else {
            status = "This PDF could not be opened."
            return
        }
        let output = EditorOutputNaming.availableURL(model.outputURL) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !EditorOutputNaming.isProtectedSource(source: url, output: output) else {
            status = EditorToolAvailability.originalProtectedReason
            return
        }
        guard let flattened = PDFSignRenderer.flattened(
            document: source,
            model: model,
            signature: model.draft
        ) else {
            status = "Could not build the signed PDF."
            return
        }
        guard flattened.write(to: output) else {
            status = "Could not write \(output.lastPathComponent)."
            return
        }
        status = "Saved \(output.lastPathComponent) with a flattened signature. The original is unchanged."
    }
}

/// Draws strokes on a canvas and reports normalized strokes in top-left space.
struct SignaturePad: NSViewRepresentable {
    let strokes: [[EditorPoint]]
    let onChange: ([[EditorPoint]]) -> Void

    func makeNSView(context: Context) -> SignatureCanvasView {
        let canvas = SignatureCanvasView()
        canvas.onChange = onChange
        canvas.strokes = strokes
        return canvas
    }

    func updateNSView(_ nsView: SignatureCanvasView, context: Context) {
        nsView.onChange = onChange
        if nsView.strokes != strokes {
            nsView.strokes = strokes
            nsView.needsDisplay = true
        }
    }
}

@MainActor
final class SignatureCanvasView: NSView {
    var strokes: [[EditorPoint]] = []
    var onChange: (([[EditorPoint]]) -> Void)?
    private var activeStroke: [EditorPoint] = []

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        activeStroke = [normalized(point)]
        strokes.append(activeStroke)
        onChange?(strokes)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = normalized(convert(event.locationInWindow, from: nil))
        activeStroke.append(point)
        if !strokes.isEmpty {
            strokes[strokes.count - 1] = activeStroke
        }
        onChange?(strokes)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        activeStroke = []
    }

    private func normalized(_ point: NSPoint) -> EditorPoint {
        let x = bounds.width > 0 ? min(max(point.x / bounds.width, 0), 1) : 0
        let y = bounds.height > 0 ? min(max(point.y / bounds.height, 0), 1) : 0
        return EditorPoint(x: Double(x), y: Double(y))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.labelColor.setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: NSPoint(x: stroke[0].x * bounds.width, y: stroke[0].y * bounds.height))
            for point in stroke.dropFirst() {
                path.line(to: NSPoint(x: point.x * bounds.width, y: point.y * bounds.height))
            }
            path.stroke()
        }
    }
}

/// Flattens a PDF page by rendering it to an image and drawing the signature
/// on top before writing the new document.
enum PDFSignRenderer {
    static func flattened(document: PDFDocument, model: PDFSignModel, signature: PDFSignatureDraft) -> PDFDocument? {
        let result = PDFDocument()
        let pageCount = document.pageCount
        guard pageCount > 0 else { return nil }
        for index in 0..<pageCount {
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let thumbnail = page.thumbnail(of: bounds.size, for: .mediaBox)
            let image = NSImage(size: bounds.size)
            image.lockFocus()
            thumbnail.draw(in: NSRect(origin: .zero, size: bounds.size))
            if index == model.pageIndex, !signature.isEmpty {
                drawSignature(signature, in: model.placement, pageSize: bounds.size)
            }
            image.unlockFocus()
            let flattenedPage = PDFPage(image: image)
            result.insert(flattenedPage, at: result.pageCount)
        }
        return result
    }

    private static func drawSignature(_ signature: PDFSignatureDraft, in placement: EditorRect, pageSize: NSSize) {
        // Model placement uses a top-left origin; AppKit drawing here uses a
        // bottom-left origin, so convert the Y position.
        let rect = NSRect(
            x: placement.x * pageSize.width,
            y: (1 - placement.maxY) * pageSize.height,
            width: placement.width * pageSize.width,
            height: placement.height * pageSize.height
        )
        switch signature.kind {
        case .typed:
            let text = signature.typedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let fontSize = max(9, rect.height * 0.55)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont(name: "Snell Roundhand", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style
            ]
            let attributed = NSAttributedString(string: text, attributes: attributes)
            let textSize = attributed.size()
            let drawRect = NSRect(
                x: rect.minX,
                y: rect.midY - textSize.height / 2,
                width: rect.width,
                height: textSize.height
            )
            attributed.draw(in: drawRect)
        case .drawn:
            NSColor.labelColor.setStroke()
            for stroke in signature.strokes where stroke.count > 1 {
                let path = NSBezierPath()
                path.lineWidth = max(1.5, rect.height * 0.04)
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                let first = stroke[0]
                path.move(to: NSPoint(x: rect.minX + first.x * rect.width, y: rect.maxY - first.y * rect.height))
                for point in stroke.dropFirst() {
                    path.line(to: NSPoint(x: rect.minX + point.x * rect.width, y: rect.maxY - point.y * rect.height))
                }
                path.stroke()
            }
        }
    }
}
