import Foundation

/// Creates the app's long-lived services once and wires them together.
@MainActor
final class AppModel {
    let midi: MIDIManager
    let live: LivePerformanceModel
    let simulator: MIDISimulator

    init() {
        let midi = MIDIManager()
        let live = LivePerformanceModel()
        self.midi = midi
        self.live = live
        self.simulator = MIDISimulator { midi.inject($0) }
        live.start(consuming: midi.inputs) { midi.displayName(for: $0) }
    }
}
