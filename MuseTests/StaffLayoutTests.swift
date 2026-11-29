import Testing
@testable import Muse

struct StaffLayoutTests {
    @Test func staffSplitsAtMiddleC() {
        #expect(StaffLayout.note(for: 59).staff == .bass)
        #expect(StaffLayout.note(for: 60).staff == .treble)
    }

    @Test func middleCSitsOnOneLedgerLineBelowTreble() {
        let c = StaffLayout.note(for: 60)
        #expect(c.position == -2)
        #expect(c.ledgerLinesBelow == 1)
        #expect(c.ledgerLinesAbove == 0)
    }

    @Test func pianoExtremesLedgerLines() {
        let a0 = StaffLayout.note(for: 21)
        #expect(a0.staff == .bass)
        #expect(a0.ledgerLinesBelow == 6)
        let c8 = StaffLayout.note(for: 108)
        #expect(c8.staff == .treble)
        #expect(c8.ledgerLinesAbove == 9)
        #expect(StaffLayout.note(for: 0).ledgerLinesBelow == 12)
        #expect(StaffLayout.note(for: 127).ledgerLinesAbove == 14)
    }

    @Test func accidentalsFollowHouseSpelling() {
        let expected: [StaffNote.Accidental?] = [nil, .sharp, nil, .flat, nil, nil, .sharp, nil, .flat, nil, .flat, nil]
        for pitchClass in 0..<12 {
            #expect(StaffLayout.note(for: UInt8(60 + pitchClass)).accidental == expected[pitchClass])
        }
    }

    @Test func stepPositionsAcrossOctaves() {
        #expect(StaffLayout.step(60) == 35)
        #expect(StaffLayout.step(72) == 42)
        #expect(StaffLayout.step(48) == 28)
        #expect(StaffLayout.step(59) == 34)
        // Accidentals share the step of their letter: C# is a raised C, Eb a lowered E.
        #expect(StaffLayout.step(61) == 35)
        #expect(StaffLayout.step(63) == 37)
        // Staff lines: E4 and F5 bound the treble staff, G2 and A3 the bass staff.
        #expect(StaffLayout.note(for: 64).position == 0)
        #expect(StaffLayout.note(for: 77).position == 8)
        #expect(StaffLayout.note(for: 43).position == 0)
        #expect(StaffLayout.note(for: 57).position == 8)
    }

    @Test func clusterShiftsEveryOtherNote() {
        let cde = StaffLayout.chord([64, 60, 62])
        #expect(cde.map(\.pitch) == [60, 62, 64])
        #expect(cde.map(\.isShifted) == [false, true, false])
        // C and C# share a step, so they collide too.
        #expect(StaffLayout.chord([60, 61]).map(\.isShifted) == [false, true])
    }

    @Test func triadIsNotShifted() {
        #expect(StaffLayout.chord([60, 64, 67]).allSatisfy { !$0.isShifted })
    }

    @Test func notesOnDifferentStavesNeverShift() {
        let bc = StaffLayout.chord([59, 60])
        #expect(bc.map(\.staff) == [.bass, .treble])
        #expect(bc.allSatisfy { !$0.isShifted })
    }

    @Test func nearbyAccidentalsAlternateColumns() {
        #expect(StaffLayout.chord([61, 63]).map(\.accidentalColumn) == [0, 1])
        #expect(StaffLayout.chord([61, 68, 73]).map(\.accidentalColumn) == [0, 1, 0])
        #expect(StaffLayout.chord([61, 70]).map(\.accidentalColumn) == [0, 0])
        #expect(StaffLayout.chord([58, 61]).map(\.accidentalColumn) == [0, 0])
    }
}
