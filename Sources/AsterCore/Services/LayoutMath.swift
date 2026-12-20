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

/// Responsive measurements for the gallery view.
public struct GalleryLayout: Equatable, Sendable {
    public let showsMetadata: Bool
    public let metadataWidth: Double
    public let filmstripHeight: Double
}

/// Result of fitting breadcrumb segments into the available width.
public struct BreadcrumbPlan: Equatable, Sendable {
    public let visibleStartIndex: Int
    public let showsEllipsis: Bool
    public let lastWidth: Double
}

/// Pure layout calculations shared by the AppKit views and unit tests.
/// All values are in points.
public enum LayoutMath {
    /// Collapses the sidebar toward a compact width when the window is narrow
    /// while preserving the user's preferred width for larger windows. The
    /// returned width never leaves less than `browserMinimum` for the browser.
    public static func sidebarWidth(
        windowWidth: Double,
        preferred: Double,
        minimum: Double = 140,
        maximum: Double = 320,
        browserMinimum: Double = 200
    ) -> Double {
        let clampedPreferred = min(maximum, max(minimum, preferred))
        let compactPreferred = windowWidth < 720 ? min(clampedPreferred, 180) : clampedPreferred
        let roomForSidebar = max(minimum, windowWidth - browserMinimum - 1)
        return max(minimum, min(maximum, min(compactPreferred, roomForSidebar)))
    }

    /// Width for the preview pane, or nil when the browser is too narrow.
    /// Two file panes always keep at least `minimumPaneWidth` each.
    public static func previewWidth(
        browserWidth: Double,
        preferred: Double,
        minimumPaneWidth: Double = 80,
        minimumPreviewWidth: Double = 200,
        maximumPreviewWidth: Double = 400
    ) -> Double? {
        guard browserWidth >= 600 else { return nil }
        let dividers = 2.0
        let available = browserWidth - 2 * minimumPaneWidth - dividers
        guard available >= minimumPreviewWidth else { return nil }
        return min(maximumPreviewWidth, max(minimumPreviewWidth, min(preferred, available)))
    }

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

    /// Selects the split or image-only gallery layout and bounds the filmstrip.
    public static func galleryLayout(width: Double, height: Double) -> GalleryLayout {
        let showsMetadata = width >= 250
        let metadataWidth = min(190, max(90, width * 0.38))
        let filmstripHeight: Double
        if height > 0 {
            filmstripHeight = min(120, max(106, height * 0.29))
        } else {
            filmstripHeight = 112
        }
        return GalleryLayout(
            showsMetadata: showsMetadata,
            metadataWidth: metadataWidth,
            filmstripHeight: filmstripHeight
        )
    }

    public static func showsHeaderTitle(paneWidth: Double) -> Bool {
        paneWidth >= 230
    }

    public static func showsSearchScope(paneWidth: Double) -> Bool {
        paneWidth >= 300
    }

    /// Fits breadcrumbs into `availableWidth`. If everything does not fit,
    /// leading segments collapse into an ellipsis and the final segment is
    /// truncated to the remaining width.
    public static func breadcrumbPlan(
        segmentWidths: [Double],
        availableWidth: Double,
        chevronWidth: Double = 8,
        ellipsisWidth: Double = 26,
        spacing: Double = 2
    ) -> BreadcrumbPlan {
        guard !segmentWidths.isEmpty else {
            return BreadcrumbPlan(visibleStartIndex: 0, showsEllipsis: false, lastWidth: 0)
        }
        let count = segmentWidths.count
        let available = max(24, availableWidth)

        func total(indices: [Int], ellipsis: Bool, lastWidth: Double? = nil) -> Double {
            var widths = indices.map { segmentWidths[$0] }
            if let lastWidth, !widths.isEmpty {
                widths[widths.count - 1] = lastWidth
            }
            if ellipsis {
                widths.insert(ellipsisWidth, at: 0)
            }
            guard !widths.isEmpty else { return 0 }
            let itemCount = Double(widths.count)
            let chevrons = max(0, itemCount - 1)
            let views = itemCount + chevrons
            return widths.reduce(0, +) + chevrons * chevronWidth + max(0, views - 1) * spacing
        }

        let all = Array(0..<count)
        if total(indices: all, ellipsis: false) <= available {
            return BreadcrumbPlan(visibleStartIndex: 0, showsEllipsis: false, lastWidth: segmentWidths[count - 1])
        }

        if count == 1 {
            return BreadcrumbPlan(visibleStartIndex: 0, showsEllipsis: false, lastWidth: available)
        }

        for start in 1..<count {
            let suffix = Array(start..<count)
            if total(indices: suffix, ellipsis: true) <= available {
                return BreadcrumbPlan(
                    visibleStartIndex: start,
                    showsEllipsis: true,
                    lastWidth: segmentWidths[count - 1]
                )
            }
        }

        let fixed = ellipsisWidth + chevronWidth + 2 * spacing
        return BreadcrumbPlan(
            visibleStartIndex: count - 1,
            showsEllipsis: true,
            lastWidth: max(24, available - fixed)
        )
    }
}
