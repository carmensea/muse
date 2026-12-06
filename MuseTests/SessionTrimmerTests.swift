import Foundation
import Testing
@testable import Muse

struct SessionTrimmerTests {
    func on(_ t: Double, _ n: UInt8, vel: UInt8 = 80) -> RecordedMIDIEvent { .init(time: t, sourceID: 1, channel: 0, message: .noteOn(note: n, velocity: vel)) }
    func off(_ t: Double, _ n: UInt8) -> RecordedMIDIEvent { .init(time: t, sourceID: 1, channel: 0, message: .noteOff(note: n, velocity: 0)) }
    func pedal(_ t: Double, _ v: UInt8) -> RecordedMIDIEvent { .init(time: t, sourceID: 1, channel: 0, message: .controlChange(controller: 64, value: v)) }

    @Test func shiftsEventsAndCarriesHeldNotesAcrossBothCuts() {
        let session = RecordingSession(title: "Take", startedAt: Date(timeIntervalSince1970: 1000), duration: 10, midiEvents: [
            on(0.5, 48, vel: 99), off(0.8, 48),            // before the cut: dropped
            pedal(1.0, 127), on(1.5, 60, vel: 70),         // pedal and C still down at the cut
            on(3.0, 64), off(3.5, 60), off(4.0, 64),       // inside
            pedal(5.0, 0), on(6.0, 67),                    // 67 still down at the end cut
            on(9.0, 72), off(9.5, 72),                     // after: dropped
        ])
        let trimmed = SessionTrimmer.trim(session, from: 2, to: 7)
        #expect(trimmed.midiEvents == [
            pedal(0, 127), on(0, 60, vel: 70),
            on(1.0, 64), off(1.5, 60), off(2.0, 64), pedal(3.0, 0), on(4.0, 67),
            .init(time: 5, sourceID: 1, channel: 0, message: .noteOff(note: 67, velocity: 64)),
        ])
        #expect(trimmed.duration == 5)
        #expect(trimmed.title == "Take (trim)")
        #expect(trimmed.startedAt == Date(timeIntervalSince1970: 1002))
        #expect(trimmed.id != session.id)
        #expect(trimmed.audio == nil)
    }

    @Test func keepsWhatIsHeldThroughACutWithNoEventsInIt() {
        let session = RecordingSession(title: "Take", startedAt: .now, duration: 25, midiEvents: [
            pedal(2, 127), on(2, 60), on(2, 64), off(20, 60), off(20, 64), pedal(20, 0),
        ])
        let trimmed = SessionTrimmer.trim(session, from: 5, to: 15)
        #expect(trimmed.midiEvents == [
            pedal(0, 127), on(0, 60), on(0, 64),
            .init(time: 10, sourceID: 1, channel: 0, message: .noteOff(note: 60, velocity: 64)),
            .init(time: 10, sourceID: 1, channel: 0, message: .noteOff(note: 64, velocity: 64)),
            pedal(10, 0),
        ])
    }

    @Test func audioMetadataFollowsTheCut() {
        let track = AudioTrack(fileName: "audio.m4a", startOffset: 1.0, duration: 8, sampleRate: 48_000)
        // Cut starts after the audio began: file slice 1...5, audio now starts at 0.
        #expect(SessionTrimmer.audioRange(track, start: 2, end: 6) == 1...5)
        let later = SessionTrimmer.trim(RecordingSession(title: "t", startedAt: .now, duration: 10, midiEvents: [], audio: track), from: 2, to: 6)
        #expect(later.audio == AudioTrack(fileName: "audio.m4a", startOffset: 0, duration: 4, sampleRate: 48_000))
        // Cut starts before the audio began: keep the offset gap.
        let earlier = SessionTrimmer.trim(RecordingSession(title: "t", startedAt: .now, duration: 10, midiEvents: [], audio: track), from: 0.5, to: 3)
        #expect(earlier.audio == AudioTrack(fileName: "audio.m4a", startOffset: 0.5, duration: 2, sampleRate: 48_000))
        // Cut entirely before the audio: no track.
        #expect(SessionTrimmer.audioRange(track, start: 0, end: 0.5) == nil)
    }
}
