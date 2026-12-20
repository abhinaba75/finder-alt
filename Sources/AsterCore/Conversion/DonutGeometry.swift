import Foundation

/// A point in a pure 2D coordinate space. AsterCore uses it for pointer paths,
/// donut hit testing and screen placement so the math stays testable.
public struct ConversionPoint: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = ConversionPoint(x: 0, y: 0)

    public func distance(to other: ConversionPoint) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

public struct ConversionSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// A rectangle in AppKit global screen coordinates (origin bottom-left).
public struct ConversionRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func contains(_ point: ConversionPoint, tolerance: Double = 0.0001) -> Bool {
        point.x >= minX - tolerance && point.x <= maxX + tolerance
            && point.y >= minY - tolerance && point.y <= maxY + tolerance
    }

    public func contains(_ rect: ConversionRect, tolerance: Double = 0.01) -> Bool {
        rect.minX >= minX - tolerance && rect.maxX <= maxX + tolerance
            && rect.minY >= minY - tolerance && rect.maxY <= maxY + tolerance
    }
}

/// One selectable format inside a donut group sub-ring.
public struct DonutSubSlot: Equatable, Hashable, Sendable, Identifiable {
    /// Format id from `FileFormatCatalogue`.
    public let id: String
    public let title: String
    public let formatID: String
    /// SF Symbol shown with the label.
    public let icon: String

    public init(id: String, title: String, formatID: String, icon: String = DonutProfileSymbols.defaultSymbol) {
        self.id = id
        self.title = title
        self.formatID = formatID
        self.icon = icon
    }
}

/// One top-level donut slice. A group slice has members that open in the
/// sub-ring; a plain slice has no members.
public struct DonutSlot: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public var members: [DonutSubSlot]
    /// SF Symbol shown with the label.
    public let icon: String

    public var isGroup: Bool { !members.isEmpty }
    public var formatID: String? { isGroup ? nil : id }

    public init(id: String, title: String, members: [DonutSubSlot] = [], icon: String = DonutProfileSymbols.defaultSymbol) {
        self.id = id
        self.title = title
        self.members = members
        self.icon = icon
    }
}

/// A committed donut choice: a top-level slice, plus a member when it came
/// from a group sub-ring.
public struct DonutSelection: Equatable, Hashable, Sendable {
    public let slotIndex: Int
    public let memberIndex: Int?

    public init(slotIndex: Int, memberIndex: Int? = nil) {
        self.slotIndex = slotIndex
        self.memberIndex = memberIndex
    }
}

/// Result of hit testing a point against the donut.
public enum DonutHit: Equatable, Sendable {
    case hub
    case outside
    case slice(index: Int)
    case groupHeader(index: Int)
    case subSlice(groupIndex: Int, memberIndex: Int)
}

/// Frame and ring center chosen for the donut panel.
public struct DonutPlacement: Equatable, Sendable {
    public let frame: ConversionRect
    public let center: ConversionPoint
    public let scale: Double
}

/// Ring math for the donut: radius bands, angles, hit testing, sub-ring
/// members and screen placement. Angles are in degrees, 0 at 12 o'clock,
/// clockwise. Points and frames are in AppKit screen coordinates unless the
/// caller passes panel coordinates.
public struct DonutGeometry: Equatable, Sendable {
    public var outerRadius: Double
    public var holeRatio: Double
    public var maxSlices: Int
    public var subRingDepth: Double
    public var subRingGap: Double
    public var strokePadding: Double
    public var maxGroupMembers: Int
    public var groupSpread: Double
    /// Mirrors slice order and hit testing for right-to-left languages.
    public var isRightToLeft: Bool

    public init(
        outerRadius: Double = 150,
        holeRatio: Double = 0.42,
        maxSlices: Int = 12,
        subRingDepth: Double = 46,
        subRingGap: Double = 6,
        strokePadding: Double = 4,
        maxGroupMembers: Int = 6,
        groupSpread: Double = 1.0,
        isRightToLeft: Bool = false
    ) {
        self.outerRadius = outerRadius
        self.holeRatio = holeRatio
        self.maxSlices = maxSlices
        self.subRingDepth = subRingDepth
        self.subRingGap = subRingGap
        self.strokePadding = strokePadding
        self.maxGroupMembers = maxGroupMembers
        self.groupSpread = groupSpread
        self.isRightToLeft = isRightToLeft
    }

    public var innerRadius: Double { outerRadius * holeRatio }
    public var subRingOuterRadius: Double { outerRadius + subRingGap + subRingDepth }

    /// Side length of the square panel. A face with groups reserves the
    /// sub-ring depth so the panel does not resize on hover.
    public func panelSize(hasGroups: Bool) -> ConversionSize {
        let radius = hasGroups ? subRingOuterRadius : outerRadius
        let side = 2 * (radius + strokePadding)
        return ConversionSize(width: side, height: side)
    }

    /// Scales every radius for small visible frames.
    public func scaled(by scale: Double) -> DonutGeometry {
        guard scale != 1 else { return self }
        var copy = self
        copy.outerRadius *= scale
        copy.subRingDepth *= scale
        copy.subRingGap *= scale
        copy.strokePadding *= scale
        return copy
    }

    public struct SliceAngles: Equatable, Sendable {
        public let index: Int
        public let center: Double
        public let start: Double
        public let end: Double
    }

    /// Maps a logical angle to the display angle. Right-to-left mirrors the
    /// ring around 12 o'clock.
    public func displayAngle(_ logical: Double) -> Double {
        var normalized = logical.truncatingRemainder(dividingBy: 360)
        if normalized < 0 { normalized += 360 }
        guard isRightToLeft else { return normalized }
        let mirrored = 360 - normalized
        return mirrored >= 360 ? 0 : mirrored
    }

    /// Maps a display angle back to a logical angle.
    public func logicalAngle(_ display: Double) -> Double {
        displayAngle(display)
    }

    /// Equal slices clockwise from 12 o'clock, or counter-clockwise in a
    /// right-to-left layout. Slice 0 is centered on the top.
    public func sliceAngles(count: Int) -> [SliceAngles] {
        guard count > 0 else { return [] }
        let span = 360.0 / Double(count)
        return (0..<count).map { index in
            let logicalCenter = Double(index) * span
            let center = displayAngle(logicalCenter)
            return SliceAngles(index: index, center: center, start: center - span / 2, end: center + span / 2)
        }
    }

    /// Angle of a point around a center, 0 at 12 o'clock, clockwise [0, 360).
    public func angle(of point: ConversionPoint, center: ConversionPoint) -> Double {
        let dx = point.x - center.x
        let dy = point.y - center.y
        var degrees = atan2(dx, dy) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        if degrees >= 360 { degrees -= 360 }
        return degrees
    }

    public func radius(of point: ConversionPoint, center: ConversionPoint) -> Double {
        hypot(point.x - center.x, point.y - center.y)
    }

    /// Top-level slice index for an angle.
    public func slotIndex(forAngle angle: Double, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let span = 360.0 / Double(count)
        let logical = logicalAngle(angle)
        let shifted = logical + span / 2
        let index = Int(floor(shifted / span)) % count
        return index
    }

    /// Angles of the members of a group around the group's slice center.
    public func memberAngles(groupIndex: Int, slotCount: Int, memberCount: Int) -> [SliceAngles]? {
        guard slotCount > 0, memberCount > 0, groupIndex >= 0, groupIndex < slotCount else { return nil }
        let sliceSpan = 360.0 / Double(slotCount)
        let groupCenter = displayAngle(Double(groupIndex) * sliceSpan)
        let totalSpan = min(360.0, sliceSpan * max(0.1, groupSpread))
        let memberSpan = totalSpan / Double(memberCount)
        return (0..<memberCount).map { index in
            let center = groupCenter - totalSpan / 2 + (Double(index) + 0.5) * memberSpan
            return SliceAngles(index: index, center: center, start: center - memberSpan / 2, end: center + memberSpan / 2)
        }
    }

    /// Hit tests a point. The centre hole is `.hub`. The ring band maps to a
    /// slice or group header. The sub-ring band maps to a member only when
    /// that group is open. Everything else is `.outside`.
    public func hitTest(
        point: ConversionPoint,
        center: ConversionPoint,
        slots: [DonutSlot],
        openGroupIndex: Int? = nil
    ) -> DonutHit {
        let usable = Array(slots.prefix(maxSlices))
        guard !usable.isEmpty else { return .outside }
        let distance = radius(of: point, center: center)
        let degrees = angle(of: point, center: center)
        if distance < innerRadius { return .hub }
        if distance <= outerRadius {
            guard let index = slotIndex(forAngle: degrees, count: usable.count) else { return .outside }
            return usable[index].isGroup ? .groupHeader(index: index) : .slice(index: index)
        }
        guard usable.contains(where: \.isGroup), distance <= subRingOuterRadius else { return .outside }
        if distance < outerRadius + subRingGap { return .outside }
        guard let open = openGroupIndex, usable.indices.contains(open), usable[open].isGroup else { return .outside }
        let members = usable[open].members
        guard let angles = memberAngles(groupIndex: open, slotCount: usable.count, memberCount: members.count) else {
            return .outside
        }
        for entry in angles {
            let halfSpan = (entry.end - entry.start) / 2
            if angularDistance(degrees, entry.center) <= halfSpan {
                return .subSlice(groupIndex: open, memberIndex: entry.index)
            }
        }
        return .outside
    }

    /// Shortest distance between two angles in degrees.
    public func angularDistance(_ first: Double, _ second: Double) -> Double {
        var delta = abs(first - second).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta = 360 - delta }
        return delta
    }

    // MARK: Placement

    /// Index of the screen that contains the cursor.
    public static func screenIndex(containing point: ConversionPoint, in screens: [ConversionRect]) -> Int? {
        screens.firstIndex { $0.contains(point) }
    }

    /// Places the panel around the cursor inside the visible frame. Returns
    /// nil when the panel would have to shrink below 0.6× to fit.
    public func place(cursor: ConversionPoint, panelSize: ConversionSize, visibleFrame: ConversionRect) -> DonutPlacement? {
        guard panelSize.width > 0, panelSize.height > 0,
              visibleFrame.width > 0, visibleFrame.height > 0 else { return nil }
        let fit = min(visibleFrame.width / panelSize.width, visibleFrame.height / panelSize.height)
        let scale = min(1, fit)
        guard scale >= 0.6 - 0.0001 else { return nil }
        let width = panelSize.width * scale
        let height = panelSize.height * scale
        guard width <= visibleFrame.width + 0.001, height <= visibleFrame.height + 0.001 else { return nil }
        let maxOriginX = max(visibleFrame.minX, visibleFrame.maxX - width)
        let maxOriginY = max(visibleFrame.minY, visibleFrame.maxY - height)
        let originX = min(max(cursor.x - width / 2, visibleFrame.minX), maxOriginX)
        let originY = min(max(cursor.y - height / 2, visibleFrame.minY), maxOriginY)
        let frame = ConversionRect(x: originX, y: originY, width: width, height: height)
        let center = ConversionPoint(x: originX + width / 2, y: originY + height / 2)
        return DonutPlacement(frame: frame, center: center, scale: scale)
    }
}

/// Builds donut slots from a conversion menu plan. Image targets form an
/// "Images" group, text targets form a "Text" group, and other targets stay
/// single slices. A face has at most 12 top-level slots.
public enum DonutBuilder {
    public static let maxSlots = DonutGeometry().maxSlices
    public static let maxGroupMembers = DonutGeometry().maxGroupMembers

    private static func group(for category: FileCategory) -> (id: String, title: String)? {
        switch category {
        case .image: return ("group.images", "Images")
        case .code: return ("group.text", "Text")
        default: return nil
        }
    }

    public static func slots(for plan: ConversionMenuPlan, groupsEnabled: Bool = true) -> [DonutSlot] {
        var result: [DonutSlot] = []
        var groupIndexByID: [String: Int] = [:]
        for target in plan.targets {
            guard let format = FileFormatCatalogue.format(forID: target.formatID) else { continue }
            if let presetID = target.presetID {
                guard result.count < maxSlots else { continue }
                result.append(DonutSlot(id: "preset:\(presetID)", title: target.title, icon: "arrow.triangle.2.circlepath"))
                continue
            }
            let label = ConversionSupport.shortLabel(forFormatID: format.id)
            let icon = DonutProfileSymbols.symbol(forFormatID: format.id)
            if let group = groupsEnabled ? group(for: format.category) : nil {
                if let index = groupIndexByID[group.id] {
                    var existing = result[index]
                    guard existing.members.count < maxGroupMembers else { continue }
                    existing.members.append(DonutSubSlot(id: format.id, title: label, formatID: format.id, icon: icon))
                    result[index] = existing
                } else {
                    guard result.count < maxSlots else { continue }
                    groupIndexByID[group.id] = result.count
                    result.append(DonutSlot(id: group.id, title: group.title, members: [
                        DonutSubSlot(id: format.id, title: label, formatID: format.id, icon: icon)
                    ], icon: "folder"))
                }
            } else {
                guard result.count < maxSlots else { continue }
                result.append(DonutSlot(id: format.id, title: label, icon: icon))
            }
        }
        return result
    }

    /// Builds slots from a profile and the selection's plan. Formats not in
    /// the profile, or not valid for the selection, are omitted. Presets from
    /// the plan follow the profile slots. When groups are off, group members
    /// become single slots in profile order.
    public static func profileSlots(
        for plan: ConversionMenuPlan,
        profile: DonutProfile,
        groupsEnabled: Bool = true
    ) -> [DonutSlot] {
        guard profile.isValid else { return slots(for: plan, groupsEnabled: groupsEnabled) }
        var targetByFormat: [String: ConversionTargetOption] = [:]
        var presetTargets: [ConversionTargetOption] = []
        for target in plan.targets {
            if target.presetID != nil {
                presetTargets.append(target)
            } else if targetByFormat[target.formatID] == nil {
                targetByFormat[target.formatID] = target
            }
        }
        var result: [DonutSlot] = []
        var used: Set<String> = []
        for slot in profile.slots {
            guard result.count < maxSlots else { break }
            if slot.isGroup {
                if groupsEnabled {
                    var members: [DonutSubSlot] = []
                    for member in slot.members {
                        guard targetByFormat[member.formatID] != nil, !used.contains(member.formatID) else { continue }
                        members.append(DonutSubSlot(
                            id: member.formatID,
                            title: member.displayLabel,
                            formatID: member.formatID,
                            icon: member.icon
                        ))
                        used.insert(member.formatID)
                    }
                    if !members.isEmpty {
                        let title = slot.label.trimmingCharacters(in: .whitespacesAndNewlines)
                        result.append(DonutSlot(
                            id: slot.id,
                            title: title.isEmpty ? "Group" : title,
                            members: members,
                            icon: slot.icon
                        ))
                    }
                } else {
                    for member in slot.members {
                        guard result.count < maxSlots else { break }
                        guard targetByFormat[member.formatID] != nil, !used.contains(member.formatID) else { continue }
                        result.append(DonutSlot(
                            id: member.formatID,
                            title: member.displayLabel,
                            icon: member.icon
                        ))
                        used.insert(member.formatID)
                    }
                }
            } else if let formatID = slot.formatID {
                guard result.count < maxSlots else { break }
                guard targetByFormat[formatID] != nil, !used.contains(formatID) else { continue }
                result.append(DonutSlot(id: formatID, title: slot.displayLabel, icon: slot.icon))
                used.insert(formatID)
            }
        }
        for target in presetTargets {
            guard result.count < maxSlots else { break }
            let id = target.presetID ?? target.formatID
            guard !used.contains("preset:\(id)") else { continue }
            result.append(DonutSlot(id: "preset:\(id)", title: target.title, icon: "arrow.triangle.2.circlepath"))
            used.insert("preset:\(id)")
        }
        return result
    }

    /// Builds preview slots for the editor. It shows every configured slot in
    /// profile order, even when a format is not valid for a real selection.
    public static func previewSlots(
        for profile: DonutProfile,
        groupsEnabled: Bool = true
    ) -> [DonutSlot] {
        var result: [DonutSlot] = []
        var used: Set<String> = []
        for slot in profile.slots {
            guard result.count < maxSlots else { break }
            if slot.isGroup {
                let members = slot.members.compactMap { member -> DonutSubSlot? in
                    guard DonutProfile.knownFormatIDs.contains(member.formatID), !used.contains(member.formatID) else { return nil }
                    used.insert(member.formatID)
                    return DonutSubSlot(
                        id: member.formatID,
                        title: member.displayLabel,
                        formatID: member.formatID,
                        icon: DonutProfileSymbols.isAllowed(member.icon) ? member.icon : DonutProfileSymbols.symbol(forFormatID: member.formatID)
                    )
                }
                let usableMembers = Array(members.prefix(maxGroupMembers))
                if groupsEnabled, !usableMembers.isEmpty {
                    let title = slot.label.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.append(DonutSlot(
                        id: slot.id,
                        title: title.isEmpty ? "Group" : title,
                        members: usableMembers,
                        icon: DonutProfileSymbols.isAllowed(slot.icon) ? slot.icon : "folder"
                    ))
                } else if !groupsEnabled {
                    for member in usableMembers {
                        guard result.count < maxSlots else { break }
                        result.append(DonutSlot(id: member.formatID, title: member.title, icon: member.icon))
                    }
                }
            } else if let formatID = slot.formatID {
                guard DonutProfile.knownFormatIDs.contains(formatID), !used.contains(formatID) else { continue }
                used.insert(formatID)
                result.append(DonutSlot(
                    id: formatID,
                    title: slot.displayLabel,
                    icon: DonutProfileSymbols.isAllowed(slot.icon) ? slot.icon : DonutProfileSymbols.symbol(forFormatID: formatID)
                ))
            }
        }
        return Array(result.prefix(maxSlots))
    }

    /// Resolves a selection to the format id it commits.
    public static func formatID(for selection: DonutSelection, in slots: [DonutSlot]) -> String? {
        let usable = Array(slots.prefix(maxSlots))
        guard usable.indices.contains(selection.slotIndex) else { return nil }
        let slot = usable[selection.slotIndex]
        if slot.isGroup {
            guard let memberIndex = selection.memberIndex, slot.members.indices.contains(memberIndex) else {
                return nil
            }
            return slot.members[memberIndex].formatID
        }
        guard selection.memberIndex == nil else { return nil }
        return slot.formatID
    }
}
