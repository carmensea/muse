import Testing
@testable import Muse

struct PlaybackClockTests {
    let second = HostClock.ticks(fromSeconds: 1)

    @Test func positionFollowsHostClockWhileRunning() {
        var clock = PlaybackClock()
        clock.start(at: 10 * second)
        #expect(clock.position(at: 10 * second) == 0)
        #expect(abs(clock.position(at: 13 * second) - 3) < 1e-6)
        clock.pause(at: 13 * second)
        #expect(abs(clock.position(at: 99 * second) - 3) < 1e-6)
        clock.start(at: 20 * second)
        #expect(abs(clock.position(at: 21 * second) - 4) < 1e-6)
    }

    @Test func seekWhileRunningKeepsRunning() {
        var clock = PlaybackClock()
        clock.start(at: 10 * second)
        clock.seek(to: 30, at: 12 * second)
        #expect(clock.isRunning)
        #expect(abs(clock.position(at: 13 * second) - 31) < 1e-6)
        clock.seek(to: -5, at: 13 * second)
        #expect(abs(clock.position(at: 13 * second)) < 1e-6)
    }

    @Test func hostTimeForPositionIsAbsolute() {
        var clock = PlaybackClock()
        clock.start(at: 10 * second)
        let now = 12 * second
        #expect(abs(Int64(clock.hostTime(for: 2.5, now: now)) - Int64(now + second / 2)) <= 1)
        #expect(abs(Int64(clock.hostTime(for: 1.5, now: now)) - Int64(now - second / 2)) <= 1)
    }
}

struct MIDIPlaybackSchedulerTests {
    func event(_ time: Double, _ message: MIDIEvent.Message, channel: UInt8 = 0) -> RecordedMIDIEvent {
        RecordedMIDIEvent(time: time, sourceID: 1, channel: channel, message: message)
    }

    @Test func handsOutEachEventOnceInOrder() {
        var scheduler = MIDIPlaybackScheduler(events: [
            event(1.0, .noteOff(note: 60, velocity: 0)),
            event(0.5, .noteOn(note: 60, velocity: 90)),
            event(1.0, .noteOn(note: 60, velocity: 80)),   // re-strike at the same instant
            event(1.0, .noteOn(note: 64, velocity: 80), channel: 1),
        ])
        #expect(scheduler.due(upTo: 0.5).isEmpty)
        #expect(scheduler.due(upTo: 0.6).map(\.message) == [.noteOn(note: 60, velocity: 90)])
        #expect(scheduler.due(upTo: 0.9).isEmpty)
        let batch = scheduler.due(upTo: 1.1)
        #expect(batch.map(\.message) == [.noteOff(note: 60, velocity: 0), .noteOn(note: 60, velocity: 80), .noteOn(note: 64, velocity: 80)])
        #expect(scheduler.isFinished)
        #expect(scheduler.due(upTo: 5).isEmpty)
    }

    @Test func seekRepositions() {
        var scheduler = MIDIPlaybackScheduler(events: (0..<5).map { event(Double($0), .noteOn(note: 60, velocity: 1)) })
        scheduler.seek(to: 2.5)
        #expect(scheduler.due(upTo: 10).map(\.time) == [3, 4])
        scheduler.seek(to: 0)
        #expect(scheduler.due(upTo: 0.5).map(\.time) == [0])
        scheduler.seek(to: 100)
        #expect(scheduler.isFinished)
    }
}

struct MIDICleanupTests {
    @Test func silencesHeldAndSustainedNotesAndLiftsPedals() {
        var state = LiveNoteState()
        func apply(_ message: MIDIEvent.Message, channel: UInt8 = 0) {
            state.apply(MIDIEvent(hostTime: 0, sourceID: 1, channel: channel, message: message))
        }
        apply(.controlChange(controller: 64, value: 127))
        apply(.noteOn(note: 60, velocity: 90))
        apply(.noteOff(note: 60, velocity: 0))          // sustained by the pedal
        apply(.noteOn(note: 67, velocity: 90))          // held
        apply(.noteOn(note: 40, velocity: 90), channel: 2)
        let items = MIDICleanup.messages(for: state, channels: [5])
        #expect(items == [
            .init(channel: 0, message: .noteOff(note: 60, velocity: 0)),
            .init(channel: 0, message: .noteOff(note: 67, velocity: 0)),
            .init(channel: 2, message: .noteOff(note: 40, velocity: 0)),
            .init(channel: 0, message: .controlChange(controller: 64, value: 0)),
            .init(channel: 2, message: .controlChange(controller: 64, value: 0)),
            .init(channel: 5, message: .controlChange(controller: 64, value: 0)),
        ])
    }

    @Test func nothingSoundingStillLiftsUsedPedals() {
        #expect(MIDICleanup.messages(for: LiveNoteState(), channels: [])
            .isEmpty)
        #expect(MIDICleanup.messages(for: LiveNoteState(), channels: [3])
            == [.init(channel: 3, message: .controlChange(controller: 64, value: 0))])
    }
}

struct UMPEncoderTests {
    @Test func roundTripsEveryChannelVoiceMessage() {
        let messages: [MIDIEvent.Message] = [
            .noteOn(note: 60, velocity: 100), .noteOff(note: 60, velocity: 64), .noteOff(note: 61, velocity: 0),
            .controlChange(controller: 64, value: 127), .programChange(program: 5),
            .channelPressure(pressure: 33), .polyPressure(note: 70, pressure: 9), .pitchBend(value: 8192), .pitchBend(value: 16383),
        ]
        for channel: UInt8 in [0, 9, 15] {
            for message in messages {
                let word = UMPEncoder.word(channel: channel, message: message)
                let parsed = UMPParser.parse([word], hostTime: 1, sourceID: 1)
                #expect(parsed.count == 1)
                #expect(parsed.first?.channel == channel)
                #expect(parsed.first?.message == message, "\(message) on channel \(channel)")
            }
        }
    }
}
