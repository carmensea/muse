import AVFoundation
import CoreMIDI
import Foundation

/// Cuts a session down to a time range, either as a new session next to the original or in
/// place of it.
enum SessionTrimmer {
    enum SaveMode: Sendable, Hashable {
        /// Overwrite the original: same id, title and jam sesh.
        case replacingOriginal
        /// Keep the original and add the cut as a new session titled "<title> (trim)".
        case asNewSession
    }

    /// Cuts the audio file: `(source, destination, range in file seconds)`. `exportAudio` in the
    /// app; tests pass a fake.
    typealias AudioExporter = @Sendable (URL, URL, ClosedRange<TimeInterval>) async throws -> Void

    /// Trims `session` to `start...end` and saves the result to `store`, returning what was saved.
    ///
    /// As a new session, a failure deletes whatever was written for the new session. In place,
    /// the trimmed audio goes to a fresh file next to the original and `session.json` (written
    /// atomically) is only switched over once MIDI and audio are both ready, so a failure
    /// leaves the original session and its audio exactly as they were. The old audio file is
    /// removed only after the switch.
    @MainActor
    static func save(_ session: RecordingSession, from start: TimeInterval, to end: TimeInterval,
                     as mode: SaveMode, in store: any SessionStore,
                     exportAudio: AudioExporter = { try await SessionTrimmer.exportAudio(from: $0, to: $1, range: $2) })
        async throws -> RecordingSession {
        var trimmed = trim(session, from: start, to: end)
        let range = session.audio.flatMap { audioRange($0, start: start, end: end) }
        switch mode {
        case .asNewSession:
            do {
                if let audio = session.audio, let range {
                    let source = try store.directory(for: session.id).appending(path: audio.fileName)
                    let destination = try store.directory(for: trimmed.id).appending(path: audio.fileName)
                    try await exportAudio(source, destination, range)
                }
                try store.save(trimmed)
            } catch {
                try? store.delete(id: trimmed.id)
                throw error
            }
        case .replacingOriginal:
            trimmed.id = session.id
            trimmed.title = session.title
            let folder = try store.directory(for: session.id)
            var newAudioFile: URL?
            do {
                if let audio = session.audio, let range {
                    let fileName = "audio-\(UUID().uuidString).m4a"
                    let destination = folder.appending(path: fileName)
                    newAudioFile = destination
                    try await exportAudio(folder.appending(path: audio.fileName), destination, range)
                    trimmed.audio?.fileName = fileName
                }
                try store.save(trimmed) // The commit point: until here the original is untouched.
            } catch {
                if let newAudioFile { try? FileManager.default.removeItem(at: newAudioFile) }
                throw error
            }
            if let old = session.audio?.fileName, old != trimmed.audio?.fileName {
                try? FileManager.default.removeItem(at: folder.appending(path: old))
            }
        }
        return trimmed
    }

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

        /// Strikes again at time 0 whatever was sounding at the cut, so it carries into the copy.
        func restrikeHeld() {
            for pedal in pedals.sorted(by: { ($0.source, $0.channel) < ($1.source, $1.channel) }) {
                events.append(RecordedMIDIEvent(time: 0, sourceID: pedal.source, channel: pedal.channel,
                                                message: .controlChange(controller: MIDIController.sustain, value: 127)))
            }
            for (key, velocity) in held.sorted(by: { $0.key.note < $1.key.note }) {
                events.append(RecordedMIDIEvent(time: 0, sourceID: key.source, channel: key.channel,
                                                message: .noteOn(note: key.note, velocity: velocity)))
            }
        }
        for event in session.midiEvents.sorted(by: { $0.time < $1.time }) where event.time <= end {
            if event.time >= start, !openedAtStart {
                openedAtStart = true
                restrikeHeld()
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
        // Nothing happened inside the cut, so what was held through it was never struck again.
        if !openedAtStart { restrikeHeld() }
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
        if #available(iOS 18, *) {
            try await export.export(to: destination, as: .m4a)
        } else {
            export.outputURL = destination
            export.outputFileType = .m4a
            await export.export()
            if let error = export.error { throw error }
            guard export.status == .completed else { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
