import Testing
@testable import Muse

struct UMPParserTests {
    /// Builds a MIDI 1.0 channel-voice UMP word (message type 2).
    private func word(group: UInt32 = 0, status: UInt32, _ data1: UInt32, _ data2: UInt32 = 0) -> UInt32 {
        0x2000_0000 | (group << 24) | (status << 16) | (data1 << 8) | data2
    }

    private func parse(_ words: [UInt32]) -> [MIDIEvent.Message] {
        UMPParser.parse(words, hostTime: 1, sourceID: 7).map(\.message)
    }

    @Test func noteOn() {
        let events = UMPParser.parse([word(status: 0x90, 60, 100)], hostTime: 42, sourceID: 7)
        #expect(events == [MIDIEvent(hostTime: 42, sourceID: 7, channel: 0, message: .noteOn(note: 60, velocity: 100))])
    }

    @Test func noteOnWithZeroVelocityIsNoteOff() {
        #expect(parse([word(status: 0x90, 60, 0)]) == [.noteOff(note: 60, velocity: 0)])
    }

    @Test func noteOffKeepsReleaseVelocityAndChannel() {
        let events = UMPParser.parse([word(status: 0x85, 64, 40)], hostTime: 1, sourceID: 7)
        #expect(events.first?.channel == 5)
        #expect(events.first?.message == .noteOff(note: 64, velocity: 40))
    }

    @Test func sustainPedal() {
        #expect(parse([word(status: 0xB0, 64, 127)]) == [.controlChange(controller: 64, value: 127)])
    }

    @Test func pitchBendIs14Bit() {
        #expect(parse([word(status: 0xE0, 0x00, 0x40)]) == [.pitchBend(value: 8192)])
        #expect(parse([word(status: 0xE0, 0x7F, 0x7F)]) == [.pitchBend(value: 16383)])
    }

    @Test func otherChannelMessages() {
        #expect(parse([word(status: 0xC3, 5)]) == [.programChange(program: 5)])
        #expect(parse([word(status: 0xD0, 33)]) == [.channelPressure(pressure: 33)])
        #expect(parse([word(status: 0xA0, 60, 12)]) == [.polyPressure(note: 60, pressure: 12)])
    }

    @Test func chordInOnePacket() {
        let messages = parse([word(status: 0x90, 60, 80), word(status: 0x90, 64, 81), word(status: 0x90, 67, 82)])
        #expect(messages == [
            .noteOn(note: 60, velocity: 80),
            .noteOn(note: 64, velocity: 81),
            .noteOn(note: 67, velocity: 82),
        ])
    }

    @Test func groupNibbleIsIgnored() {
        #expect(parse([word(group: 3, status: 0x90, 60, 80)]) == [.noteOn(note: 60, velocity: 80)])
    }

    @Test func skipsSystemRealTimeLikeActiveSensing() {
        let activeSensing: UInt32 = 0x10FE_0000
        #expect(parse([activeSensing, word(status: 0x90, 60, 80)]) == [.noteOn(note: 60, velocity: 80)])
    }

    @Test func skipsMultiWordMessagesByLength() {
        // A 2-word SysEx7 packet whose second word would look like a Note On if misread.
        let sysEx: [UInt32] = [0x3002_7E7F, word(status: 0x90, 1, 1)]
        let messages = parse(sysEx + [word(status: 0x80, 60, 0)])
        #expect(messages == [.noteOff(note: 60, velocity: 0)])
    }

    @Test func wordCounts() {
        #expect(UMPParser.wordCount(forMessageType: 0x2) == 1)
        #expect(UMPParser.wordCount(forMessageType: 0x3) == 2)
        #expect(UMPParser.wordCount(forMessageType: 0x4) == 2)
        #expect(UMPParser.wordCount(forMessageType: 0xB) == 3)
        #expect(UMPParser.wordCount(forMessageType: 0x5) == 4)
        #expect(UMPParser.wordCount(forMessageType: 0xF) == 4)
    }
}
