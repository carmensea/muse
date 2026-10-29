import CoreMIDI
import Foundation
import Observation

/// Generates MIDI events without hardware, through the same stream as a real keyboard.
///
/// Everything downstream (live display, and later recording) can't tell the difference,
/// which is what lets us test UI and recording logic in the Simulator.
@MainActor
@Observable
final class MIDISimulator {
    /// Reserved source ID for simulated events. Real CoreMIDI unique IDs are effectively random
    /// 32-bit values, so a collision is very unlikely.
    nonisolated static let sourceID: MIDIUniqueID = -1

    private(set) var isSustainDown = false
    private(set) var isPerforming = false

    @ObservationIgnored private let send: @MainActor (MIDIInput) -> Void
    @ObservationIgnored private var pressed: Set<UInt8> = []
    @ObservationIgnored private var performance: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(send: @escaping @MainActor (MIDIInput) -> Void) {
        self.send = send
    }

    // MARK: - Single events

    func noteOn(_ note: UInt8, velocity: UInt8 = 90) {
        pressed.insert(note)
        emit(.noteOn(note: note, velocity: velocity))
    }

    func noteOff(_ note: UInt8) {
        pressed.remove(note)
        emit(.noteOff(note: note, velocity: 64))
    }

    /// Sends a Note On with velocity 0, the way many keyboards signal a release.
    func zeroVelocityNoteOff(_ note: UInt8) {
        pressed.remove(note)
        // A Note On with velocity 0 is decoded to .noteOff by UMPParser; run the real decoder
        // so this path is exercised end to end.
        let word: UInt32 = 0x2090_0000 | (UInt32(note) << 8)
        if let (channel, message) = UMPParser.decodeMIDI1ChannelVoice(word) {
            send(.event(MIDIEvent(hostTime: HostClock.now(), sourceID: Self.sourceID, channel: channel, message: message)))
        }
    }

    func setSustain(_ down: Bool) {
        isSustainDown = down
        emit(.controlChange(controller: MIDIController.sustain, value: down ? 127 : 0))
    }

    /// Simulates the cable being pulled while notes may be held.
    func simulateDisconnect() {
        cancelPerformance()
        pressed.removeAll()
        isSustainDown = false
        send(.sourceRemoved(sourceID: Self.sourceID, hostTime: HostClock.now()))
    }

    func releaseAll() {
        for note in pressed { noteOff(note) }
        if isSustainDown { setSustain(false) }
    }

    // MARK: - Scripted performances

    /// Cmaj7 → Am7 → Fmaj7 → G, legato with slightly rolled, overlapping chords.
    func playProgression() {
        perform { sim in
            let chords: [[UInt8]] = [[48, 52, 55, 59], [45, 48, 52, 55], [41, 45, 48, 52], [43, 47, 50]]
            var previous: [UInt8] = []
            for chord in chords {
                // Common tones are released and re-struck, as a pianist would.
                for note in previous where chord.contains(note) { sim.noteOff(note) }
                for note in chord {
                    sim.noteOn(note, velocity: UInt8.random(in: 70...100))
                    try await Task.sleep(for: .milliseconds(12))
                }
                try await Task.sleep(for: .milliseconds(40)) // overlap with the previous chord
                for note in previous where !chord.contains(note) { sim.noteOff(note) }
                previous = chord
                try await Task.sleep(for: .milliseconds(900))
            }
            for note in previous { sim.noteOff(note) }
        }
    }

    /// The same key struck 16 times quickly, alternating Note Off styles.
    func playRapidRepeats() {
        perform { sim in
            for index in 0..<16 {
                sim.noteOn(64, velocity: 100)
                try await Task.sleep(for: .milliseconds(35))
                if index.isMultiple(of: 2) { sim.noteOff(64) } else { sim.zeroVelocityNoteOff(64) }
                try await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    /// Pedal down, a staccato arpeggio that keeps ringing, then pedal up.
    func playSustainedArpeggio() {
        perform { sim in
            sim.setSustain(true)
            for note: UInt8 in [36, 43, 48, 52, 55, 60, 64, 67] {
                sim.noteOn(note, velocity: 80)
                try await Task.sleep(for: .milliseconds(90))
                sim.noteOff(note)
                try await Task.sleep(for: .milliseconds(60))
            }
            try await Task.sleep(for: .milliseconds(1200))
            sim.setSustain(false)
        }
    }

    func stopPerformance() {
        cancelPerformance()
        releaseAll()
    }

    // MARK: - Private

    private func cancelPerformance() {
        generation += 1
        performance?.cancel()
        performance = nil
        isPerforming = false
    }

    private func perform(_ script: @escaping @MainActor (MIDISimulator) async throws -> Void) {
        cancelPerformance()
        releaseAll()
        let current = generation
        isPerforming = true
        performance = Task { [weak self] in
            guard let self else { return }
            try? await script(self)
            // A cancelled script wakes up later; only clean up if no newer one has started.
            guard self.generation == current else { return }
            self.releaseAll()
            self.isPerforming = false
            self.performance = nil
        }
    }

    private func emit(_ message: MIDIEvent.Message) {
        send(.event(MIDIEvent(hostTime: HostClock.now(), sourceID: Self.sourceID, channel: 0, message: message)))
    }
}
