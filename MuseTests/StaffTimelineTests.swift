import Testing
@testable import Muse

struct StaffTimelineTests {
    func on(_ t: Double, _ n: UInt8, ch: UInt8 = 0) -> RecordedMIDIEvent { .init(time: t, sourceID: 1, channel: ch, message: .noteOn(note: n, velocity: 80)) }
    func off(_ t: Double, _ n: UInt8, ch: UInt8 = 0) -> RecordedMIDIEvent { .init(time: t, sourceID: 1, channel: ch, message: .noteOff(note: n, velocity: 0)) }

    @Test func pairsOnsetsWithReleasesPerChannel() {
        let notes = StaffTimeline.notes(from: [on(0, 60), on(0.1, 60, ch: 1), off(0.5, 60), off(0.7, 60, ch: 1),
                                               .init(time: 0.2, sourceID: 1, channel: 0, message: .controlChange(controller: 64, value: 127))])
        #expect(notes == [
            TimedNote(pitch: 60, channel: 0, onset: 0, release: 0.5),
            TimedNote(pitch: 60, channel: 1, onset: 0.1, release: 0.7),
        ])
        #expect(notes[0].isSounding(at: 0.4) && !notes[0].isSounding(at: 0.5))
    }

    @Test func restrikeClosesEarlierNoteAndUnreleasedStaysOpen() {
        let notes = StaffTimeline.notes(from: [on(0, 60), on(1, 60), off(2, 60), on(3, 62)])
        #expect(notes.map(\.release) == [1, 2, nil])
        #expect(notes[2].isSounding(at: 100))
    }

    @Test func chordsGroupNearSimultaneousOnsets() {
        let notes = StaffTimeline.notes(from: [on(0, 60), on(0.02, 64), on(0.045, 67), on(0.5, 72)])
        let chords = StaffTimeline.chords(notes)
        #expect(chords.map { $0.map(\.pitch) } == [[60, 64, 67], [72]], "window measured from the chord's first onset")
    }

    @Test func rolledChordSharesAColumnButARunDoesNot() {
        // Rolled: each note still held well after the next lands (last one never released).
        let rolled = StaffTimeline.notes(from: [on(0, 48), on(0.08, 52), on(0.17, 55), on(0.24, 60), off(1, 48), off(1, 52), off(1, 55)])
        #expect(StaffTimeline.chords(rolled).map { $0.map(\.pitch) } == [[48, 52, 55, 60]])
        // Legato run: each note let go just after the next starts.
        let run = StaffTimeline.notes(from: [on(0, 60), on(0.12, 62), off(0.15, 60), on(0.24, 64), off(0.27, 62), off(0.5, 64)])
        #expect(StaffTimeline.chords(run).map { $0.map(\.pitch) } == [[60], [62], [64]])
        // Same pitch re-struck inside the roll window opens a new column.
        let repeated = StaffTimeline.notes(from: [on(0, 60), on(0, 64), on(0.2, 60), off(1, 60), off(1, 64)])
        #expect(StaffTimeline.chords(repeated).map { $0.map(\.pitch) } == [[60, 64], [60]])
    }
}
