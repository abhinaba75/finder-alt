import Foundation

/// Geometry helpers for PDF pages shared by the editor renderers.
public enum PDFPageGeometry {
    /// Size of a page as displayed after its `/Rotate` value is applied.
    /// Quarter turns swap the media box width and height.
    public static func displaySize(mediaBox: EditorPoint, rotation: Int) -> EditorPoint {
        let normalized = ((rotation % 360) + 360) % 360
        if normalized == 90 || normalized == 270 {
            return EditorPoint(x: mediaBox.y, y: mediaBox.x)
        }
        return mediaBox
    }
}
