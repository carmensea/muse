import CoreMIDI
import Foundation

/// Captures the live MIDI stream onto a `SessionTimeline`. Every channel-voice event is kept
/// as-is (nothing quantized or filtered); the only events it adds are the Note Offs and
/// pedal-ups needed so a session never ends with notes hanging.
@MainActor
final class MIDIRecorder: MIDIInputHandler {
    private struct Voice: Hashable {
        var sourceID: MIDIUniqueID
        var channel: UInt8
    }

    private(set) var timeline: SessionTimeline?
    private(set) var events: [RecordedMIDIEvent] = []
    private var heldNotes: [Voice: Set<UInt8>] = [:]
    private var pedalsDown: Set<Voice> = []

    var isRecording: Bool { timeline != nil }

    func start(timeline: SessionTimeline) {
        self.timeline = timeline
        events = []
        heldNotes = [:]
        pedalsDown = []
    }

    func handle(_ input: MIDIInput) {
        guard let timeline else { return }
        switch input {
        case .event(let event):
            events.append(RecordedMIDIEvent(event, timeline: timeline))
            track(event)
        case let .sourceRemoved(sourceID, hostTime):
            release(at: timeline.offset(of: hostTime)) { $0.sourceID == sourceID }
        }
    }

    /// Closes anything still sounding at `hostTime` and returns the whole take.
    func stop(at hostTime: HostTime) -> [RecordedMIDIEvent] {
        guard let timeline else { return [] }
        release(at: timeline.offset(of: hostTime)) { _ in true }
        self.timeline = nil
        defer { events = [] }
        return events
    }

    private func track(_ event: MIDIEvent) {
        let voice = Voice(sourceID: event.sourceID, channel: event.channel)
        switch event.message {
        case .noteOn(let note, _):
            heldNotes[voice, default: []].insert(note)
        case .noteOff(let note, _):
            heldNotes[voice]?.remove(note)
        case .controlChange(MIDIController.sustain, let value):
            if MIDIController.isPedalDown(value) { pedalsDown.insert(voice) } else { pedalsDown.remove(voice) }
        case .controlChange(MIDIController.allNotesOff, _), .controlChange(MIDIController.allSoundOff, _):
            heldNotes[voice] = nil
        default:
            break
        }
    }

    private func release(at time: TimeInterval, where matches: (Voice) -> Bool) {
        let voices = Set(heldNotes.keys).union(pedalsDown).filter(matches)
            .sorted { ($0.sourceID, $0.channel) < ($1.sourceID, $1.channel) }
        for voice in voices {
            for note in (heldNotes.removeValue(forKey: voice) ?? []).sorted() {
                events.append(RecordedMIDIEvent(time: time, sourceID: voice.sourceID, channel: voice.channel,
                                                message: .noteOff(note: note, velocity: 0)))
            }
            if pedalsDown.remove(voice) != nil {
                events.append(RecordedMIDIEvent(time: time, sourceID: voice.sourceID, channel: voice.channel,
                                                message: .controlChange(controller: MIDIController.sustain, value: 0)))
            }
        }
    }
}
