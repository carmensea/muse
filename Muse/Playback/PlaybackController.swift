import AVFoundation
import Foundation
import Observation

/// Transport for one loaded session: microphone audio through `AVAudioPlayer`, MIDI through a
/// `MIDIOutput`, both driven from one `PlaybackClock` so they stay in step.
///
/// One instance lives in `AppModel`. `SessionDetailView` loads a session into it on appear
/// and stops it on disappear, so playback only ever happens inside that modal screen and
/// can't overlap with recording.
@MainActor
@Observable
final class PlaybackController {
    enum Transport { case stopped, paused, playing }
    enum Output: Hashable { case iPadPiano, device(MIDIUniqueID) }

    private(set) var transport: Transport = .stopped
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var session: RecordingSession?
    private(set) var hasAudioFile = false
    /// Something the user should know: missing audio file, device vanished, no piano sound.
    private(set) var statusMessage: String?
    /// What is sounding right now, for the staff. Mirrors what was sent to the output.
    private(set) var notes = LiveNoteState()

    var isAudioEnabled = true { didSet { audioEnabledChanged() } }
    var isMIDIEnabled = true { didSet { if !isMIDIEnabled { silence() } } }
    var output: Output = .iPadPiano {
        willSet { if newValue != output { silence() } }
        didSet { if oldValue != output { outputChosenByUser = true } }
    }
    var availableDevices: [MIDIDestination] { midi?.destinations ?? [] }

    @ObservationIgnored private let midi: MIDIManager?
    @ObservationIgnored private let makeSampler: @MainActor () -> (any MIDIOutput)?
    @ObservationIgnored private var sampler: (any MIDIOutput)?
    @ObservationIgnored private var deviceOutput: CoreMIDIOutput?
    @ObservationIgnored private var outputChosenByUser = false
    @ObservationIgnored private var clock = PlaybackClock()
    @ObservationIgnored private var scheduler = MIDIPlaybackScheduler(events: [])
    @ObservationIgnored private var channels: Set<UInt8> = []
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var audioStartOffset: TimeInterval = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var interruptionObserver: (any NSObjectProtocol)?

    /// `midi` nil means no hardware outputs are ever offered (tests).
    init(midi: MIDIManager?, sampler makeSampler: @escaping @MainActor () -> (any MIDIOutput)?) {
        self.midi = midi
        self.makeSampler = makeSampler
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.pause() }
        }
    }

    // MARK: - Loading

    func load(_ session: RecordingSession, directory: URL) {
        stop()
        self.session = session
        statusMessage = nil
        scheduler = MIDIPlaybackScheduler(events: session.midiEvents)
        channels = Set(session.midiEvents.map(\.channel))
        duration = session.duration

        player = nil
        hasAudioFile = false
        if let audio = session.audio {
            audioStartOffset = audio.startOffset
            duration = max(duration, audio.startOffset + audio.duration)
            let url = directory.appending(path: audio.fileName)
            if let player = try? AVAudioPlayer(contentsOf: url) {
                player.prepareToPlay()
                self.player = player
                hasAudioFile = true
            } else {
                statusMessage = "The microphone recording for this session is missing."
            }
        }

        // Prefer the instrument it was played on when it's plugged in, unless the user chose.
        if !outputChosenByUser {
            output = availableDevices.first.map { .device($0.id) } ?? .iPadPiano
            outputChosenByUser = false
        }
    }

    // MARK: - Transport

    func play() {
        guard session != nil, transport != .playing else { return }
        if position >= duration { seek(to: 0) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let now = HostClock.now()
        clock.start(at: now)
        scheduler.seek(to: clock.position(at: now))
        transport = .playing
        startAudio()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func pause() {
        guard transport == .playing else { return }
        ticker?.cancel()
        ticker = nil
        clock.pause(at: HostClock.now())
        position = clock.position(at: HostClock.now())
        silence()
        player?.pause()
        transport = .paused
    }

    func stop() {
        pause()
        clock.seek(to: 0, at: HostClock.now())
        scheduler.seek(to: 0)
        position = 0
        player?.stop()
        player?.currentTime = 0
        transport = .stopped
    }

    func seek(to time: TimeInterval) {
        let target = min(max(0, time), duration)
        silence()
        clock.seek(to: target, at: HostClock.now())
        scheduler.seek(to: target)
        position = target
        if transport == .playing {
            player?.pause()
            startAudio()
        } else if transport == .stopped, target > 0 {
            transport = .paused
        }
    }

    // MARK: - Internals

    private func tick() {
        guard transport == .playing else { return }
        let now = HostClock.now()
        let pos = clock.position(at: now)

        if case .device(let id) = output, !availableDevices.contains(where: { $0.id == id }) {
            // Can't silence a device that's gone; just forget its notes and carry on in software.
            notes.reset()
            outputChosenByUser = false
            output = .iPadPiano
            statusMessage = "MIDI device disconnected. Using the iPad piano."
        }

        if let out = currentOutput(), isMIDIEnabled {
            for event in scheduler.due(upTo: pos + out.lookahead) {
                notes.apply(MIDIEvent(hostTime: 0, sourceID: event.sourceID, channel: event.channel, message: event.message))
                out.send(event.message, channel: event.channel, at: clock.hostTime(for: event.time, now: now))
            }
        } else {
            // Muted: keep our place so unmuting resumes correctly, and keep the keyboard lit.
            for event in scheduler.due(upTo: pos) {
                notes.apply(MIDIEvent(hostTime: 0, sourceID: event.sourceID, channel: event.channel, message: event.message))
            }
        }

        if pos >= duration {
            stop()
            return
        }
        if pos - position >= 1.0 / 60 || pos < position { position = pos }
    }

    private func currentOutput() -> (any MIDIOutput)? {
        if case .device(let id) = output, let midi {
            if deviceOutput?.destinationID != id { deviceOutput = CoreMIDIOutput(midi: midi, destinationID: id) }
            return deviceOutput
        }
        if sampler == nil {
            sampler = makeSampler()
            if sampler == nil, statusMessage == nil { statusMessage = "No piano sound is available." }
        }
        return sampler
    }

    /// Note Offs and pedal-up for everything we started, sent right now.
    private func silence() {
        let items = MIDICleanup.messages(for: notes, channels: channels)
        notes.reset()
        guard !items.isEmpty, let out = currentOutput() else { return }
        let now = HostClock.now()
        for item in items { out.send(item.message, channel: item.channel, at: now) }
    }

    private func startAudio() {
        guard transport == .playing, isAudioEnabled, let player else { return }
        let fileTime = clock.position(at: HostClock.now()) - audioStartOffset
        guard fileTime < player.duration else { return }
        if fileTime >= 0 {
            player.currentTime = fileTime
            player.play()
        } else {
            player.currentTime = 0
            player.play(atTime: player.deviceCurrentTime - fileTime)
        }
    }

    private func audioEnabledChanged() {
        guard transport == .playing else { return }
        if isAudioEnabled { startAudio() } else { player?.pause() }
    }
}
