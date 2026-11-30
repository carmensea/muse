import Testing
@testable import Muse

struct ChordNamerTests {
    @Test(arguments: [
        ([60, 64, 67], "C"), ([64, 67, 72], "C/E"), ([67, 72, 76], "C/G"),
        ([57, 60, 64], "Am"), ([60, 64, 69], "Am/C"),
        ([55, 59, 62, 65], "G7"), ([60, 64, 67, 71], "Cmaj7"), ([62, 65, 69, 72], "Dm7"),
        ([59, 62, 65], "Bdim"), ([59, 62, 65, 68], "Bdim7"), ([60, 64, 68], "Caug"),
        ([60, 65, 67], "Csus4"), ([60, 62, 67], "Csus2"), ([60, 64, 67, 69], "C6"),
        ([60, 62, 64, 67], "Cadd9"), ([60, 64, 67, 70, 74], "C9"), ([59, 62, 65, 69], "Bm7b5"),
        ([48, 60, 64, 67], "C"), ([60, 64, 70], "C7"),
    ] as [([UInt8], String)])
    func names(pitches: [UInt8], expected: String) {
        #expect(ChordNamer.name(for: pitches) == expected)
    }

    @Test func tooFewOrUnknownIsNil() {
        #expect(ChordNamer.name(for: [60]) == nil)
        #expect(ChordNamer.name(for: [60, 67]) == nil)
        #expect(ChordNamer.name(for: [60, 72]) == nil, "octave doubling is still one pitch class")
        #expect(ChordNamer.name(for: [60, 61, 62]) == nil)
    }
}
