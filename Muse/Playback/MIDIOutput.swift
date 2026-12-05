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

/// The iPad's own piano: an `AVAudioUnitSampler` loaded with a bundled SoundFont.
@MainActor
final class SamplerOutput: MIDIOutput {
    /// A SoundFont in the app bundle and which preset in it is the piano.
    struct SoundBank {
        let resource: String
        /// SoundFont preset number (GM program 1, Acoustic Grand Piano, is 0).
        let program: UInt8
        /// SoundFont bank number. The sampler addresses SoundFont melodic banks as
        /// MSB `kAUSampler_DefaultMelodicBankMSB` with the bank number in the LSB.
        let bank: UInt8
    }

    /// Tried in order; the first that is bundled and loads wins.
    static let pianos: [SoundBank] = [
        // FreePats YDP Grand Piano (Yamaha Disklavier Pro, 5 velocity layers), CC BY 3.0:
        // see YDP-GrandPiano-LICENSE.txt. Its only preset is "Grand Piano", bank 0 program 0.
        SoundBank(resource: "YDP-GrandPiano", program: 0, bank: 0),
        // General MIDI fallback; preset 0:0 is its Grand Piano.
        SoundBank(resource: "GeneralUser-GS", program: 0, bank: 0),
    ]

    /// The best bundled piano that loads, or nil if none does.
    static func bundledPiano(in bundle: Bundle = .main) -> SamplerOutput? {
        for bank in pianos {
            guard let url = bundle.url(forResource: bank.resource, withExtension: "sf2") else {
                debugLog("sampler: \(bank.resource).sf2 not bundled")
                continue
            }
            if let output = SamplerOutput(soundBank: url, program: bank.program, bank: bank.bank) {
                debugLog("sampler: loaded \(bank.resource).sf2")
                return output
            }
        }
        return nil
    }

    let lookahead: TimeInterval = 0
    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()

    init?(soundBank url: URL, program: UInt8 = 0, bank: UInt8 = 0) {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        do {
            try sampler.loadSoundBankInstrument(
                at: url, program: program,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: bank)
            try engine.start()
        } catch {
            debugLog("sampler failed to load \(url.lastPathComponent): \(error)")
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
