import CoreMIDI
import Foundation

/// Mach host time ticks, the clock CoreMIDI uses for event timestamps.
/// AVFoundation uses the same clock, which is what will let MIDI and audio line up later.
typealias HostTime = UInt64

/// A single decoded MIDI 1.0 channel-voice message with its original timing.
///
/// This is the unit that flows through the app and, from Milestone 2, gets persisted.
/// It intentionally stores raw values (note numbers, 0-based channels, host-time stamps)
/// and no derived data, so nothing is lost or quantized.
struct MIDIEvent: Sendable, Hashable, Codable {
    enum Message: Sendable, Hashable, Codable {
        case noteOn(note: UInt8, velocity: UInt8)
        /// Also produced for Note On messages with velocity 0, which the MIDI spec defines as Note Off.
        case noteOff(note: UInt8, velocity: UInt8)
        case controlChange(controller: UInt8, value: UInt8)
        case programChange(program: UInt8)
        case channelPressure(pressure: UInt8)
        case polyPressure(note: UInt8, pressure: UInt8)
        /// 14-bit value, 0...16383, 8192 = centre.
        case pitchBend(value: UInt16)
    }

    /// When the event arrived, in host time. Taken from CoreMIDI's packet timestamp.
    var hostTime: HostTime
    /// `kMIDIPropertyUniqueID` of the source endpoint, or `MIDISimulator.sourceID`.
    var sourceID: MIDIUniqueID
    /// 0-based MIDI channel (0...15). Display as `channel + 1`.
    var channel: UInt8
    var message: Message
}

/// One item in the app's ordered MIDI input stream.
enum MIDIInput: Sendable {
    case event(MIDIEvent)
    /// A source went away (cable pulled, device powered off). Consumers should treat any
    /// notes still held from this source as released at `hostTime`.
    case sourceRemoved(sourceID: MIDIUniqueID, hostTime: HostTime)
}

/// Controller numbers with special meaning to the app.
enum MIDIController {
    static let sustain: UInt8 = 64
    static let allSoundOff: UInt8 = 120
    static let resetAllControllers: UInt8 = 121
    static let allNotesOff: UInt8 = 123

    /// MIDI spec: values >= 64 mean "pedal down". The RD-2000 sends continuous (half-pedal)
    /// values, so this threshold matters.
    static func isPedalDown(_ value: UInt8) -> Bool { value >= 64 }
}
