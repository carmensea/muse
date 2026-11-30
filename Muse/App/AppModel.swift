import CoreMIDI
import Foundation

/// Creates the app's long-lived services once and wires them together.
@MainActor
final class AppModel {
    let midi: MIDIManager
    let live: LivePerformanceModel
    let simulator: MIDISimulator
    let pitchInput: MicrophonePitchInput
    let store: any SessionStore
    let recording: RecordingController
    let audio = AudioRecordingManager()
    let playback: PlaybackController

    /// Everything that wants the live MIDI stream. `MIDIManager.inputs` is single-consumer,
    /// so this is the one place that reads it.
    private var handlers: [any MIDIInputHandler]
    private var consumer: Task<Void, Never>?

    init() {
        debugLog("AppModel init begin")
        let midi = MIDIManager()
        let live = LivePerformanceModel()
        self.midi = midi
        self.live = live
        self.simulator = MIDISimulator { midi.inject($0) }
        self.pitchInput = MicrophonePitchInput { midi.inject($0) }
        live.configure { midi.displayName(for: $0) }
        let store = FileSessionStore()
        self.store = store
        let audio = self.audio
        recording = RecordingController(store: store) {
            UserDefaults.standard.bool(forKey: AudioRecordingManager.isEnabledKey) ? audio : nil
        }
        playback = PlaybackController(midi: midi) {
            Bundle.main.url(forResource: "GeneralUser-GS", withExtension: "sf2").flatMap { SamplerOutput(soundBank: $0) }
        }
        handlers = [live, recording]
        debugLog("AppModel init done")
        var seenSources: Set<MIDIUniqueID> = []
        consumer = Task { [weak self] in
            for await input in midi.inputs {
                guard let self else { return }
                if case .event(let event) = input, seenSources.insert(event.sourceID).inserted {
                    debugLog("first event from source \(event.sourceID): \(event.message)")
                }
                for handler in self.handlers { handler.handle(input) }
            }
        }
    }
}
