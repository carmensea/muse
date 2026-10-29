import CoreMIDI

/// Decodes Universal MIDI Packet (UMP) words into `MIDIEvent`s.
///
/// The modern CoreMIDI API (`MIDIInputPortCreateWithProtocol`) delivers `MIDIEventList`s made
/// of 32-bit UMP words, even for plain MIDI 1.0 devices. We ask CoreMIDI for the MIDI 1.0
/// protocol, so channel-voice messages arrive as message type 0x2: one word laid out as
/// `[type:4][group:4][status:8][data1:8][data2:8]`.
///
/// This is a pure function with no CoreMIDI state, so it's safe to call from CoreMIDI's
/// real-time receive thread and easy to unit test.
enum UMPParser {
    static func parse<Words: RandomAccessCollection>(
        _ words: Words,
        hostTime: HostTime,
        sourceID: MIDIUniqueID
    ) -> [MIDIEvent] where Words.Element == UInt32, Words.Index == Int {
        var events: [MIDIEvent] = []
        var index = words.startIndex
        while index < words.endIndex {
            let word = words[index]
            let messageType = UInt8(word >> 28)
            if messageType == 0x2,
               let (channel, message) = decodeMIDI1ChannelVoice(word) {
                events.append(MIDIEvent(hostTime: hostTime, sourceID: sourceID, channel: channel, message: message))
            }
            // Other types (system real-time such as Active Sensing and Clock, SysEx, MIDI 2.0)
            // are skipped, but we still need to step over the right number of words.
            index += wordCount(forMessageType: messageType)
        }
        return events
    }

    /// Number of 32-bit words in a UMP message of the given type (UMP spec, table 4).
    static func wordCount(forMessageType type: UInt8) -> Int {
        switch type {
        case 0x0, 0x1, 0x2, 0x6, 0x7: 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: 2
        case 0xB, 0xC: 3
        default: 4 // 0x5, 0xD, 0xE, 0xF
        }
    }

    static func decodeMIDI1ChannelVoice(_ word: UInt32) -> (channel: UInt8, message: MIDIEvent.Message)? {
        let status = UInt8((word >> 16) & 0xFF)
        let data1 = UInt8((word >> 8) & 0x7F)
        let data2 = UInt8(word & 0x7F)
        let channel = status & 0x0F

        let message: MIDIEvent.Message
        switch status & 0xF0 {
        case 0x80:
            message = .noteOff(note: data1, velocity: data2)
        case 0x90:
            message = data2 == 0
                ? .noteOff(note: data1, velocity: 0)
                : .noteOn(note: data1, velocity: data2)
        case 0xA0:
            message = .polyPressure(note: data1, pressure: data2)
        case 0xB0:
            message = .controlChange(controller: data1, value: data2)
        case 0xC0:
            message = .programChange(program: data1)
        case 0xD0:
            message = .channelPressure(pressure: data1)
        case 0xE0:
            message = .pitchBend(value: UInt16(data1) | (UInt16(data2) << 7))
        default:
            return nil
        }
        return (channel, message)
    }
}
