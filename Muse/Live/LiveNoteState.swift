import CoreMIDI

/// Tracks which notes are currently down or ringing, given a stream of `MIDIEvent`s.
///
/// A plain value type with no framework dependencies, so every edge case (sustain pedal,
/// re-strikes, disconnects) can be unit tested directly.
///
/// Notes are keyed by (source, channel, note) so two keyboards, or two channels on a split
/// keyboard, never cancel each other's notes.
struct LiveNoteState: Sendable, Equatable {
    struct Key: Hashable, Sendable {
        var sourceID: MIDIUniqueID
        var channel: UInt8
        var note: UInt8
    }

    struct Note: Hashable, Sendable {
        var velocity: UInt8
        var startTime: HostTime
    }

    private struct PedalKey: Hashable, Sendable {
        var sourceID: MIDIUniqueID
        var channel: UInt8
    }

    /// Keys physically held down.
    private(set) var held: [Key: Note] = [:]
    /// Keys released while the sustain pedal was down, so still ringing.
    private(set) var sustained: [Key: Note] = [:]
    private var pedalsDown: Set<PedalKey> = []

    var isSustainPedalDown: Bool { !pedalsDown.isEmpty }

    var heldPitches: Set<UInt8> { Set(held.keys.map(\.note)) }

    /// Pitches ringing only because of the pedal (excludes anything also held).
    var sustainedOnlyPitches: Set<UInt8> {
        Set(sustained.keys.map(\.note)).subtracting(heldPitches)
    }

    /// Everything audible, low to high, without duplicates.
    var soundingPitches: [UInt8] {
        heldPitches.union(sustainedOnlyPitches).sorted()
    }

    mutating func apply(_ event: MIDIEvent) {
        let pedal = PedalKey(sourceID: event.sourceID, channel: event.channel)

        switch event.message {
        case let .noteOn(note, velocity):
            let key = Key(sourceID: event.sourceID, channel: event.channel, note: note)
            // A re-strike (with or without an intervening Note Off) replaces the old note.
            sustained[key] = nil
            held[key] = Note(velocity: velocity, startTime: event.hostTime)

        case let .noteOff(note, _):
            let key = Key(sourceID: event.sourceID, channel: event.channel, note: note)
            guard let released = held.removeValue(forKey: key) else { return }
            if pedalsDown.contains(pedal) {
                sustained[key] = released
            }

        case let .controlChange(controller, value):
            switch controller {
            case MIDIController.sustain:
                if MIDIController.isPedalDown(value) {
                    pedalsDown.insert(pedal)
                } else {
                    pedalsDown.remove(pedal)
                    sustained = sustained.filter { !matches($0.key, pedal) }
                }
            case MIDIController.resetAllControllers:
                pedalsDown.remove(pedal)
                sustained = sustained.filter { !matches($0.key, pedal) }
            case MIDIController.allNotesOff:
                // Releases held keys; the pedal (if down) still sustains them.
                let releasing = held.filter { matches($0.key, pedal) }
                held = held.filter { !matches($0.key, pedal) }
                if pedalsDown.contains(pedal) {
                    sustained.merge(releasing) { _, new in new }
                }
            case MIDIController.allSoundOff:
                held = held.filter { !matches($0.key, pedal) }
                sustained = sustained.filter { !matches($0.key, pedal) }
            default:
                break
            }

        case .programChange, .channelPressure, .polyPressure, .pitchBend:
            break
        }
    }

    /// Releases everything from a source that disappeared. Returns how many notes were dropped.
    @discardableResult
    mutating func removeSource(_ sourceID: MIDIUniqueID) -> Int {
        let before = held.count + sustained.count
        held = held.filter { $0.key.sourceID != sourceID }
        sustained = sustained.filter { $0.key.sourceID != sourceID }
        pedalsDown = pedalsDown.filter { $0.sourceID != sourceID }
        return before - held.count - sustained.count
    }

    mutating func reset() {
        self = LiveNoteState()
    }

    private func matches(_ key: Key, _ pedal: PedalKey) -> Bool {
        key.sourceID == pedal.sourceID && key.channel == pedal.channel
    }
}
