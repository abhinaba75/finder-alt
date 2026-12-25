import SwiftUI
import AppKit
import PDFKit
import AsterCore

/// PDF N-up and Print Studio panel with page setup controls and a live sheet
/// preview before the new N-up PDF is written.
@MainActor
struct PDFNUpView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: PDFNUpModel
    @State private var document: PDFDocument?
    @State private var status: String?

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let doc = PDFDocument(url: url)
        _document = State(initialValue: doc)
        _model = State(initialValue: PDFNUpModel(sourceURL: url, pageCount: doc?.pageCount ?? 0))
    }

    private var readiness: EditorReadiness {
        PDFNUpModel.readiness(settings: center.settings, pageCount: model.pageCount)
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
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Print Preview")
                        .font(.headline)
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(model.preview.sheets, id: \.sheetIndex) { sheet in
                                sheetPreview(sheet)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                    }
                    .asterGlassSurface(
                        in: RoundedRectangle(cornerRadius: 8),
                        fallbackFill: Color(nsColor: .underPageBackgroundColor),
                        fallbackStroke: nil
                    )
                    Text(model.previewSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("N-up preview summary")
                }
                .frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Page Setup") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Pages per sheet", selection: Binding(
                                get: { model.pagesPerSheet },
                                set: { _ = model.setPagesPerSheet($0) }
                            )) {
                                ForEach(PDFNUpPagesPerSheet.allCases, id: \.self) { value in
                                    Text("\(value.rawValue)-up (\(value.columns) × \(value.rows))").tag(value)
                                }
                            }
                            Picker("Order", selection: Binding(
                                get: { model.order },
                                set: { _ = model.setOrder($0) }
                            )) {
                                ForEach(PDFNUpOrder.allCases, id: \.self) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            Picker("Paper", selection: Binding(
                                get: { model.sheetSize },
                                set: { _ = model.setSheetSize($0) }
                            )) {
                                ForEach(PDFNUpSheetSize.allCases, id: \.self) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            HStack {
                                Text("Margin")
                                Slider(value: Binding(
                                    get: { model.margin },
                                    set: { _ = model.setMargin($0) }
                                ), in: 0...72)
                                Text("\(Int(model.margin)) pt")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .frame(width: 42, alignment: .trailing)
                            }
                            Toggle("Cut marks", isOn: Binding(
                                get: { model.cutMarks },
                                set: { _ = model.setCutMarks($0) }
                            ))
                        }
                        .padding(.vertical, 4)
                    }
                    Text("Each sheet places \(model.slotsPerSheet) pages with \(Int(model.margin)) pt margins. Cut marks follow the grid boundaries.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                Button("Save N-up PDF…") { save() }
                    .disabled(readiness.reason != nil || !model.originalUntouched)
                    .help(readiness.reason ?? "Write the N-up PDF and keep the original")
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 560)
    }

    private func sheetPreview(_ sheet: PDFNUpSheet) -> some View {
        let size = model.sheetPointSize
        let aspect = CGFloat(max(0.2, size.x / size.y))
        return VStack(spacing: 4) {
            Text("Sheet \(sheet.sheetIndex + 1) of \(model.sheetCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = width / aspect
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                    ForEach(sheet.slots, id: \.slotIndex) { slot in
                        let rect = slot.rect
                        let sx = width / CGFloat(size.x)
                        Rectangle()
                            .fill(slot.pageIndex == nil ? Color.clear : Color.accentColor.opacity(0.08))
                            .overlay(
                                Text(slot.pageIndex.map { "Page \($0 + 1)" } ?? "Empty")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            )
                            .overlay(Rectangle().stroke(Color.secondary.opacity(0.45), lineWidth: 1))
                            .frame(width: CGFloat(rect.width) * sx, height: CGFloat(rect.height) * sx)
                            .offset(x: CGFloat(rect.x) * sx, y: CGFloat(rect.y) * sx)
                    }
                    ForEach(Array(sheet.cutLines.enumerated()), id: \.offset) { _, line in
                        let sx = width / CGFloat(size.x)
                        Path { path in
                            path.move(to: CGPoint(x: CGFloat(line.start.x) * sx, y: CGFloat(line.start.y) * sx))
                            path.addLine(to: CGPoint(x: CGFloat(line.end.x) * sx, y: CGFloat(line.end.y) * sx))
                        }
                        .stroke(Color.red.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .frame(width: width, height: height)
            }
            .aspectRatio(aspect, contentMode: .fit)
        }
    }

    private func save() {
        guard readiness.reason == nil else {
            status = readiness.reason
            return
        }
        guard let source = document ?? PDFDocument(url: url),
              let rendered = PDFNUpRenderer.render(document: source, model: model) else {
            status = "Could not build the N-up PDF."
            return
        }
        let output = EditorOutputNaming.availableURL(model.outputURL) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !EditorOutputNaming.isProtectedSource(source: url, output: output) else {
            status = EditorToolAvailability.originalProtectedReason
            return
        }
        guard rendered.write(to: output) else {
            status = "Could not write \(output.lastPathComponent)."
            return
        }
        status = "Saved \(output.lastPathComponent) with \(model.sheetCount) sheets. The original is unchanged."
    }
}

/// Composes N-up sheets by drawing source page thumbnails into each slot and
/// optional cut marks, then writes the result as a new PDF.
enum PDFNUpRenderer {
    static func render(document: PDFDocument, model: PDFNUpModel) -> PDFDocument? {
        let preview = model.preview
        guard preview.sheetCount > 0 else { return nil }
        let result = PDFDocument()
        let sheetSize = preview.sheetSize
        let sheetWidth = CGFloat(sheetSize.x)
        let sheetHeight = CGFloat(sheetSize.y)
        for sheet in preview.sheets {
            let image = NSImage(size: NSSize(width: sheetWidth, height: sheetHeight))
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight).fill()
            for slot in sheet.slots {
                guard let pageIndex = slot.pageIndex, let page = document.page(at: pageIndex) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                guard bounds.width > 0, bounds.height > 0 else { continue }
                let thumb = page.thumbnail(of: bounds.size, for: .mediaBox)
                // Model coordinates are top-left; AppKit drawing is bottom-left.
                let drawRect = NSRect(
                    x: CGFloat(slot.rect.x),
                    y: sheetHeight - CGFloat(slot.rect.maxY),
                    width: CGFloat(slot.rect.width),
                    height: CGFloat(slot.rect.height)
                )
                let scale = min(drawRect.width / bounds.width, drawRect.height / bounds.height)
                let fitted = NSSize(width: bounds.width * scale, height: bounds.height * scale)
                let target = NSRect(
                    x: drawRect.midX - fitted.width / 2,
                    y: drawRect.midY - fitted.height / 2,
                    width: fitted.width,
                    height: fitted.height
                )
                thumb.draw(in: target)
            }
            if preview.cutMarks {
                NSColor.black.withAlphaComponent(0.55).setStroke()
                for line in sheet.cutLines {
                    let path = NSBezierPath()
                    path.lineWidth = 0.5
                    path.move(to: NSPoint(x: CGFloat(line.start.x), y: sheetHeight - CGFloat(line.start.y)))
                    path.line(to: NSPoint(x: CGFloat(line.end.x), y: sheetHeight - CGFloat(line.end.y)))
                    path.stroke()
                }
            }
            image.unlockFocus()
            guard let pdfPage = PDFPage(image: image) else { return nil }
            result.insert(pdfPage, at: result.pageCount)
        }
        return result
    }
}
