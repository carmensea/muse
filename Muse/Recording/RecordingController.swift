import Foundation
import Observation

/// Record/Stop for one session: runs the MIDI recorder, optionally the microphone, and saves
/// the result. Register it as a `MIDIInputHandler` so it sees the same stream as the live view.
///
/// MIDI is never lost: if the microphone fails to start or stop, the session is still saved
/// without audio and the problem is shown in `errorMessage`.
@MainActor
@Observable
final class RecordingController: MIDIInputHandler {
    private(set) var isRecording = false
    /// Wall-clock start of the current take, for an elapsed-time display.
    private(set) var startedAt: Date?
    private(set) var lastSaved: RecordingSession?
    private(set) var errorMessage: String?

    @ObservationIgnored private let recorder = MIDIRecorder()
    @ObservationIgnored private let store: any SessionStore
    /// Asked at every Record, so a settings toggle takes effect on the next take.
    @ObservationIgnored private let audioProvider: @MainActor () -> (any AudioRecording)?
    @ObservationIgnored private var audio: (any AudioRecording)?
    @ObservationIgnored private var timeline: SessionTimeline?
    @ObservationIgnored private var sessionID = UUID()
    /// Resolves to true once the microphone is actually recording.
    @ObservationIgnored private var audioStart: Task<Bool, Never>?

    init(store: any SessionStore, audio: @escaping @MainActor () -> (any AudioRecording)? = { nil }) {
        self.store = store
        self.audioProvider = audio
    }

    func handle(_ input: MIDIInput) {
        recorder.handle(input)
    }

    func start() {
        guard !isRecording else { return }
        let timeline = SessionTimeline()
        self.timeline = timeline
        sessionID = UUID()
        errorMessage = nil
        recorder.start(timeline: timeline)
        startedAt = timeline.startedAt
        isRecording = true

        audio = audioProvider()
        debugLog("Record: microphone \(audio == nil ? "off" : "on")")
        guard let audio else { return }
        let id = sessionID
        audioStart = Task {
            do {
                let fileURL = try self.store.directory(for: id).appending(path: "audio.m4a")
                try await audio.start(timeline: timeline, fileURL: fileURL)
                debugLog("microphone started")
                return true
            } catch {
                debugLog("microphone failed: \(error)")
                self.errorMessage = "Recording MIDI only. Microphone unavailable: \(error.localizedDescription)"
                return false
            }
        }
    }

    func stop() async {
        guard isRecording, let timeline else { return }
        let stopHostTime = HostClock.now()
        let events = recorder.stop(at: stopHostTime)
        isRecording = false
        startedAt = nil

        var track: AudioTrack?
        if let audio, await audioStart?.value == true {
            do {
                track = try await audio.stop()
            } catch {
                errorMessage = "Saved MIDI only. Audio failed: \(error.localizedDescription)"
            }
        }
        audioStart = nil

        let session = RecordingSession(
            id: sessionID,
            title: timeline.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()),
            startedAt: timeline.startedAt,
            duration: timeline.offset(of: stopHostTime),
            midiEvents: events,
            audio: track
        )
        do {
            try store.save(session)
            lastSaved = session
        } catch {
            errorMessage = "Couldn't save session: \(error.localizedDescription)"
        }
    }
}
