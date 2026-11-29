import Foundation

/// Walks a session's events in time order, handing out the ones that fall due.
struct MIDIPlaybackScheduler: Sendable {
    let events: [RecordedMIDIEvent]
    private(set) var nextIndex = 0

    init(events: [RecordedMIDIEvent]) {
        // Stable sort keeps recorded order for simultaneous events (Note Off before re-strike).
        self.events = events.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element)
    }

    var isFinished: Bool { nextIndex >= events.count }

    /// Positions so the next event handed out is the first at or after `time`.
    mutating func seek(to time: TimeInterval) {
        nextIndex = events.firstIndex { $0.time >= time } ?? events.count
    }

    /// Events with `time < upTo` that have not been handed out yet, in order.
    mutating func due(upTo time: TimeInterval) -> ArraySlice<RecordedMIDIEvent> {
        let start = nextIndex
        while nextIndex < events.count, events[nextIndex].time < time { nextIndex += 1 }
        return events[start..<nextIndex]
    }
}

/// Messages that silence everything a `LiveNoteState` says is sounding: Note Offs for held and
/// pedal-sustained notes, then pedal up on every channel that was used. Sent on pause, stop,
/// seek, mute, interruption and output loss so nothing hangs.
enum MIDICleanup {
    struct Item: Hashable, Sendable {
        var channel: UInt8
        var message: MIDIEvent.Message
    }

    static func messages(for state: LiveNoteState, channels: Set<UInt8>) -> [Item] {
        var items: [Item] = []
        let keys = Set(state.held.keys).union(state.sustained.keys)
        for key in keys.sorted(by: { ($0.channel, $0.note) < ($1.channel, $1.note) }) {
            items.append(Item(channel: key.channel, message: .noteOff(note: key.note, velocity: 0)))
        }
        for channel in channels.union(keys.map(\.channel)).sorted() {
            items.append(Item(channel: channel, message: .controlChange(controller: MIDIController.sustain, value: 0)))
        }
        return items
    }
}
