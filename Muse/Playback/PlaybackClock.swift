import Foundation

/// Maps session time to host time while playing. Position is always derived from the host
/// clock and a fixed anchor, never accumulated, so long sessions don't drift.
struct PlaybackClock: Sendable, Equatable {
    /// Position when paused or stopped.
    private var pausedPosition: TimeInterval = 0
    /// Host clock reading (in seconds) that corresponds to position 0, while running.
    private var anchorSeconds: Double?

    var isRunning: Bool { anchorSeconds != nil }

    func position(at now: HostTime) -> TimeInterval {
        guard let anchorSeconds else { return pausedPosition }
        return HostClock.seconds(fromTicks: now) - anchorSeconds
    }

    /// Host time at which a given session time plays. Only meaningful while running.
    func hostTime(for position: TimeInterval, now: HostTime) -> HostTime {
        guard let anchorSeconds else { return now }
        return HostClock.ticks(fromSeconds: anchorSeconds + position)
    }

    mutating func start(at now: HostTime) {
        guard anchorSeconds == nil else { return }
        anchorSeconds = HostClock.seconds(fromTicks: now) - pausedPosition
    }

    mutating func pause(at now: HostTime) {
        pausedPosition = position(at: now)
        anchorSeconds = nil
    }

    mutating func seek(to position: TimeInterval, at now: HostTime) {
        let wasRunning = isRunning
        pausedPosition = max(0, position)
        anchorSeconds = nil
        if wasRunning { start(at: now) }
    }
}
