import Foundation

/// Column visibility for the list view at a given pane width.
public struct ListColumnVisibility: Equatable, Sendable {
    public let showsDate: Bool
    public let showsSize: Bool
    public let showsKind: Bool
}

/// Size and spacing of one item in the icon/grid view.
public struct IconItemLayout: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let horizontalInset: Double
    public let verticalInset: Double
    public let spacing: Double
}

/// Pure layout calculations shared by the AppKit views and unit tests.
/// All values are in points.
public enum LayoutMath {
    /// Shows only the columns that fit. Name always stays visible and keeps
    /// enough width to stay readable before lower-value columns appear.
    public static func listColumns(availableWidth: Double) -> ListColumnVisibility {
        ListColumnVisibility(
            showsDate: availableWidth >= 380,
            showsSize: availableWidth >= 220,
            showsKind: availableWidth >= 480
        )
    }

    /// Shrinks grid items so they always fit inside the clip view width.
    public static func iconItemLayout(availableWidth: Double, availableHeight: Double) -> IconItemLayout {
        let inset: Double
        if availableWidth < 24 {
            inset = 0.0
        } else if availableWidth < 96 {
            inset = 2.0
        } else if availableWidth < 180 {
            inset = 8.0
        } else {
            inset = 12.0
        }
        // Keep a small slack after the insets so items never touch the clip
        // view edge and the grid keeps an even visual margin.
        let usable = max(1, availableWidth - 2 * inset - 6)
        let width = min(112, usable)
        let spacing = width < 92 ? 6.0 : 10.0
        _ = availableHeight
        return IconItemLayout(width: width, height: 114, horizontalInset: inset, verticalInset: 14, spacing: spacing)
    }

    public static func showsHeaderTitle(paneWidth: Double) -> Bool {
        paneWidth >= 230
    }

    public static func showsSearchScope(paneWidth: Double) -> Bool {
        paneWidth >= 300
    }
}
