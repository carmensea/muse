import AVFoundation
import Foundation

/// Somewhere recorded MIDI can be played: the Roland over CoreMIDI, or the built-in sampler.
@MainActor
protocol MIDIOutput: AnyObject {
    /// How far ahead of "now" `send` may be called. CoreMIDI schedules precisely from the host
    /// timestamp; the sampler plays immediately, so it wants 0.
    var lookahead: TimeInterval { get }
    func send(_ message: MIDIEvent.Message, channel: UInt8, at hostTime: HostTime)
}

/// Plays through a connected MIDI device, with CoreMIDI doing the precise timing.
@MainActor
final class CoreMIDIOutput: MIDIOutput {
    let lookahead: TimeInterval = 0.05
    private let midi: MIDIManager
    let destinationID: MIDIUniqueID

    init(midi: MIDIManager, destinationID: MIDIUniqueID) {
        self.midi = midi
        self.destinationID = destinationID
    }

    func send(_ message: MIDIEvent.Message, channel: UInt8, at hostTime: HostTime) {
        midi.send(UMPEncoder.word(channel: channel, message: message), to: destinationID, at: hostTime)
    }
}

/// The iPad's own piano: an `AVAudioUnitSampler` loaded with the bundled SoundFont.
@MainActor
final class SamplerOutput: MIDIOutput {
    let lookahead: TimeInterval = 0
    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()

    init?(soundBank url: URL) {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        do {
            try sampler.loadSoundBankInstrument(
                at: url, program: 0,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            try engine.start()
        } catch {
            debugLog("sampler failed: \(error)")
            return nil
        }
    }

    func send(_ message: MIDIEvent.Message, channel: UInt8, at hostTime: HostTime) {
        // The recording session may have changed the audio route or category under us.
        if !engine.isRunning { try? engine.start() }
        switch message {
        case let .noteOn(note, velocity): sampler.startNote(note, withVelocity: velocity, onChannel: channel)
        case let .noteOff(note, _): sampler.stopNote(note, onChannel: channel)
        case let .controlChange(controller, value):
            // Bank select would switch away from the piano; everything else (sustain, volume…) passes.
            guard controller != 0, controller != 32 else { return }
            sampler.sendController(controller, withValue: value, onChannel: channel)
        case .programChange: break // always the piano
        case let .channelPressure(pressure): sampler.sendPressure(pressure, onChannel: channel)
        case let .polyPressure(note, pressure): sampler.sendPressure(forKey: note, withValue: pressure, onChannel: channel)
        case let .pitchBend(value): sampler.sendPitchBend(value, onChannel: channel)
        }
    }
}
