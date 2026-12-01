import CoreMIDI
import Foundation

/// A note with its onset and release on the session timeline, for the scrolling staff.
struct TimedNote: Hashable, Sendable {
    var pitch: UInt8
    var channel: UInt8
    var onset: TimeInterval
    /// nil if the key was still down when the session ended.
    var release: TimeInterval?

    func isSounding(at time: TimeInterval) -> Bool {
        onset <= time && (release.map { time < $0 } ?? true)
    }
}

enum StaffTimeline {
    /// Pairs Note Ons with their Note Offs per (source, channel, note). A re-strike while the key
    /// is still down closes the earlier note. Pedal is ignored here: the bar shows the key hold.
    static func notes(from events: [RecordedMIDIEvent]) -> [TimedNote] {
        struct Key: Hashable { var source: MIDIUniqueID; var channel: UInt8; var note: UInt8 }
        var open: [Key: Int] = [:]
        var notes: [TimedNote] = []
        for event in events {
            switch event.message {
            case let .noteOn(note, _):
                let key = Key(source: event.sourceID, channel: event.channel, note: note)
                if let index = open[key] { notes[index].release = event.time }
                open[key] = notes.count
                notes.append(TimedNote(pitch: note, channel: event.channel, onset: event.time))
            case let .noteOff(note, _):
                let key = Key(source: event.sourceID, channel: event.channel, note: note)
                if let index = open.removeValue(forKey: key) { notes[index].release = event.time }
            default:
                break
            }
        }
        return notes
    }

    /// Notes grouped into chords. Onsets within `window` of the group's first onset share a
    /// column, as does a rolled chord: a new pitch within `rolledWindow` while every note of the
    /// group is still held `holdMargin` after it lands. A legato run releases each note as the
    /// next one starts, so it stays one column per note.
    static func chords(_ notes: [TimedNote], window: TimeInterval = 0.05,
                       rolledWindow: TimeInterval = 0.25, holdMargin: TimeInterval = 0.1) -> [[TimedNote]] {
        var groups: [[TimedNote]] = []
        for note in notes.sorted(by: { $0.onset < $1.onset }) {
            if let group = groups.last, let first = group.first, note.onset - first.onset <= rolledWindow,
               note.onset - first.onset <= window
                || (!group.contains { $0.pitch == note.pitch } && group.allSatisfy { $0.isSounding(at: note.onset + holdMargin) }) {
                groups[groups.count - 1].append(note)
            } else {
                groups.append([note])
            }
        }
        return groups
    }
}
