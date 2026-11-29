import Foundation
import Testing
@testable import Muse

struct RecordingContractsTests {
    @Test func midiEventIsRebasedOntoSessionTimeline() {
        let timeline = SessionTimeline(startHostTime: 1_000_000, startedAt: .now)
        let event = MIDIEvent(hostTime: 1_000_000, sourceID: 7, channel: 2, message: .noteOn(note: 60, velocity: 100))
        let recorded = RecordedMIDIEvent(event, timeline: timeline)
        #expect(recorded.time == 0)
        #expect(recorded.sourceID == 7)
        #expect(recorded.channel == 2)
        #expect(recorded.message == .noteOn(note: 60, velocity: 100))
        #expect(timeline.offset(of: 999_000) < 0)
    }

    @Test func sessionRoundTripsThroughJSON() throws {
        let session = RecordingSession(
            title: "Idea",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            duration: 12.5,
            midiEvents: [
                RecordedMIDIEvent(time: 0.1, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 90)),
                RecordedMIDIEvent(time: 0.2, sourceID: 1, channel: 0, message: .controlChange(controller: 64, value: 127)),
                RecordedMIDIEvent(time: 0.9, sourceID: 1, channel: 0, message: .noteOff(note: 60, velocity: 0)),
            ],
            audio: AudioTrack(fileName: "audio.m4a", startOffset: 0.03, duration: 12.4, sampleRate: 48_000)
        )
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: data)
        #expect(decoded == session)
        #expect(decoded.formatVersion == RecordingSession.currentFormatVersion)
    }
}
