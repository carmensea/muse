/// Names a set of sounding pitches as a chord ("C", "Am/C", "G7"). Pitch classes only, so
/// voicing and doubling don't matter; the lowest note decides the slash bass.
enum ChordNamer {
    /// Intervals in semitones above the root. Order matters: the first exact match wins.
    private static let templates: [(suffix: String, intervals: Set<Int>)] = [
        ("", [0, 4, 7]), ("m", [0, 3, 7]), ("dim", [0, 3, 6]), ("aug", [0, 4, 8]),
        ("sus2", [0, 2, 7]), ("sus4", [0, 5, 7]),
        ("7", [0, 4, 7, 10]), ("maj7", [0, 4, 7, 11]), ("m7", [0, 3, 7, 10]), ("mMaj7", [0, 3, 7, 11]),
        ("dim7", [0, 3, 6, 9]), ("m7b5", [0, 3, 6, 10]), ("6", [0, 4, 7, 9]), ("m6", [0, 3, 7, 9]),
        ("add9", [0, 2, 4, 7]), ("madd9", [0, 2, 3, 7]), ("7sus4", [0, 5, 7, 10]),
        ("9", [0, 2, 4, 7, 10]), ("maj9", [0, 2, 4, 7, 11]), ("m9", [0, 2, 3, 7, 10]),
    ]

    /// nil for fewer than three distinct pitch classes or an unrecognised set.
    static func name(for pitches: some Sequence<UInt8>) -> String? {
        guard let bass = pitches.min() else { return nil }
        let classes = Set(pitches.map { Int($0) % 12 })
        guard classes.count >= 3 else { return nil }
        let bassClass = Int(bass) % 12
        // The bass is tried first so symmetric chords (aug, dim7) are named from it.
        let roots = [bassClass] + classes.subtracting([bassClass]).sorted()

        func match(_ fits: (Set<Int>, Set<Int>) -> Bool) -> String? {
            for root in roots {
                let intervals = Set(classes.map { ($0 - root + 12) % 12 })
                guard let template = templates.first(where: { fits(intervals, $0.intervals) }) else { continue }
                let name = MIDINote.pitchClassNames[root] + template.suffix
                return root == bassClass ? name : name + "/" + MIDINote.pitchClassNames[bassClass]
            }
            return nil
        }
        // Exact first across every root, then allow a dropped fifth in four-note chords
        // (otherwise A–C–E would read as a fifthless C6 instead of Am/C).
        return match { $0 == $1 }
            ?? match { $1.count >= 4 && $1.contains(7) && $0 == $1.subtracting([7]) }
    }
}
