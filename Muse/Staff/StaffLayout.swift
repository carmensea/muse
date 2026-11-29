import Foundation

/// Where a pitch sits on a grand staff. Pitch only: no rhythm, key signature or enharmonic choice
/// beyond the house spelling in `MIDINote.pitchClassNames`.
struct StaffNote: Hashable, Sendable {
    enum Staff: Sendable { case treble, bass }
    enum Accidental: Sendable { case sharp, flat }

    var pitch: UInt8
    var staff: Staff
    /// Diatonic steps above the bottom line of its staff: 0 is the bottom line, 8 the top line,
    /// even values are lines and odd values spaces. Middle C is -2 on the treble staff.
    var position: Int
    var accidental: Accidental?
    /// Note head moved one column right so it clears a neighbour a second below.
    var isShifted = false
    /// 0 is the column next to the head; 1 is one further left, to clear a nearby accidental.
    var accidentalColumn = 0

    var ledgerLinesAbove: Int { position > 8 ? (position - 8) / 2 : 0 }
    var ledgerLinesBelow: Int { position < 0 ? -position / 2 : 0 }
}

enum StaffLayout {
    private static let letters = Array("CDEFGAB")
    /// Absolute steps of the bottom lines: E4 (MIDI 64) for treble, G2 (MIDI 43) for bass.
    private static let trebleBottom = step(64)
    private static let bassBottom = step(43)

    /// Absolute diatonic step, C-1 = 0, one per letter name, so C and C# share a step.
    static func step(_ pitch: UInt8) -> Int {
        let letter = MIDINote.pitchClassName(pitch).first!
        return Int(pitch) / 12 * 7 + letters.firstIndex(of: letter)!
    }

    static func note(for pitch: UInt8) -> StaffNote {
        let name = MIDINote.pitchClassName(pitch)
        let staff: StaffNote.Staff = pitch >= MIDINote.middleC ? .treble : .bass
        return StaffNote(
            pitch: pitch,
            staff: staff,
            position: step(pitch) - (staff == .treble ? trebleBottom : bassBottom),
            accidental: name.hasSuffix("#") ? .sharp : name.hasSuffix("b") ? .flat : nil
        )
    }

    /// Lays out simultaneous pitches as one chord, low to high. On each staff, a note a second
    /// (or a unison, like C and C#) above an unshifted note is shifted right, and an accidental
    /// within a sixth of the previous one goes in the other column, as in engraved chords.
    static func chord(_ pitches: some Sequence<UInt8>) -> [StaffNote] {
        var notes = Set(pitches).sorted().map(note(for:))
        var previous: StaffNote?
        var previousAccidental: StaffNote?
        for i in notes.indices {
            if let p = previous, p.staff == notes[i].staff, notes[i].position - p.position <= 1, !p.isShifted {
                notes[i].isShifted = true
            }
            if notes[i].accidental != nil {
                if let a = previousAccidental, a.staff == notes[i].staff, notes[i].position - a.position < 6 {
                    notes[i].accidentalColumn = 1 - a.accidentalColumn
                }
                previousAccidental = notes[i]
            }
            previous = notes[i]
        }
        return notes
    }
}
