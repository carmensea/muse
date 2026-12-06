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
    /// Events of the current take so far, for the live scrolling staff. Empty when idle.
    private(set) var takeEvents: [RecordedMIDIEvent] = []
    /// Seconds into the current take, updated ~60 times a second while recording. 0 when idle.
    private(set) var position: TimeInterval = 0
    private(set) var lastSaved: RecordingSession?
    private(set) var errorMessage: String?
    /// The jam sesh new takes are filed in, or nil for loose takes at the top level.
    /// Read at Record, so changing it mid-take affects the next take.
    var jamSesh: JamSesh?

    @ObservationIgnored private let recorder = MIDIRecorder()
    @ObservationIgnored private let store: any SessionStore
    /// Asked at every Record, so a settings toggle takes effect on the next take.
    @ObservationIgnored private let audioProvider: @MainActor () -> (any AudioRecording)?
    @ObservationIgnored private var audio: (any AudioRecording)?
    @ObservationIgnored private var timeline: SessionTimeline?
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var takeJamSeshID: UUID?
    /// Resolves to true once the microphone is actually recording.
    @ObservationIgnored private var audioStart: Task<Bool, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init(store: any SessionStore, audio: @escaping @MainActor () -> (any AudioRecording)? = { nil }) {
        self.store = store
        self.audioProvider = audio
    }

    func handle(_ input: MIDIInput) {
        recorder.handle(input)
        if isRecording { takeEvents = recorder.events }
    }

    func start() {
        guard !isRecording else { return }
        let timeline = SessionTimeline()
        self.timeline = timeline
        sessionID = UUID()
        takeJamSeshID = jamSesh?.id
        errorMessage = nil
        recorder.start(timeline: timeline)
        startedAt = timeline.startedAt
        isRecording = true
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.position = timeline.offset(of: HostClock.now())
                try? await Task.sleep(for: .milliseconds(16))
            }
        }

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

    /// Keeps the active jam sesh's title current after it is renamed elsewhere.
    func jamSeshRenamed(_ renamed: JamSesh) {
        if jamSesh?.id == renamed.id { jamSesh = renamed }
    }

    /// Stops filing new takes in a jam sesh that was just deleted.
    func jamSeshDeleted(id: UUID) {
        if jamSesh?.id == id { jamSesh = nil }
        // A take in progress can't be deleted with its jam sesh, so it is kept as a loose recording.
        if takeJamSeshID == id { takeJamSeshID = nil }
    }

    func stop() async {
        guard isRecording, let timeline else { return }
        let stopHostTime = HostClock.now()
        let events = recorder.stop(at: stopHostTime)
        ticker?.cancel()
        ticker = nil
        isRecording = false
        startedAt = nil
        takeEvents = []
        position = 0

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
            audio: track,
            jamSeshID: takeJamSeshID
        )
        do {
            try store.save(session)
            lastSaved = session
        } catch {
            errorMessage = "Couldn't save session: \(error.localizedDescription)"
        }
    }
}
