import Foundation
import Testing
@testable import Muse

@MainActor
final class FakeOutput: MIDIOutput {
    struct Sent: Equatable { var channel: UInt8; var message: MIDIEvent.Message; var hostTime: HostTime }
    var lookahead: TimeInterval = 0
    var sent: [Sent] = []
    func send(_ message: MIDIEvent.Message, channel: UInt8, at hostTime: HostTime) {
        sent.append(Sent(channel: channel, message: message, hostTime: hostTime))
    }
}

@MainActor
struct PlaybackControllerTests {
    let output = FakeOutput()

    func makeController(events: [RecordedMIDIEvent], duration: TimeInterval, audio: AudioTrack? = nil) -> PlaybackController {
        let controller = PlaybackController(midi: nil) { [output] in output }
        let session = RecordingSession(title: "t", startedAt: .now, duration: duration, midiEvents: events, audio: audio)
        controller.load(session, directory: FileManager.default.temporaryDirectory)
        return controller
    }

    func event(_ time: Double, _ message: MIDIEvent.Message, channel: UInt8 = 0) -> RecordedMIDIEvent {
        RecordedMIDIEvent(time: time, sourceID: 1, channel: channel, message: message)
    }

    func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    @Test func playsEventsInOrderWithRecordedSpacing() async {
        let controller = makeController(events: [
            event(0.05, .noteOn(note: 60, velocity: 90)),
            event(0.15, .noteOff(note: 60, velocity: 0)),
            event(0.15, .noteOn(note: 64, velocity: 70), channel: 1),
            event(0.25, .noteOff(note: 64, velocity: 0), channel: 1),
        ], duration: 2)
        controller.play()
        #expect(controller.transport == .playing)
        await wait(0.5)
        #expect(output.sent.map(\.message) == [
            .noteOn(note: 60, velocity: 90), .noteOff(note: 60, velocity: 0),
            .noteOn(note: 64, velocity: 70), .noteOff(note: 64, velocity: 0),
        ])
        #expect(output.sent.map(\.channel) == [0, 0, 1, 1])
        let gap = HostClock.seconds(from: output.sent[0].hostTime, to: output.sent[3].hostTime)
        #expect(abs(gap - 0.2) < 0.005, "host timestamps carry the recorded spacing, got \(gap)")
        #expect(controller.position > 0.3)
        controller.stop()
    }

    @Test func pauseSilencesHeldNotesAndPedal() async {
        let controller = makeController(events: [
            event(0.0, .controlChange(controller: 64, value: 127)),
            event(0.0, .noteOn(note: 60, velocity: 90)),
            event(0.02, .noteOn(note: 48, velocity: 90), channel: 3),
            event(5.0, .noteOff(note: 60, velocity: 0)),
        ], duration: 6)
        controller.play()
        await wait(0.2)
        #expect(controller.notes.heldPitches == [60, 48], "staff shows what is sounding")
        controller.pause()
        #expect(controller.transport == .paused)
        #expect(controller.notes.soundingPitches.isEmpty, "staff clears on pause")
        let tail = Array(output.sent.suffix(4)).map { ($0.channel, $0.message) }
        #expect(tail.map(\.1) == [
            .noteOff(note: 60, velocity: 0), .noteOff(note: 48, velocity: 0),
            .controlChange(controller: 64, value: 0), .controlChange(controller: 64, value: 0),
        ])
        #expect(tail.map(\.0) == [0, 3, 0, 3])
        let position = controller.position
        await wait(0.1)
        #expect(controller.position == position)
        let count = output.sent.count
        controller.play()
        await wait(0.1)
        #expect(output.sent.count == count, "nothing re-sent: the held notes already passed")
        controller.stop()
    }

    @Test func seekSkipsPastEventsAndStopsAtEnd() async {
        let controller = makeController(events: [
            event(0.1, .noteOn(note: 60, velocity: 90)),
            event(0.5, .noteOn(note: 62, velocity: 90)),
            event(0.6, .noteOff(note: 62, velocity: 0)),
        ], duration: 0.8)
        controller.seek(to: 0.45)
        #expect(controller.transport == .paused)
        controller.play()
        await wait(0.6)
        let notes = output.sent.map(\.message).filter { if case .controlChange = $0 { false } else { true } }
        #expect(notes == [.noteOn(note: 62, velocity: 90), .noteOff(note: 62, velocity: 0)])
        #expect(output.sent.last?.message == .controlChange(controller: 64, value: 0), "end of session lifts the pedal")
        #expect(controller.transport == .stopped)
        #expect(controller.position == 0)
    }

    @Test func mutingMIDISilencesAndSkipsWhileKeepingPlace() async {
        let controller = makeController(events: [
            event(0.0, .noteOn(note: 60, velocity: 90)),
            event(0.1, .noteOn(note: 62, velocity: 90)),
            event(0.3, .noteOn(note: 64, velocity: 90)),
        ], duration: 2)
        controller.play()
        await wait(0.05)
        controller.isMIDIEnabled = false
        #expect(output.sent.map(\.message).contains(.noteOff(note: 60, velocity: 0)))
        await wait(0.15)
        #expect(controller.notes.heldPitches.contains(62), "keyboard keeps lighting up while muted")
        controller.isMIDIEnabled = true
        await wait(0.2)
        let notesOn = output.sent.compactMap { if case .noteOn(let n, _) = $0.message { n } else { nil } }
        #expect(notesOn == [60, 64], "62 fell in the muted window and is not replayed")
        controller.stop()
    }

    @Test func missingAudioFileIsReportedAndPlaybackStillWorks() async {
        let controller = makeController(
            events: [event(0.0, .noteOn(note: 60, velocity: 1)), event(0.05, .noteOff(note: 60, velocity: 0))],
            duration: 0.3,
            audio: AudioTrack(fileName: "does-not-exist.m4a", startOffset: 0, duration: 1, sampleRate: 48_000))
        #expect(controller.hasAudioFile == false)
        #expect(controller.statusMessage != nil)
        #expect(controller.duration == 1, "timeline covers the audio even if the file is gone")
        controller.play()
        await wait(0.2)
        #expect(output.sent.count == 2)
        controller.stop()
    }

    @Test func lookaheadSchedulesAheadOfNow() async {
        output.lookahead = 0.3
        let controller = makeController(events: [event(0.2, .noteOn(note: 60, velocity: 1))], duration: 1)
        controller.play()
        await wait(0.05)
        #expect(output.sent.count == 1)
        #expect(HostClock.seconds(from: HostClock.now(), to: output.sent[0].hostTime) > 0.05, "timestamp lies in the future")
        controller.stop()
    }
}
