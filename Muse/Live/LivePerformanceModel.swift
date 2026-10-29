import CoreMIDI
import Foundation
import Observation

struct MIDILogEntry: Identifiable, Sendable {
    enum Kind: Sendable {
        case event(MIDIEvent)
        case notice(String)
    }

    let id: Int
    /// Seconds since the app started, from the event's own timestamp.
    let time: Double
    let sourceName: String
    let kind: Kind
}

/// Main-actor state for the live screen: which notes are sounding, plus a debug event log.
///
/// Consumes the `MIDIInput` stream. In Milestone 2 a recording engine will sit alongside this
/// and receive the same inputs.
@MainActor
@Observable
final class LivePerformanceModel {
    private(set) var notes = LiveNoteState()
    private(set) var log: [MIDILogEntry] = []
    private(set) var eventCount = 0
    var isLogPaused = false

    static let maxLogEntries = 300

    @ObservationIgnored private let referenceTime = HostClock.now()
    @ObservationIgnored private var nextLogID = 0
    @ObservationIgnored private var consumer: Task<Void, Never>?
    @ObservationIgnored private var sourceName: @MainActor (MIDIUniqueID) -> String = { _ in "" }

    func start(consuming inputs: AsyncStream<MIDIInput>, sourceName: @escaping @MainActor (MIDIUniqueID) -> String) {
        consumer?.cancel()
        self.sourceName = sourceName
        consumer = Task { [weak self] in
            for await input in inputs {
                guard let self else { return }
                self.handle(input)
            }
        }
    }

    func handle(_ input: MIDIInput) {
        switch input {
        case .event(let event):
            eventCount += 1
            notes.apply(event)
            appendLog(.event(event), time: event.hostTime, sourceID: event.sourceID)

        case let .sourceRemoved(sourceID, hostTime):
            let released = notes.removeSource(sourceID)
            let detail = released > 0 ? " — released \(released) sounding note\(released == 1 ? "" : "s")" : ""
            appendLog(.notice("Disconnected\(detail)"), time: hostTime, sourceID: sourceID, force: true)
        }
    }

    /// Forgets held notes, e.g. after returning from the background, where Note Offs may
    /// have been missed.
    func resetNotes() {
        notes.reset()
    }

    func clearLog() {
        log.removeAll()
    }

    private func appendLog(_ kind: MIDILogEntry.Kind, time: HostTime, sourceID: MIDIUniqueID, force: Bool = false) {
        guard !isLogPaused || force else { return }
        log.append(MIDILogEntry(
            id: nextLogID,
            time: HostClock.seconds(from: referenceTime, to: time),
            sourceName: sourceName(sourceID),
            kind: kind
        ))
        nextLogID += 1
        if log.count > Self.maxLogEntries {
            log.removeFirst(log.count - Self.maxLogEntries)
        }
    }
}
