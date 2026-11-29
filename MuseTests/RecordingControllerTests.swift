import Foundation
import Testing
@testable import Muse

@MainActor
final class RecordingControllerTests {
    private struct Failure: Error {}

    private final class ThrowingAudio: AudioRecording {
        func start(timeline: SessionTimeline, fileURL: URL) async throws { throw Failure() }
        func stop() async throws -> AudioTrack? { Issue.record("stop called on a recorder that never started"); return nil }
    }

    private final class FakeAudio: AudioRecording {
        var fileURL: URL?
        func start(timeline: SessionTimeline, fileURL: URL) async throws { self.fileURL = fileURL }
        func stop() async throws -> AudioTrack? {
            AudioTrack(fileName: fileURL!.lastPathComponent, startOffset: 0.02, duration: 1, sampleRate: 48_000)
        }
    }

    private let root = FileManager.default.temporaryDirectory.appending(path: "MuseControllerTests-\(UUID().uuidString)")
    private lazy var store = FileSessionStore(rootURL: root)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func play(_ controller: RecordingController) {
        let now = HostClock.now()
        controller.handle(.event(MIDIEvent(hostTime: now, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 90))))
        controller.handle(.event(MIDIEvent(hostTime: now + 1000, sourceID: 1, channel: 0, message: .controlChange(controller: 64, value: 127))))
    }

    @Test func recordsAndSavesWithoutAudio() async throws {
        let controller = RecordingController(store: store)
        #expect(!controller.isRecording)
        controller.handle(.event(MIDIEvent(hostTime: HostClock.now(), sourceID: 1, channel: 0, message: .noteOn(note: 1, velocity: 1))))

        controller.start()
        #expect(controller.isRecording)
        #expect(controller.startedAt != nil)
        play(controller)
        await controller.stop()

        let saved = try #require(controller.lastSaved)
        #expect(!controller.isRecording)
        #expect(controller.errorMessage == nil)
        #expect(saved.audio == nil)
        #expect(saved.duration >= 0)
        #expect(!saved.title.isEmpty)
        // noteOn, pedal, then the Note Off and pedal-up added at stop; the idle event is absent.
        #expect(saved.midiEvents.map(\.message) == [
            .noteOn(note: 60, velocity: 90), .controlChange(controller: 64, value: 127),
            .noteOff(note: 60, velocity: 0), .controlChange(controller: 64, value: 0),
        ])
        #expect(try store.load(id: saved.id) == saved)
    }

    @Test func audioStartFailureStillSavesMIDI() async throws {
        let controller = RecordingController(store: store, audio: { ThrowingAudio() })
        controller.start()
        play(controller)
        await controller.stop()

        let saved = try #require(controller.lastSaved)
        #expect(saved.audio == nil)
        #expect(saved.midiEvents.count == 4)
        #expect(controller.errorMessage?.contains("Microphone") == true)
        #expect(try store.list().count == 1)
    }

    @Test func workingAudioAttachesTrackInSessionFolder() async throws {
        let audio = FakeAudio()
        let controller = RecordingController(store: store, audio: { audio })
        controller.start()
        play(controller)
        await controller.stop()

        let saved = try #require(controller.lastSaved)
        #expect(saved.audio == AudioTrack(fileName: "audio.m4a", startOffset: 0.02, duration: 1, sampleRate: 48_000))
        #expect(audio.fileURL == (try store.directory(for: saved.id)).appending(path: "audio.m4a"))
        #expect(controller.errorMessage == nil)
    }

    @Test func stopWhenIdleDoesNothing() async {
        let controller = RecordingController(store: store)
        await controller.stop()
        #expect(controller.lastSaved == nil)
    }
}
