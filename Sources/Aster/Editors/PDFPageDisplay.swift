import AppKit
import PDFKit
import AsterCore

extension PDFPage {
    /// Size of the page as displayed after its `/Rotate` value is applied.
    var asterDisplaySize: NSSize {
        let bounds = bounds(for: .mediaBox)
        let size = PDFPageGeometry.displaySize(
            mediaBox: EditorPoint(x: Double(bounds.width), y: Double(bounds.height)),
            rotation: rotation
        )
        return NSSize(width: CGFloat(size.x), height: CGFloat(size.y))
    }

    /// Thumbnail rendered at the page's displayed size so rotation is already
    /// applied and the image matches `asterDisplaySize`.
    func asterDisplayThumbnail() -> NSImage {
        thumbnail(of: asterDisplaySize, for: .mediaBox)
    }
}
