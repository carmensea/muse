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

/// Inverse of `UMPParser.decodeMIDI1ChannelVoice`: one MIDI 1.0 channel-voice UMP word.
enum UMPEncoder {
    static func word(channel: UInt8, message: MIDIEvent.Message, group: UInt8 = 0) -> UInt32 {
        let status: UInt8, data1: UInt8, data2: UInt8
        switch message {
        case let .noteOff(note, velocity): (status, data1, data2) = (0x80, note, velocity)
        case let .noteOn(note, velocity): (status, data1, data2) = (0x90, note, velocity)
        case let .polyPressure(note, pressure): (status, data1, data2) = (0xA0, note, pressure)
        case let .controlChange(controller, value): (status, data1, data2) = (0xB0, controller, value)
        case let .programChange(program): (status, data1, data2) = (0xC0, program, 0)
        case let .channelPressure(pressure): (status, data1, data2) = (0xD0, pressure, 0)
        case let .pitchBend(value): (status, data1, data2) = (0xE0, UInt8(value & 0x7F), UInt8((value >> 7) & 0x7F))
        }
        return UInt32(0x2) << 28 | UInt32(group & 0xF) << 24
            | UInt32(status | (channel & 0x0F)) << 16 | UInt32(data1 & 0x7F) << 8 | UInt32(data2 & 0x7F)
    }
}
