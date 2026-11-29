import Testing
@testable import Muse

@MainActor
struct AppModelTests {
    /// Regression: the live display must still receive input after the stream moved to AppModel.
    @Test func fansMIDIInputOutToLiveDisplayAndRecorder() async {
        let app = AppModel()
        app.recording.start()
        app.midi.inject(.event(MIDIEvent(hostTime: HostClock.now(), sourceID: MIDISimulator.sourceID,
                                         channel: 0, message: .noteOn(note: 60, velocity: 90))))
        for _ in 0..<1000 where app.live.notes.heldPitches.isEmpty { await Task.yield() }
        #expect(app.live.notes.heldPitches == [60])
        await app.recording.stop()
        #expect(app.recording.lastSaved?.midiEvents.first?.message == .noteOn(note: 60, velocity: 90))
        if let id = app.recording.lastSaved?.id { try? app.store.delete(id: id) }
    }
}
