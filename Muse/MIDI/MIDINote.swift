import Foundation

/// How octave numbers are assigned to MIDI note numbers.
///
/// MIDI note 60 is always "middle C", but software disagrees on what to call it.
/// The convention is a display preference only; stored events always keep raw note numbers.
enum OctaveConvention: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Middle C (MIDI 60) is C4. Scientific pitch notation.
    case middleC4 = "C4"
    /// Middle C (MIDI 60) is C3. Used by Ableton Live and others.
    case middleC3 = "C3"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .middleC4: "Middle C = C4 (Scientific)"
        case .middleC3: "Middle C = C3 (Ableton)"
        }
    }

    /// The octave number assigned to MIDI note 0.
    fileprivate var octaveOfNoteZero: Int {
        switch self {
        case .middleC4: -1
        case .middleC3: -2
        }
    }
}

/// Helpers for naming and classifying MIDI note numbers (0...127).
enum MIDINote {
    /// Pitch-class spellings. Uses the common pop/jazz spelling (F#, Bb, ...) rather than
    /// key-aware spelling, which would require knowing the harmonic context.
    static let pitchClassNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    /// Range of an 88-key piano: A0...C8 in scientific notation.
    static let pianoRange: ClosedRange<UInt8> = 21...108

    static let middleC: UInt8 = 60

    static func pitchClass(_ note: UInt8) -> Int {
        Int(note) % 12
    }

    static func pitchClassName(_ note: UInt8) -> String {
        pitchClassNames[pitchClass(note)]
    }

    static func octave(_ note: UInt8, convention: OctaveConvention) -> Int {
        Int(note) / 12 + convention.octaveOfNoteZero
    }

    /// e.g. `name(70, convention: .middleC4)` → "Bb4".
    static func name(_ note: UInt8, convention: OctaveConvention) -> String {
        "\(pitchClassName(note))\(octave(note, convention: convention))"
    }

    static func isBlackKey(_ note: UInt8) -> Bool {
        switch pitchClass(note) {
        case 1, 3, 6, 8, 10: true
        default: false
        }
    }
}
