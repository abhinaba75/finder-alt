import SwiftUI
import AppKit
import PDFKit
import AsterCore

/// PDF page editor panel: per-page previews with reorder, delete, rotate,
/// crop and extract actions. Saves a new PDF and keeps the original.
@MainActor
struct PDFPageEditorView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: PDFPageEditModel
    @State private var document: PDFDocument?
    @State private var thumbnails: [Int: NSImage] = [:]
    @State private var selectedIndex: Int = 0
    @State private var status: String?

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let doc = PDFDocument(url: url)
        _document = State(initialValue: doc)
        _model = State(initialValue: PDFPageEditModel(sourceURL: url, pageCount: doc?.pageCount ?? 1))
    }

    private var readiness: EditorReadiness {
        PDFPageEditModel.readiness(settings: center.settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Undo") { undo() }
                    .disabled(!model.canUndo)
                Button("Reset Pages") { model.reset(); selectedIndex = 0 }
                    .disabled(!model.canUndo)
            }
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                List {
                    ForEach(Array(model.previews.enumerated()), id: \.element.originalIndex) { index, preview in
                        HStack(spacing: 10) {
                            if let image = thumbnails[preview.originalIndex] {
                                Image(nsImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 42, height: 56)
                                    .background(Color(nsColor: .controlBackgroundColor))
                                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(0.3)))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preview.label)
                                    .font(.callout)
                                    .lineLimit(1)
                                if preview.crop != .unit {
                                    Text(cropSummary(preview.crop))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selectedIndex = index }
                    }
                }
                .listStyle(.bordered)
                .accessibilityLabel("PDF pages")

                VStack(alignment: .leading, spacing: 10) {
                    if model.pages.indices.contains(selectedIndex) {
                        let item = model.pages[selectedIndex]
                        EditorPreviewFrame(title: "Page \(selectedIndex + 1) Preview") {
                            if let image = thumbnails[item.originalIndex] {
                                ZStack {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                    GeometryReader { proxy in
                                        let crop = item.crop
                                        Rectangle()
                                            .stroke(Color.accentColor, lineWidth: 2)
                                            .background(Color.accentColor.opacity(0.08))
                                            .frame(width: proxy.size.width * CGFloat(crop.width), height: proxy.size.height * CGFloat(crop.height))
                                            .position(
                                                x: proxy.size.width * CGFloat(crop.minX + crop.width / 2),
                                                y: proxy.size.height * CGFloat(crop.minY + crop.height / 2)
                                            )
                                    }
                                }
                                .padding(6)
                            } else {
                                Text("No preview for this page.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 240)

                        HStack(spacing: 6) {
                            Button("Move Up") { moveSelection(by: -1) }
                                .disabled(selectedIndex <= 0)
                            Button("Move Down") { moveSelection(by: 1) }
                                .disabled(selectedIndex >= model.pages.count - 1)
                            Button("Rotate 90°") {
                                model.rotatePage(at: selectedIndex)
                            }
                            Button("Delete") {
                                if model.deletePage(at: selectedIndex) {
                                    selectedIndex = min(selectedIndex, max(0, model.pages.count - 1))
                                }
                            }
                            .disabled(model.deleteDisabledReason != nil)
                            .help(model.deleteDisabledReason ?? "Remove this page from the output")
                        }
                        .controlSize(.small)

                        GroupBox("Crop Page") {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Toggle("Selected page for extract", isOn: Binding(
                                        get: { model.selectedForExtract.contains(item.originalIndex) },
                                        set: { _ in _ = model.toggleExtractSelection(item.originalIndex) }
                                    ))
                                    Spacer()
                                    Button("Apply to All") { model.cropAll(item.crop) }
                                        .controlSize(.small)
                                    Button("Full") {
                                        _ = model.setPageCrop(at: selectedIndex, crop: .unit)
                                    }
                                    .controlSize(.small)
                                }
                                cropSlider(title: "Left", value: item.crop.minX, range: 0...0.8) { value in
                                    _ = model.setPageCrop(at: selectedIndex, crop: EditorRect(x: value, y: item.crop.y, width: min(item.crop.width, 1 - value), height: item.crop.height))
                                }
                                cropSlider(title: "Top", value: item.crop.minY, range: 0...0.8) { value in
                                    _ = model.setPageCrop(at: selectedIndex, crop: EditorRect(x: item.crop.x, y: value, width: item.crop.width, height: min(item.crop.height, 1 - value)))
                                }
                                cropSlider(title: "Width", value: item.crop.width, range: 0.05...1) { value in
                                    _ = model.setPageCrop(at: selectedIndex, crop: EditorRect(x: item.crop.x, y: item.crop.y, width: value, height: item.crop.height))
                                }
                                cropSlider(title: "Height", value: item.crop.height, range: 0.05...1) { value in
                                    _ = model.setPageCrop(at: selectedIndex, crop: EditorRect(x: item.crop.x, y: item.crop.y, width: item.crop.width, height: value))
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } else {
                        Text("Select a page to edit.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 300)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Extract Selected…") { save(items: model.extractedItems, output: model.extractOutputURL) }
                    .disabled(readiness.reason != nil || model.extractDisabledReason != nil)
                    .help(readiness.reason ?? model.extractDisabledReason ?? "Write the selected pages to a new PDF")
                Button("Save Edited PDF…") { save(items: model.pages, output: model.outputURL) }
                    .disabled(readiness.reason != nil || !model.originalUntouched)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 740, minHeight: 560)
        .onAppear { loadThumbnails() }
    }

    private func cropSummary(_ crop: EditorRect) -> String {
        "Crop \(Int(crop.width * 100))% × \(Int(crop.height * 100))%"
    }

    private func cropSlider(title: String, value: Double, range: ClosedRange<Double>, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
                .frame(width: 48, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: range)
            Text(String(format: "%.2f", value))
                .font(.caption)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func undo() {
        model.undo()
        selectedIndex = min(selectedIndex, max(0, model.pages.count - 1))
    }

    private func moveSelection(by delta: Int) {
        let destination = selectedIndex + delta
        guard model.movePage(from: selectedIndex, to: destination) else { return }
        selectedIndex = destination
    }

    private func loadThumbnails() {
        if document == nil { document = PDFDocument(url: url) }
        guard let document else { return }
        var loaded: [Int: NSImage] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            loaded[index] = page.thumbnail(of: bounds.size, for: .mediaBox)
        }
        thumbnails = loaded
    }

    private func save(items: [PDFPageEditItem], output proposed: URL) {
        guard readiness.reason == nil, !items.isEmpty else {
            status = readiness.reason ?? "Select at least one page."
            return
        }
        guard let source = document ?? PDFDocument(url: url),
              let rendered = PDFPageEditorRenderer.render(document: source, items: items) else {
            status = "Could not build the PDF."
            return
        }
        let output = EditorOutputNaming.availableURL(proposed) {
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
        status = "Saved \(output.lastPathComponent) with \(items.count) pages. The original is unchanged."
    }
}

/// Renders edited pages into a new PDF using image page snapshots so crop and
/// rotation are truly applied without changing the source document.
enum PDFPageEditorRenderer {
    static func render(document: PDFDocument, items: [PDFPageEditItem]) -> PDFDocument? {
        let result = PDFDocument()
        for item in items {
            guard let sourcePage = document.page(at: item.originalIndex) else { return nil }
            let bounds = sourcePage.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let thumbnail = sourcePage.thumbnail(of: bounds.size, for: .mediaBox)
            guard let image = renderedImage(from: thumbnail, item: item, baseSize: bounds.size) else { return nil }
            guard let pdfPage = PDFPage(image: image) else { return nil }
            result.insert(pdfPage, at: result.pageCount)
        }
        return result
    }

    private static func renderedImage(from thumbnail: NSImage, item: PDFPageEditItem, baseSize: NSSize) -> NSImage? {
        let crop = item.crop.clampedUnit(minimum: 0.05)
        let sourceRect = NSRect(
            x: CGFloat(crop.x) * baseSize.width,
            y: CGFloat(1 - crop.maxY) * baseSize.height,
            width: max(1, CGFloat(crop.width) * baseSize.width),
            height: max(1, CGFloat(crop.height) * baseSize.height)
        )
        let cropped = NSImage(size: sourceRect.size)
        cropped.lockFocus()
        thumbnail.draw(in: NSRect(origin: .zero, size: sourceRect.size), from: sourceRect, operation: .copy, fraction: 1)
        cropped.unlockFocus()
        let degrees = ((item.rotation % 360) + 360) % 360
        if degrees == 0 { return cropped }
        let rotatedSize = (degrees == 90 || degrees == 270)
            ? NSSize(width: sourceRect.size.height, height: sourceRect.size.width)
            : sourceRect.size
        let rotated = NSImage(size: rotatedSize)
        rotated.lockFocus()
        let transform = NSAffineTransform()
        transform.translateX(by: rotatedSize.width / 2, yBy: rotatedSize.height / 2)
        transform.rotate(byDegrees: -CGFloat(degrees))
        transform.translateX(by: -sourceRect.size.width / 2, yBy: -sourceRect.size.height / 2)
        transform.concat()
        cropped.draw(in: NSRect(origin: .zero, size: sourceRect.size))
        rotated.unlockFocus()
        return rotated
    }
}
