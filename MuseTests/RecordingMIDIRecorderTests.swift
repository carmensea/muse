import CoreMIDI
import Testing
@testable import Muse

@MainActor
struct RecordingMIDIRecorderTests {
    private let start: HostTime = 1_000_000
    private let timeline: SessionTimeline
    private let recorder = MIDIRecorder()

    init() {
        timeline = SessionTimeline(startHostTime: start, startedAt: .now)
    }

    private func send(_ message: MIDIEvent.Message, at ticks: HostTime, channel: UInt8 = 0, source: MIDIUniqueID = 1) {
        recorder.handle(.event(MIDIEvent(hostTime: start + ticks, sourceID: source, channel: channel, message: message)))
    }

    @Test func preservesEveryEventAndRelativeTiming() {
        recorder.start(timeline: timeline)
        send(.noteOn(note: 60, velocity: 100), at: 0)
        send(.controlChange(controller: 64, value: 127), at: 300)
        send(.pitchBend(value: 9000), at: 450)
        send(.noteOff(note: 60, velocity: 0), at: 1000)
        send(.controlChange(controller: 64, value: 0), at: 1500)
        let events = recorder.stop(at: start + 2000)

        #expect(events.map(\.message) == [
            .noteOn(note: 60, velocity: 100),
            .controlChange(controller: 64, value: 127),
            .pitchBend(value: 9000),
            .noteOff(note: 60, velocity: 0),
            .controlChange(controller: 64, value: 0),
        ])
        #expect(events.map(\.time) == [0, 300, 450, 1000, 1500].map { timeline.offset(of: start + $0) })
    }

    @Test func ignoresInputWhenIdle() {
        send(.noteOn(note: 60, velocity: 100), at: 0)
        #expect(recorder.events.isEmpty)
        #expect(recorder.stop(at: start + 10).isEmpty)
    }

    @Test func stopClosesHeldNotesAndPedals() {
        recorder.start(timeline: timeline)
        send(.controlChange(controller: 64, value: 127), at: 0)
        send(.noteOn(note: 60, velocity: 100), at: 10)
        send(.noteOn(note: 64, velocity: 100), at: 20, channel: 1)
        send(.noteOn(note: 67, velocity: 100), at: 30)
        send(.noteOff(note: 67, velocity: 0), at: 40)
        let events = recorder.stop(at: start + 500)

        let added = events.dropFirst(5)
        #expect(added.allSatisfy { $0.time == timeline.offset(of: start + 500) })
        #expect(Array(added.map { ($0.channel, $0.message) }.map { "\($0.0) \($0.1)" }) == [
            "0 noteOff(note: 60, velocity: 0)",
            "0 controlChange(controller: 64, value: 0)",
            "1 noteOff(note: 64, velocity: 0)",
        ])
        #expect(!recorder.isRecording)
    }

    @Test func sourceRemovedClosesOnlyThatSource() {
        recorder.start(timeline: timeline)
        send(.noteOn(note: 60, velocity: 100), at: 0, source: 1)
        send(.controlChange(controller: 64, value: 100), at: 0, source: 1)
        send(.noteOn(note: 62, velocity: 100), at: 0, source: 2)
        recorder.handle(.sourceRemoved(sourceID: 1, hostTime: start + 100))

        #expect(recorder.events.count == 5)
        #expect(recorder.events[3] == RecordedMIDIEvent(time: timeline.offset(of: start + 100), sourceID: 1, channel: 0,
                                                        message: .noteOff(note: 60, velocity: 0)))
        #expect(recorder.events[4].message == .controlChange(controller: 64, value: 0))

        let events = recorder.stop(at: start + 200)
        #expect(events.count == 6)
        #expect(events.last == RecordedMIDIEvent(time: timeline.offset(of: start + 200), sourceID: 2, channel: 0,
                                                 message: .noteOff(note: 62, velocity: 0)))
    }

    @Test func startClearsPreviousTake() {
        recorder.start(timeline: timeline)
        send(.noteOn(note: 60, velocity: 100), at: 0)
        _ = recorder.stop(at: start + 10)
        recorder.start(timeline: timeline)
        #expect(recorder.stop(at: start + 20).isEmpty)
    }
}
