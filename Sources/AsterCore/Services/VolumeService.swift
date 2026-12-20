import Foundation

/// A storage volume currently mounted by macOS (or the current platform).
public struct VolumeItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isRemovable: Bool
    public let isEjectable: Bool
    public let isLocal: Bool
    public let isReadOnly: Bool
    public let totalCapacity: Int64?
    public let availableCapacity: Int64?

    public var id: String { url.standardizedFileURL.path }

    public init(
        url: URL,
        name: String,
        isRemovable: Bool = false,
        isEjectable: Bool = false,
        isLocal: Bool = true,
        isReadOnly: Bool = false,
        totalCapacity: Int64? = nil,
        availableCapacity: Int64? = nil
    ) {
        self.url = url
        self.name = name
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isLocal = isLocal
        self.isReadOnly = isReadOnly
        self.totalCapacity = totalCapacity
        self.availableCapacity = availableCapacity
    }
}

public enum VolumeService {
    private static let keys: [URLResourceKey] = [
        .volumeNameKey,
        .volumeIsRemovableKey,
        .volumeIsEjectableKey,
        .volumeIsLocalKey,
        .volumeIsReadOnlyKey,
        .volumeTotalCapacityKey,
        .volumeAvailableCapacityKey
    ]

    /// Decides which mounted volumes belong in the sidebar. The root disk is
    /// always included; internal `/System` mounts are hidden implementation
    /// details; every ejectable, removable or remote volume is included even
    /// when it is mounted outside `/Volumes`.
    public static func includes(
        volumePath: String,
        isEjectable: Bool,
        isRemovable: Bool,
        isLocal: Bool
    ) -> Bool {
        if volumePath == "/" { return true }
        if volumePath.hasPrefix("/System/") { return false }
        return isEjectable || isRemovable || !isLocal
    }

    /// Lists mounted volumes, including the root volume. Ejectable and remote
    /// volumes are sorted first, then by display name.
    public static func mountedVolumes() -> [VolumeItem] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: []
        ) ?? []

        var seen = Set<String>()
        var volumes: [VolumeItem] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { continue }
            let values = try? standardized.resourceValues(forKeys: Set(keys))
            let rawName = values?.volumeName ?? standardized.lastPathComponent
            let name = rawName.isEmpty ? standardized.path : rawName
            let isRemovable = values?.volumeIsRemovable ?? false
            let isEjectable = values?.volumeIsEjectable ?? false
            let isLocal = values?.volumeIsLocal ?? true
            guard VolumeService.includes(
                volumePath: standardized.path,
                isEjectable: isEjectable,
                isRemovable: isRemovable,
                isLocal: isLocal
            ) else { continue }
            volumes.append(
                VolumeItem(
                    url: standardized,
                    name: name,
                    isRemovable: isRemovable,
                    isEjectable: isEjectable,
                    isLocal: isLocal,
                    isReadOnly: values?.volumeIsReadOnly ?? false,
                    totalCapacity: values?.volumeTotalCapacity.map(Int64.init),
                    availableCapacity: values?.volumeAvailableCapacity.map(Int64.init)
                )
            )
        }

        return volumes.sorted { lhs, rhs in
            let leftRank = lhs.isEjectable || !lhs.isLocal ? 0 : 1
            let rightRank = rhs.isEjectable || !rhs.isLocal ? 0 : 1
            if leftRank != rightRank { return leftRank < rightRank }
            let byName = lhs.name.localizedStandardCompare(rhs.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return lhs.url.path < rhs.url.path
        }
    }
}
