import AppKit
import Combine
import Foundation
import AsterCore

extension VolumeItem {
    /// Volumes that the app can eject. The startup disk is never ejectable,
    /// even on systems that report removable media for it.
    var canEject: Bool {
        (isEjectable || isRemovable) && url.standardizedFileURL.path != "/"
    }
}

struct VolumeEjectFailure: Equatable, Sendable {
    let volumeID: String
    let volumeName: String
    let message: String
}

/// Owns the mounted-volume list, eject requests and their UI state. Mounted
/// volumes stay listed until a fresh system listing no longer contains them.
@MainActor
final class VolumeCenter: ObservableObject {
    @Published private(set) var volumes: [VolumeItem] = []
    @Published private(set) var ejectingIDs: Set<String> = []
    @Published private(set) var lastEjectedVolume: VolumeItem?
    @Published private(set) var lastEjectFailure: VolumeEjectFailure?

    private var ejectMachine = VolumeEjectStateMachine()
    private var inFlightVolumes: [String: VolumeItem] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var refreshGeneration = 0

    init() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didMountNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        center.publisher(for: NSWorkspace.didUnmountNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        refresh()
    }

    func refresh() {
        refreshGeneration += 1
        let generation = refreshGeneration
        Task { [weak self] in
            let mounted = await Self.loadMountedVolumes()
            guard let self, self.refreshGeneration == generation else { return }
            self.applyMounted(mounted)
        }
    }

    private static func loadMountedVolumes() async -> [VolumeItem] {
        await Task.detached(priority: .utility) {
            let token = PerformanceProbe.shared.beginPhase("VolumeList", detail: "mounted volumes")
            defer { PerformanceProbe.shared.endPhase(token) }
            return VolumeService.mountedVolumes()
        }.value
    }

    private func applyMounted(_ mounted: [VolumeItem]) {
        volumes = mounted
        let mountedIDs = Set(mounted.map(\.id))
        for id in ejectingIDs where !mountedIDs.contains(id) {
            finalizeEjected(id)
        }
    }

    func volume(id: String) -> VolumeItem? {
        volumes.first(where: { $0.id == id })
    }

    func isEjecting(_ volume: VolumeItem) -> Bool {
        ejectingIDs.contains(volume.id)
    }

    /// Longest mounted ejectable volume whose path contains `url`.
    func ejectableVolume(containing url: URL) -> VolumeItem? {
        let path = url.standardizedFileURL.path
        return volumes
            .filter { volume in
                guard volume.canEject else { return false }
                let root = volume.url.standardizedFileURL.path
                let prefix = root.hasSuffix("/") ? root : root + "/"
                return path == root || path.hasPrefix(prefix)
            }
            .max { $0.url.standardizedFileURL.path.count < $1.url.standardizedFileURL.path.count }
    }

    /// Starts an eject request for a mounted volume. The volume stays in
    /// `volumes` (and `ejectingIDs`) until the system no longer reports it
    /// mounted.
    func eject(_ volume: VolumeItem) {
        let id = volume.id
        guard volume.canEject, volumes.contains(where: { $0.id == id }) else { return }
        guard ejectMachine.begin(id) else { return }
        ejectingIDs.insert(id)
        inFlightVolumes[id] = volume
        lastEjectFailure = nil
        let url = volume.url
        Task { [weak self] in
            let error = await Self.unmountVolume(at: url)
            guard let self else { return }
            if let error {
                if self.volumes.contains(where: { $0.id == id }) {
                    self.recordFailure(volume, error: error)
                } else {
                    self.finalizeEjected(id)
                }
                return
            }
            // The unmount call succeeded. Confirm with fresh mounted-volume
            // listings before removing the row and stopping the spinner.
            for attempt in 0..<10 {
                guard self.ejectMachine.isEjecting(id) else { return }
                let mounted = await Self.loadMountedVolumes()
                guard self.ejectMachine.isEjecting(id) else { return }
                self.applyMounted(mounted)
                if !self.volumes.contains(where: { $0.id == id }) {
                    self.finalizeEjected(id)
                    return
                }
                let delay = UInt64(120_000_000 + attempt * 40_000_000)
                try? await Task.sleep(nanoseconds: delay)
            }
            if self.volumes.contains(where: { $0.id == id }) {
                let stillMounted = NSError(
                    domain: "app.aster.eject",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "The volume is still mounted."]
                )
                self.recordFailure(volume, error: stillMounted)
            }
        }
    }

    private func recordFailure(_ volume: VolumeItem, error: Error) {
        let message = ejectMachine.fail(volume.id, error: error)
        ejectingIDs.remove(volume.id)
        inFlightVolumes.removeValue(forKey: volume.id)
        lastEjectFailure = VolumeEjectFailure(volumeID: volume.id, volumeName: volume.name, message: message)
    }

    private func finalizeEjected(_ id: String) {
        guard ejectingIDs.contains(id) else { return }
        ejectMachine.finish(id)
        ejectingIDs.remove(id)
        if let volume = inFlightVolumes.removeValue(forKey: id) {
            lastEjectedVolume = volume
        }
    }

    func acknowledgeEjectedVolume() {
        if lastEjectedVolume != nil {
            lastEjectedVolume = nil
        }
    }

    func dismissEjectFailure() {
        if lastEjectFailure != nil {
            lastEjectFailure = nil
        }
    }

    private nonisolated static func unmountVolume(at url: URL) async -> Error? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let token = PerformanceProbe.shared.beginPhase("VolumeUnmount", detail: url.lastPathComponent)
                FileManager.default.unmountVolume(
                    at: url,
                    options: [.allPartitionsAndEjectDisk, .withoutUI]
                ) { error in
                    PerformanceProbe.shared.endPhase(token)
                    continuation.resume(returning: error)
                }
            }
        }
    }
}
