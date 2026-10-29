import Testing
@testable import Muse

struct MIDINoteTests {
    @Test func middleCFollowsConvention() {
        #expect(MIDINote.name(60, convention: .middleC4) == "C4")
        #expect(MIDINote.name(60, convention: .middleC3) == "C3")
    }

    @Test func pianoRangeEnds() {
        #expect(MIDINote.name(21, convention: .middleC4) == "A0")
        #expect(MIDINote.name(108, convention: .middleC4) == "C8")
        #expect(MIDINote.name(21, convention: .middleC3) == "A-1")
    }

    @Test func midiRangeEnds() {
        #expect(MIDINote.name(0, convention: .middleC4) == "C-1")
        #expect(MIDINote.name(127, convention: .middleC4) == "G9")
        #expect(MIDINote.name(0, convention: .middleC3) == "C-2")
    }

    @Test func accidentalSpelling() {
        #expect(MIDINote.name(70, convention: .middleC4) == "Bb4")
        #expect(MIDINote.name(66, convention: .middleC4) == "F#4")
        #expect(MIDINote.name(58, convention: .middleC3) == "Bb2")
    }

    @Test func octaveBoundaryBetweenBAndC() {
        #expect(MIDINote.name(59, convention: .middleC4) == "B3")
        #expect(MIDINote.name(60, convention: .middleC4) == "C4")
    }

    @Test func blackKeys() {
        let blackInFirstOctave = (60...71).filter { MIDINote.isBlackKey(UInt8($0)) }
        #expect(blackInFirstOctave == [61, 63, 66, 68, 70])
    }
}
