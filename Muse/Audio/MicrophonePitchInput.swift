import AVFoundation
import CoreMIDI
import Observation

/// Listens to the microphone and turns the loudest single pitch into MIDI notes, injected into
/// the same stream a hardware keyboard feeds. Everything downstream (staff, log, recording)
/// treats it like any other source.
///
/// Monophonic only: one note at a time (voice, flute, a single piano line). Chords give one
/// note or nothing.
@MainActor
@Observable
final class MicrophonePitchInput {
    nonisolated static let sourceID: MIDIUniqueID = -2

    private(set) var isListening = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let send: @Sendable (MIDIInput) -> Void
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var pipeline: Pipeline?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(send: @escaping @Sendable (MIDIInput) -> Void) {
        self.send = send
    }

    func start() async {
        guard engine == nil else { return }
        errorMessage = nil
        if AVAudioApplication.shared.recordPermission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
        }
        guard !Task.isCancelled else { return } // mode changed while the permission prompt was up
        guard AVAudioApplication.shared.recordPermission == .granted else {
            errorMessage = AudioRecordingError.permissionDenied.localizedDescription
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            // shortcut: a second engine on the input alongside AudioRecordingManager's; works on
            // iOS but share one engine if the device ever refuses the second tap.
            let engine = AVAudioEngine()
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard session.isInputAvailable, format.sampleRate > 0 else { throw AudioRecordingError.noInput }
            let pipeline = Pipeline(sampleRate: format.sampleRate, send: send)
            engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format, block: Self.makeTapBlock(pipeline))
            try engine.start()
            self.engine = engine
            self.pipeline = pipeline
            isListening = true
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                // Route changed (headset plugged, etc.); the tap format is stale, so start over.
                MainActor.assumeIsolated {
                    guard let self, self.isListening else { return }
                    self.stop()
                    Task { await self.start() }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        pipeline?.flush()
        pipeline = nil
        isListening = false
    }

    /// Built outside actor isolation so the audio thread can call it (see `MIDIManager`).
    nonisolated private static func makeTapBlock(_ pipeline: Pipeline) -> AVAudioNodeTapBlock {
        { buffer, time in pipeline.process(buffer, at: time) }
    }

    /// Detector + tracker state, touched only from the audio thread until `flush`.
    private final class Pipeline: @unchecked Sendable {
        private let detector: PitchDetector
        private var tracker = NoteTracker()
        private let send: @Sendable (MIDIInput) -> Void
        private let lock = NSLock()

        init(sampleRate: Double, send: @escaping @Sendable (MIDIInput) -> Void) {
            detector = PitchDetector(sampleRate: sampleRate)
            self.send = send
        }

        func process(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            let estimate = detector.estimate(samples)
            lock.withLock { emit(tracker.process(estimate), at: time.hostTime) }
        }

        func flush() {
            lock.withLock { emit(tracker.flush(), at: HostClock.now()) }
        }

        private func emit(_ messages: [MIDIEvent.Message], at hostTime: HostTime) {
            for message in messages {
                send(.event(MIDIEvent(hostTime: hostTime, sourceID: MicrophonePitchInput.sourceID, channel: 0, message: message)))
            }
        }
    }
}
