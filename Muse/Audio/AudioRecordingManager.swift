import AVFoundation
import Observation

enum AudioRecordingError: LocalizedError {
    case permissionDenied
    case noInput
    case alreadyRecording

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Microphone access is off. Allow it in Settings › Privacy › Microphone."
        case .noInput: "No microphone is available."
        case .alreadyRecording: "A microphone recording is already running."
        }
    }
}

/// Records the microphone into an M4A file aligned to the session timeline.
///
/// Uses an `AVAudioEngine` input tap rather than `AVAudioRecorder` because only the tap
/// delivers `AVAudioTime` host-time stamps, which share a clock with CoreMIDI.
@MainActor
@Observable
final class AudioRecordingManager: AudioRecording {
    /// UserDefaults key for the user's on/off switch (default off). See `MicrophoneToggle`.
    nonisolated static let isEnabledKey = "recordMicrophone"

    private(set) var permission = AVAudioApplication.shared.recordPermission
    private(set) var isRecording = false
    /// The system ended the take early (call, lost input device, media services reset).
    /// `stop()` still returns what was captured before that.
    private(set) var isInterrupted = false
    private(set) var lastError: Error?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var writer: AudioTrackWriter?
    @ObservationIgnored private var timeline = SessionTimeline()
    @ObservationIgnored private var inputLatency: TimeInterval = 0
    @ObservationIgnored private var partialTrack: AudioTrack?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    func start(timeline: SessionTimeline, fileURL: URL) async throws {
        guard engine == nil else { throw AudioRecordingError.alreadyRecording }
        isInterrupted = false
        partialTrack = nil
        lastError = nil

        debugLog("mic permission before: \(permission.rawValue)")
        if permission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
            permission = AVAudioApplication.shared.recordPermission
        }
        guard permission == .granted else { throw AudioRecordingError.permissionDenied }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)

        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard session.isInputAvailable, format.sampleRate > 0, format.channelCount > 0 else {
            deactivateSession()
            throw AudioRecordingError.noInput
        }

        let writer = try AudioTrackWriter(fileURL: fileURL, format: format)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.makeTapBlock(writer: writer))
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            deactivateSession()
            throw error
        }

        self.engine = engine
        self.writer = writer
        self.timeline = timeline
        // shortcut: assumes the tap's timestamp lags the microphone by inputLatency plus one IO
        // buffer; verify against a MIDI click on a real iPad and adjust if the audio lands early.
        inputLatency = session.inputLatency + session.ioBufferDuration
        isRecording = true
        observeSystemEvents(session: session, engine: engine)
    }

    func stop() async throws -> AudioTrack? {
        if let partialTrack {
            self.partialTrack = nil
            return partialTrack
        }
        return tearDown()
    }

    // MARK: - Interruptions
    //
    // Any interruption or route change ends the take: resuming after a gap would silently push
    // every later sample out of line with the MIDI, so the journal keeps what it has instead.

    private func observeSystemEvents(session: AVAudioSession, engine: AVAudioEngine) {
        let center = NotificationCenter.default
        let endEarly: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.endEarly() }
        }
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if type == AVAudioSession.InterruptionType.began.rawValue { endEarly() }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { endEarly() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { _ in
                endEarly()
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
                endEarly()
            },
        ]
    }

    private func endEarly() {
        guard isRecording else { return }
        isInterrupted = true
        partialTrack = tearDown()
    }

    private func tearDown() -> AudioTrack? {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        let track = writer?.finish(timeline: timeline, inputLatency: inputLatency)
        lastError = writer?.lastError
        writer = nil
        isRecording = false
        deactivateSession()
        return track
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Built outside actor isolation so the audio thread can call it (see `MIDIManager`).
    nonisolated private static func makeTapBlock(writer: AudioTrackWriter) -> AVAudioNodeTapBlock {
        { buffer, time in writer.write(buffer, at: time) }
    }
}
