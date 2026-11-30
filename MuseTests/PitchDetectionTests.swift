import Foundation
import Testing
@testable import Muse

struct PitchDetectorTests {
    private let detector = PitchDetector(sampleRate: 48_000)

    /// Sum of `harmonics` partials with 1/n amplitude; one harmonic is a plain sine.
    private func tone(_ frequency: Float, amplitude: Float = 0.5, harmonics: Int = 1, count: Int = 2048) -> [Float] {
        (0..<count).map { i in
            let t = Float(i) / 48_000
            return (1...harmonics).reduce(0) { $0 + amplitude / Float($1) * sin(2 * .pi * frequency * Float($1) * t) }
        }
    }

    private func estimate(_ samples: [Float]) -> PitchDetector.Estimate? {
        samples.withUnsafeBufferPointer { detector.estimate($0) }
    }

    @Test(arguments: [Float](arrayLiteral: 110, 440, 1000))
    func detectsSineWithinOnePercent(frequency: Float) throws {
        let found = try #require(estimate(tone(frequency))).frequency
        #expect(abs(found - frequency) / frequency < 0.01)
    }

    @Test func detectsHarmonicRichToneWithoutOctaveError() throws {
        let found = try #require(estimate(tone(440, harmonics: 4))).frequency
        #expect(abs(found - 440) / 440 < 0.01)
    }

    @Test func silenceAndNoiseReturnNil() {
        #expect(estimate([Float](repeating: 0, count: 2048)) == nil)
        var state: UInt32 = 12_345
        let noise = (0..<2048).map { _ -> Float in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24) * 2 - 1
        }
        #expect(estimate(noise) == nil)
    }

    @Test func quietSineIsGated() {
        #expect(estimate(tone(440, amplitude: 0.005)) == nil)
    }

    @Test func levelIsRMS() throws {
        let level = try #require(estimate(tone(440, amplitude: 1))).level
        #expect(abs(level - 0.707) < 0.005)
    }
}

struct NoteTrackerTests {
    private let a4 = PitchDetector.Estimate(frequency: 440, level: 0.1)
    private let b4 = PitchDetector.Estimate(frequency: 494, level: 0.1)
    private let aSharp4 = PitchDetector.Estimate(frequency: 466, level: 0.1)

    private func heldA4() -> NoteTracker {
        var tracker = NoteTracker()
        for _ in 0..<tracker.onsetFrames { _ = tracker.process(a4) }
        return tracker
    }

    @Test func noteOnAfterOnsetFrames() {
        var tracker = NoteTracker()
        for _ in 1..<tracker.onsetFrames { #expect(tracker.process(a4).isEmpty) }
        #expect(tracker.process(a4) == [.noteOn(note: 69, velocity: NoteTracker.velocity(for: 0.1))])
        #expect(tracker.currentNote == 69)
    }

    @Test func oneFrameBlipIsIgnored() {
        var tracker = heldA4()
        #expect(tracker.process(aSharp4).isEmpty)
        for _ in 0..<10 { #expect(tracker.process(a4).isEmpty) }
    }

    @Test func sustainedNewPitchSwitchesOnce() {
        var tracker = heldA4()
        for _ in 1..<tracker.onsetFrames { #expect(tracker.process(b4).isEmpty) }
        #expect(tracker.process(b4) == [.noteOff(note: 69, velocity: 64), .noteOn(note: 71, velocity: NoteTracker.velocity(for: 0.1))])
        for _ in 0..<10 { #expect(tracker.process(b4).isEmpty) }
    }

    @Test func releaseAfterReleaseFrames() {
        var tracker = heldA4()
        for _ in 1..<tracker.releaseFrames { #expect(tracker.process(nil).isEmpty) }
        #expect(tracker.process(nil) == [.noteOff(note: 69, velocity: 64)])
        #expect(tracker.process(nil).isEmpty)
    }

    @Test func flushReleasesHeldNoteOnly() {
        var held = heldA4()
        #expect(held.flush() == [.noteOff(note: 69, velocity: 64)])
        #expect(held.flush().isEmpty)
        var idle = NoteTracker()
        #expect(idle.flush().isEmpty)
    }

    @Test func midiNoteMapping() {
        #expect(NoteTracker.midiNote(for: 440) == 69)
        #expect(NoteTracker.midiNote(for: 261.63) == 60)
    }

    @Test func velocityMapping() {
        #expect(NoteTracker.velocity(for: 1) == 120)
        #expect(NoteTracker.velocity(for: 0.01) == 30)
        var previous = NoteTracker.velocity(for: 0.01)
        for step in 1...20 {
            let next = NoteTracker.velocity(for: 0.01 * pow(100, Float(step) / 20))
            #expect(next >= previous)
            previous = next
        }
    }
}
