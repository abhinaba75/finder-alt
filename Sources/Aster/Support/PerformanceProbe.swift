import CoreFoundation
import Foundation
import os

/// One measured interaction from the in-app UI audit. Times are milliseconds.
struct PerformanceInteractionSample: Codable {
    let name: String
    let firstFrameMs: Double
    let mainBlockedMs: Double
    let totalMs: Double
    let frameAvgMs: Double?
    let frameP95Ms: Double?
    let frameMaxMs: Double?
    let framesOver16ms: Int?
    let framesOver50ms: Int?
    let detail: String
    /// Total milliseconds spent in each internal phase during this interaction.
    let phaseTotalsMs: [String: Double]?
}

/// Aggregated timing for one internal phase. Phases run on the main thread or
/// on a background task and are recorded with matching signpost intervals.
struct PerformancePhaseStat: Codable {
    let name: String
    let count: Int
    let totalMs: Double
    let maxMs: Double
    let lastMs: Double
}

struct PerformancePhaseToken {
    let name: String
    let start: CFAbsoluteTime
    let signpostID: OSSignpostID
    let intervalState: OSSignpostIntervalState
}

/// Lightweight timing and signpost helper. It records signpost intervals for
/// folder loads, sorting, view updates, selection painting, sidebar updates
/// and layout, and it measures scripted interactions (first frame and main
/// thread busy time) for the UI audit report. Recording uses a lock so
/// background folder reads and sorting can report phase timings safely.
final class PerformanceProbe: @unchecked Sendable {
    static let shared = PerformanceProbe()

    private let signposter = OSSignposter(subsystem: "app.aster.files", category: "Performance")
    private let logger = Logger(subsystem: "app.aster.files", category: "Performance")
    private let phaseLock = NSLock()
    private var phaseAccumulators: [String: (count: Int, totalMs: Double, maxMs: Double, lastMs: Double)] = [:]

    private struct ActiveInteraction {
        let name: String
        let detail: String
        let start: CFAbsoluteTime
        let signpostID: OSSignpostID
        let intervalState: OSSignpostIntervalState
        var firstFrameAt: CFAbsoluteTime?
        var busyStart: CFAbsoluteTime?
        var maxBlockedMs: Double = 0
        var phaseBaseline: [String: (count: Int, totalMs: Double)] = [:]
    }

    @MainActor private var activeInteraction: ActiveInteraction?
    @MainActor private var recordedInteractions: [PerformanceInteractionSample] = []
    @MainActor private var runLoopObserver: CFRunLoopObserver?

    private init() {}

    // MARK: Phases

    func beginPhase(_ name: String, detail: String = "") -> PerformancePhaseToken {
        let id = signposter.makeSignpostID()
        let state = beginSignpost(named: name, id: id, detail: detail)
        return PerformancePhaseToken(
            name: name,
            start: CFAbsoluteTimeGetCurrent(),
            signpostID: id,
            intervalState: state
        )
    }

    func endPhase(_ token: PerformancePhaseToken) {
        let elapsedMs = max(0, (CFAbsoluteTimeGetCurrent() - token.start) * 1000)
        endSignpost(named: token.name, state: token.intervalState)
        phaseLock.lock()
        var accumulator = phaseAccumulators[token.name] ?? (0, 0, 0, 0)
        accumulator.count += 1
        accumulator.totalMs += elapsedMs
        accumulator.maxMs = max(accumulator.maxMs, elapsedMs)
        accumulator.lastMs = elapsedMs
        phaseAccumulators[token.name] = accumulator
        phaseLock.unlock()
    }

    @discardableResult
    func measure<T>(_ name: String, detail: String = "", _ work: () throws -> T) rethrows -> T {
        let token = beginPhase(name, detail: detail)
        defer { endPhase(token) }
        return try work()
    }

    func phaseStats() -> [PerformancePhaseStat] {
        phaseLock.lock()
        let snapshot = phaseAccumulators
        phaseLock.unlock()
        return snapshot.map { name, value in
            PerformancePhaseStat(
                name: name,
                count: value.count,
                totalMs: Self.rounded(value.totalMs),
                maxMs: Self.rounded(value.maxMs),
                lastMs: Self.rounded(value.lastMs)
            )
        }
        .sorted { lhs, rhs in
            if lhs.maxMs != rhs.maxMs { return lhs.maxMs > rhs.maxMs }
            return lhs.name < rhs.name
        }
    }

    // MARK: Interaction windows

    @MainActor
    func resetForAudit() {
        phaseLock.lock()
        phaseAccumulators.removeAll()
        phaseLock.unlock()
        activeInteraction = nil
        recordedInteractions.removeAll()
        installRunLoopObserverIfNeeded()
    }

    @MainActor
    func beginInteraction(_ name: String, detail: String = "") {
        installRunLoopObserverIfNeeded()
        let now = CFAbsoluteTimeGetCurrent()
        let id = signposter.makeSignpostID()
        let state = beginSignpost(named: "Interaction", id: id, detail: "\(name) \(detail)")
        phaseLock.lock()
        let baseline = phaseAccumulators.mapValues { (count: $0.count, totalMs: $0.totalMs) }
        phaseLock.unlock()
        activeInteraction = ActiveInteraction(
            name: name,
            detail: detail,
            start: now,
            signpostID: id,
            intervalState: state,
            firstFrameAt: nil,
            busyStart: now,
            maxBlockedMs: 0,
            phaseBaseline: baseline
        )
    }

    @MainActor
    @discardableResult
    func endInteraction() -> PerformanceInteractionSample? {
        guard var window = activeInteraction else { return nil }
        let now = CFAbsoluteTimeGetCurrent()
        if let busyStart = window.busyStart {
            let ms = max(0, (now - busyStart) * 1000)
            window.maxBlockedMs = max(window.maxBlockedMs, ms)
            window.busyStart = nil
        }
        activeInteraction = nil
        endSignpost(named: "Interaction", state: window.intervalState)

        let firstFrameAt = window.firstFrameAt ?? now
        let firstFrameMs = max(0, (firstFrameAt - window.start) * 1000)
        let totalMs = max(0, (now - window.start) * 1000)
        phaseLock.lock()
        let currentPhases = phaseAccumulators
        phaseLock.unlock()
        var phaseTotals: [String: Double] = [:]
        for (name, value) in currentPhases {
            let baseline = window.phaseBaseline[name] ?? (count: 0, totalMs: 0)
            if value.count > baseline.count {
                let delta = max(0, value.totalMs - baseline.totalMs)
                if delta >= 0.1 { phaseTotals[name] = Self.rounded(delta) }
            }
        }
        let sample = PerformanceInteractionSample(
            name: window.name,
            firstFrameMs: Self.rounded(firstFrameMs),
            mainBlockedMs: Self.rounded(window.maxBlockedMs),
            totalMs: Self.rounded(totalMs),
            frameAvgMs: nil,
            frameP95Ms: nil,
            frameMaxMs: nil,
            framesOver16ms: nil,
            framesOver50ms: nil,
            detail: window.detail,
            phaseTotalsMs: phaseTotals.isEmpty ? nil : phaseTotals
        )
        recordedInteractions.append(sample)
        log(sample)
        return sample
    }

    @MainActor
    func recordFrameSeries(name: String, detail: String = "", frameDurationsMs: [Double]) {
        guard !frameDurationsMs.isEmpty else { return }
        let sorted = frameDurationsMs.sorted()
        let avg = frameDurationsMs.reduce(0, +) / Double(frameDurationsMs.count)
        let p95Index = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1))
        let p95 = sorted[p95Index]
        let maxFrame = sorted.last ?? 0
        let over16 = frameDurationsMs.filter { $0 > 16.7 }.count
        let over50 = frameDurationsMs.filter { $0 > 50 }.count
        let sample = PerformanceInteractionSample(
            name: name,
            firstFrameMs: Self.rounded(frameDurationsMs[0]),
            mainBlockedMs: Self.rounded(maxFrame),
            totalMs: Self.rounded(frameDurationsMs.reduce(0, +)),
            frameAvgMs: Self.rounded(avg),
            frameP95Ms: Self.rounded(p95),
            frameMaxMs: Self.rounded(maxFrame),
            framesOver16ms: over16,
            framesOver50ms: over50,
            detail: "\(detail) steps=\(frameDurationsMs.count)".trimmingCharacters(in: .whitespaces),
            phaseTotalsMs: nil
        )
        recordedInteractions.append(sample)
        log(sample)
    }

    @MainActor
    func interactionSamples() -> [PerformanceInteractionSample] {
        recordedInteractions
    }

    @MainActor
    private func installRunLoopObserverIfNeeded() {
        guard runLoopObserver == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue,
            true,
            0
        ) { [weak self] _, activity in
            self?.handleRunLoopActivity(activity)
        }
        runLoopObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    @MainActor
    private func handleRunLoopActivity(_ activity: CFRunLoopActivity) {
        guard var window = activeInteraction else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if activity == .beforeWaiting {
            if window.firstFrameAt == nil {
                window.firstFrameAt = now
            }
            if let busyStart = window.busyStart {
                let ms = max(0, (now - busyStart) * 1000)
                window.maxBlockedMs = max(window.maxBlockedMs, ms)
                window.busyStart = nil
            }
        } else if activity == .afterWaiting {
            if window.busyStart == nil, window.firstFrameAt != nil {
                window.busyStart = now
            }
        }
        activeInteraction = window
    }

    private func log(_ sample: PerformanceInteractionSample) {
        let first = Self.format(sample.firstFrameMs)
        let blocked = Self.format(sample.mainBlockedMs)
        let total = Self.format(sample.totalMs)
        if let avg = sample.frameAvgMs, let p95 = sample.frameP95Ms, let maxFrame = sample.frameMaxMs {
            logger.info("PERF interaction \(sample.name, privacy: .public) firstFrameMs=\(first, privacy: .public) maxFrameMs=\(Self.format(maxFrame), privacy: .public) avgFrameMs=\(Self.format(avg), privacy: .public) p95FrameMs=\(Self.format(p95), privacy: .public) over16=\(sample.framesOver16ms ?? 0, privacy: .public) totalMs=\(total, privacy: .public) \(sample.detail, privacy: .public)")
        } else {
            logger.info("PERF interaction \(sample.name, privacy: .public) firstFrameMs=\(first, privacy: .public) mainBlockedMs=\(blocked, privacy: .public) totalMs=\(total, privacy: .public) \(sample.detail, privacy: .public)")
        }
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    // MARK: Signpost names

    private func beginSignpost(named name: String, id: OSSignpostID, detail: String) -> OSSignpostIntervalState {
        switch name {
        case "Interaction":
            return signposter.beginInterval("Interaction", id: id, "\(detail, privacy: .public)")
        case "FolderLoad":
            return signposter.beginInterval("FolderLoad", id: id, "\(detail, privacy: .public)")
        case "SortFilter":
            return signposter.beginInterval("SortFilter", id: id, "\(detail, privacy: .public)")
        case "FinishLoad":
            return signposter.beginInterval("FinishLoad", id: id, "\(detail, privacy: .public)")
        case "ReloadItems":
            return signposter.beginInterval("ReloadItems", id: id, "\(detail, privacy: .public)")
        case "ViewModeSwitch":
            return signposter.beginInterval("ViewModeSwitch", id: id, "\(detail, privacy: .public)")
        case "SelectionChange":
            return signposter.beginInterval("SelectionChange", id: id, "\(detail, privacy: .public)")
        case "SelectionSync":
            return signposter.beginInterval("SelectionSync", id: id, "\(detail, privacy: .public)")
        case "PreviewUpdate":
            return signposter.beginInterval("PreviewUpdate", id: id, "\(detail, privacy: .public)")
        case "SidebarReload":
            return signposter.beginInterval("SidebarReload", id: id, "\(detail, privacy: .public)")
        case "SidebarSelection":
            return signposter.beginInterval("SidebarSelection", id: id, "\(detail, privacy: .public)")
        case "SidebarIcon":
            return signposter.beginInterval("SidebarIcon", id: id, "\(detail, privacy: .public)")
        case "IconLookup":
            return signposter.beginInterval("IconLookup", id: id, "\(detail, privacy: .public)")
        case "GalleryTiles":
            return signposter.beginInterval("GalleryTiles", id: id, "\(detail, privacy: .public)")
        case "GalleryConfigure":
            return signposter.beginInterval("GalleryConfigure", id: id, "\(detail, privacy: .public)")
        case "ColumnConfigure":
            return signposter.beginInterval("ColumnConfigure", id: id, "\(detail, privacy: .public)")
        case "ColumnAncestors":
            return signposter.beginInterval("ColumnAncestors", id: id, "\(detail, privacy: .public)")
        case "WorkspaceLayout":
            return signposter.beginInterval("WorkspaceLayout", id: id, "\(detail, privacy: .public)")
        case "BrowserLayout":
            return signposter.beginInterval("BrowserLayout", id: id, "\(detail, privacy: .public)")
        case "PaneLayout":
            return signposter.beginInterval("PaneLayout", id: id, "\(detail, privacy: .public)")
        case "ListColumnFit":
            return signposter.beginInterval("ListColumnFit", id: id, "\(detail, privacy: .public)")
        case "PaneHeader":
            return signposter.beginInterval("PaneHeader", id: id, "\(detail, privacy: .public)")
        case "PaneStatus":
            return signposter.beginInterval("PaneStatus", id: id, "\(detail, privacy: .public)")
        case "WindowChrome":
            return signposter.beginInterval("WindowChrome", id: id, "\(detail, privacy: .public)")
        case "ScrollStep":
            return signposter.beginInterval("ScrollStep", id: id, "\(detail, privacy: .public)")
        case "ResizeStep":
            return signposter.beginInterval("ResizeStep", id: id, "\(detail, privacy: .public)")
        default:
            return signposter.beginInterval("Phase", id: id, "\(name, privacy: .public) \(detail, privacy: .public)")
        }
    }

    private func endSignpost(named name: String, state: OSSignpostIntervalState) {
        switch name {
        case "Interaction":
            signposter.endInterval("Interaction", state)
        case "FolderLoad":
            signposter.endInterval("FolderLoad", state)
        case "SortFilter":
            signposter.endInterval("SortFilter", state)
        case "FinishLoad":
            signposter.endInterval("FinishLoad", state)
        case "ReloadItems":
            signposter.endInterval("ReloadItems", state)
        case "ViewModeSwitch":
            signposter.endInterval("ViewModeSwitch", state)
        case "SelectionChange":
            signposter.endInterval("SelectionChange", state)
        case "SelectionSync":
            signposter.endInterval("SelectionSync", state)
        case "PreviewUpdate":
            signposter.endInterval("PreviewUpdate", state)
        case "SidebarReload":
            signposter.endInterval("SidebarReload", state)
        case "SidebarSelection":
            signposter.endInterval("SidebarSelection", state)
        case "SidebarIcon":
            signposter.endInterval("SidebarIcon", state)
        case "IconLookup":
            signposter.endInterval("IconLookup", state)
        case "GalleryTiles":
            signposter.endInterval("GalleryTiles", state)
        case "GalleryConfigure":
            signposter.endInterval("GalleryConfigure", state)
        case "ColumnConfigure":
            signposter.endInterval("ColumnConfigure", state)
        case "ColumnAncestors":
            signposter.endInterval("ColumnAncestors", state)
        case "WorkspaceLayout":
            signposter.endInterval("WorkspaceLayout", state)
        case "BrowserLayout":
            signposter.endInterval("BrowserLayout", state)
        case "PaneLayout":
            signposter.endInterval("PaneLayout", state)
        case "ListColumnFit":
            signposter.endInterval("ListColumnFit", state)
        case "PaneHeader":
            signposter.endInterval("PaneHeader", state)
        case "PaneStatus":
            signposter.endInterval("PaneStatus", state)
        case "WindowChrome":
            signposter.endInterval("WindowChrome", state)
        case "ScrollStep":
            signposter.endInterval("ScrollStep", state)
        case "ResizeStep":
            signposter.endInterval("ResizeStep", state)
        default:
            signposter.endInterval("Phase", state)
        }
    }
}
