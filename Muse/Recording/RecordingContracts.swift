import CoreMIDI
import Foundation

// Shared contracts between the MIDI recorder, the microphone recorder and the session store.
// Owned by the integration branch. Feature branches implement these types; they do not edit them.
//
// Timeline model
// --------------
// There is one clock: Mach host time (`HostTime`, mach_absolute_time ticks). CoreMIDI stamps
// every packet with it and AVFoundation exposes it as `AVAudioTime.hostTime`. A recording
// session fixes `startHostTime` when the user taps Record. Every stored time is then a
// `TimeInterval` in seconds from that instant, so the data stays meaningful after a reboot
// (host ticks do not).
//
// MIDI:  event time = SessionTimeline.offset(of: event.hostTime)
// Audio: the recorder notes the host time of the first captured sample (from the first
//        `AVAudioPCMBuffer`'s `AVAudioTime`, minus the input node's latency) and stores it as
//        `AudioTrack.startOffset`. Playback aligns sample 0 of the file to that offset.

/// The per-session clock. Created once by whoever starts the recording and handed to every
/// participant so they all measure from the same instant.
struct SessionTimeline: Sendable, Hashable {
    let startHostTime: HostTime
    let startedAt: Date

    init(startHostTime: HostTime = HostClock.now(), startedAt: Date = .now) {
        self.startHostTime = startHostTime
        self.startedAt = startedAt
    }

    /// Seconds from the session start to `hostTime`. Negative if `hostTime` is earlier.
    func offset(of hostTime: HostTime) -> TimeInterval {
        HostClock.seconds(from: startHostTime, to: hostTime)
    }
}

/// A `MIDIEvent` re-based onto the session timeline. Raw values are kept; nothing is quantized.
struct RecordedMIDIEvent: Sendable, Hashable, Codable {
    /// Seconds since the session started.
    var time: TimeInterval
    var sourceID: MIDIUniqueID
    /// 0-based channel, as in `MIDIEvent`.
    var channel: UInt8
    var message: MIDIEvent.Message

    init(_ event: MIDIEvent, timeline: SessionTimeline) {
        time = timeline.offset(of: event.hostTime)
        sourceID = event.sourceID
        channel = event.channel
        message = event.message
    }

    init(time: TimeInterval, sourceID: MIDIUniqueID, channel: UInt8, message: MIDIEvent.Message) {
        self.time = time
        self.sourceID = sourceID
        self.channel = channel
        self.message = message
    }
}

/// Metadata for a session's microphone recording.
struct AudioTrack: Sendable, Hashable, Codable {
    /// File name inside the session's directory (see `SessionStore.directory(for:)`), e.g. "audio.m4a".
    var fileName: String
    /// Session-timeline time of the file's first sample.
    var startOffset: TimeInterval
    var duration: TimeInterval
    var sampleRate: Double
}

/// One captured idea: everything that was played between Record and Stop.
struct RecordingSession: Identifiable, Sendable, Hashable, Codable {
    static let currentFormatVersion = 1

    var id: UUID
    var formatVersion: Int
    var title: String
    var startedAt: Date
    /// Seconds from Record to Stop.
    var duration: TimeInterval
    /// In arrival order, including note, pedal (CC) and other channel-voice events.
    var midiEvents: [RecordedMIDIEvent]
    var audio: AudioTrack?

    init(id: UUID = UUID(), title: String, startedAt: Date, duration: TimeInterval,
         midiEvents: [RecordedMIDIEvent], audio: AudioTrack? = nil) {
        self.id = id
        self.formatVersion = Self.currentFormatVersion
        self.title = title
        self.startedAt = startedAt
        self.duration = duration
        self.midiEvents = midiEvents
        self.audio = audio
    }
}

/// Local persistence for sessions. Implemented on the persistence branch as a file-based store.
@MainActor
protocol SessionStore: AnyObject {
    /// Newest first.
    func list() throws -> [RecordingSession]
    func load(id: UUID) throws -> RecordingSession
    func save(_ session: RecordingSession) throws
    func delete(id: UUID) throws
    /// Directory where a session's files live. Created if needed. Audio files go here.
    func directory(for id: UUID) throws -> URL
}

/// Receives the live MIDI stream. `AppModel` fans the single-consumer `MIDIManager.inputs`
/// stream out to every handler (the live display and, when recording, the MIDI recorder).
@MainActor
protocol MIDIInputHandler: AnyObject {
    func handle(_ input: MIDIInput)
}

/// Optional microphone capture that runs alongside MIDI recording. Implemented on the
/// microphone branch. The recording controller calls it as `any AudioRecording?` and must
/// work when it is nil or when `start` throws (no permission, no input, interrupted).
@MainActor
protocol AudioRecording: AnyObject {
    /// Begins writing an M4A file at `fileURL`, aligned to `timeline`.
    func start(timeline: SessionTimeline, fileURL: URL) async throws
    /// Finishes the file and returns its metadata. Returns nil if nothing usable was captured.
    func stop() async throws -> AudioTrack?
}
