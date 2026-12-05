import AVFoundation
import CoreMIDI
import Foundation

/// Cuts a session down to a time range as a new session, leaving the original untouched.
enum SessionTrimmer {
    /// MIDI and metadata of `session` between `start` and `end`, re-based so `start` is time 0.
    /// Notes and pedals already down at `start` are struck again at 0; anything still down at
    /// `end` is released there. The audio track's metadata is adjusted; `exportAudio` cuts the file.
    static func trim(_ session: RecordingSession, from start: TimeInterval, to end: TimeInterval) -> RecordingSession {
        struct Key: Hashable { var source: MIDIUniqueID; var channel: UInt8; var note: UInt8 }
        struct Pedal: Hashable { var source: MIDIUniqueID; var channel: UInt8 }
        var held: [Key: UInt8] = [:]
        var pedals: Set<Pedal> = []
        var events: [RecordedMIDIEvent] = []
        var openedAtStart = false

        for event in session.midiEvents.sorted(by: { $0.time < $1.time }) where event.time <= end {
            if event.time >= start, !openedAtStart {
                // Carry what was sounding at the cut into the copy.
                openedAtStart = true
                for pedal in pedals.sorted(by: { ($0.source, $0.channel) < ($1.source, $1.channel) }) {
                    events.append(RecordedMIDIEvent(time: 0, sourceID: pedal.source, channel: pedal.channel,
                                                    message: .controlChange(controller: MIDIController.sustain, value: 127)))
                }
                for (key, velocity) in held.sorted(by: { $0.key.note < $1.key.note }) {
                    events.append(RecordedMIDIEvent(time: 0, sourceID: key.source, channel: key.channel,
                                                    message: .noteOn(note: key.note, velocity: velocity)))
                }
            }
            switch event.message {
            case let .noteOn(note, velocity):
                held[Key(source: event.sourceID, channel: event.channel, note: note)] = velocity
            case let .noteOff(note, _):
                held[Key(source: event.sourceID, channel: event.channel, note: note)] = nil
            case let .controlChange(controller, value) where controller == MIDIController.sustain:
                let pedal = Pedal(source: event.sourceID, channel: event.channel)
                if value >= 64 { pedals.insert(pedal) } else { pedals.remove(pedal) }
            default:
                break
            }
            if event.time >= start {
                var copy = event
                copy.time = event.time - start
                events.append(copy)
            }
        }
        let length = end - start
        for key in held.keys.sorted(by: { $0.note < $1.note }) {
            events.append(RecordedMIDIEvent(time: length, sourceID: key.source, channel: key.channel,
                                            message: .noteOff(note: key.note, velocity: 64)))
        }
        for pedal in pedals {
            events.append(RecordedMIDIEvent(time: length, sourceID: pedal.source, channel: pedal.channel,
                                            message: .controlChange(controller: MIDIController.sustain, value: 0)))
        }

        var audio: AudioTrack?
        if let track = session.audio, let range = audioRange(track, start: start, end: end) {
            audio = AudioTrack(fileName: track.fileName, startOffset: max(0, track.startOffset - start),
                               duration: range.upperBound - range.lowerBound, sampleRate: track.sampleRate)
        }
        return RecordingSession(title: session.title + " (trim)", startedAt: session.startedAt + start,
                                duration: length, midiEvents: events, audio: audio,
                                jamSeshID: session.jamSeshID)
    }

    /// The slice of the audio file (in file seconds) that falls inside the cut, or nil if none does.
    static func audioRange(_ track: AudioTrack, start: TimeInterval, end: TimeInterval) -> ClosedRange<TimeInterval>? {
        let lower = max(0, start - track.startOffset)
        let upper = min(track.duration, end - track.startOffset)
        return lower < upper ? lower...upper : nil
    }

    /// Re-encodes the `range` of `source` into `destination` as AAC M4A.
    static func exportAudio(from source: URL, to destination: URL, range: ClosedRange<TimeInterval>) async throws {
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetAppleM4A) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        export.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 48_000),
                                       end: CMTime(seconds: range.upperBound, preferredTimescale: 48_000))
        try? FileManager.default.removeItem(at: destination)
        try await export.export(to: destination, as: .m4a)
    }
}
