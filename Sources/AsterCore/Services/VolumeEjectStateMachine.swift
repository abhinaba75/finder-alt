import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Tracks eject requests per mounted volume. The model keeps a volume in the
/// mounted list until the system reports it unmounted; this state machine only
/// tracks in-flight work and the last clear error message for each volume.
public struct VolumeEjectStateMachine: Equatable, Sendable {
    public private(set) var ejectingIDs: Set<String> = []
    public private(set) var failures: [String: String] = [:]

    public init() {}

    public func isEjecting(_ volumeID: String) -> Bool {
        ejectingIDs.contains(volumeID)
    }

    public func failureMessage(for volumeID: String) -> String? {
        failures[volumeID]
    }

    /// Starts an eject request. Returns false when the volume is already
    /// ejecting or the identifier is empty.
    @discardableResult
    public mutating func begin(_ volumeID: String) -> Bool {
        guard !volumeID.isEmpty, !ejectingIDs.contains(volumeID) else { return false }
        ejectingIDs.insert(volumeID)
        failures[volumeID] = nil
        return true
    }

    public mutating func finish(_ volumeID: String) {
        ejectingIDs.remove(volumeID)
        failures[volumeID] = nil
    }

    @discardableResult
    public mutating func fail(_ volumeID: String, error: Error?) -> String {
        ejectingIDs.remove(volumeID)
        let message = Self.message(for: error)
        failures[volumeID] = message
        return message
    }

    public static func message(for error: Error?) -> String {
        guard let error else { return "Could not eject the disk." }
        let nsError = error as NSError
        if isDiskInUse(nsError) {
            return "Could not eject: the disk is in use."
        }
        let lower = nsError.localizedDescription.lowercased()
        if lower.contains("permission") || lower.contains("not permitted") ||
            nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
            return "Could not eject: you do not have permission."
        }
        return "Could not eject: \(nsError.localizedDescription)"
    }

    private static func isDiskInUse(_ error: NSError) -> Bool {
        let lower = error.localizedDescription.lowercased()
        if lower.contains("in use") || lower.contains("busy") {
            return true
        }
        if error.code == Int(EBUSY) {
            return true
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            let underlyingLower = underlying.localizedDescription.lowercased()
            if underlyingLower.contains("in use") || underlyingLower.contains("busy") || underlying.code == Int(EBUSY) {
                return true
            }
        }
        return false
    }
}
