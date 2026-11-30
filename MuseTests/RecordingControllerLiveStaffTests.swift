import Foundation
import Testing
@testable import Muse

/// What the live scrolling staff reads from the controller while a take is in progress.
@MainActor
final class RecordingControllerLiveStaffTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "MuseLiveStaffTests-\(UUID().uuidString)")
    private lazy var store = FileSessionStore(rootURL: root)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func takeEventsAndPositionFollowTheRecording() async throws {
        let controller = RecordingController(store: store)
        #expect(controller.takeEvents.isEmpty)
        #expect(controller.position == 0)

        controller.start()
        let now = HostClock.now()
        controller.handle(.event(MIDIEvent(hostTime: now, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 90))))
        controller.handle(.event(MIDIEvent(hostTime: now + 1000, sourceID: 1, channel: 0, message: .noteOff(note: 60, velocity: 0))))
        let take = controller.takeEvents
        #expect(take.map(\.message) == [.noteOn(note: 60, velocity: 90), .noteOff(note: 60, velocity: 0)])

        try await Task.sleep(for: .milliseconds(50))
        let early = controller.position
        #expect(early > 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(controller.position > early)

        await controller.stop()
        #expect(try #require(controller.lastSaved).midiEvents == take)
        #expect(controller.takeEvents.isEmpty)
        #expect(controller.position == 0)
    }

    @Test func idleEventsDoNotEnterTheTake() {
        let controller = RecordingController(store: store)
        controller.handle(.event(MIDIEvent(hostTime: HostClock.now(), sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 90))))
        #expect(controller.takeEvents.isEmpty)
    }
}
