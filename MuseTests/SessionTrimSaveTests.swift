import Foundation
import Testing
@testable import Muse

/// Stands in for the AVFoundation export: writes the range it was asked for as the file's text.
private let fakeExport: SessionTrimmer.AudioExporter = { source, destination, range in
    guard FileManager.default.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
    try Data("\(range.lowerBound)...\(range.upperBound)".utf8).write(to: destination)
}

private let failingExport: SessionTrimmer.AudioExporter = { _, destination, _ in
    // Leave a half-written file behind, as a failed export might.
    try Data("partial".utf8).write(to: destination)
    throw CocoaError(.fileWriteUnknown)
}

@MainActor
final class SessionTrimSaveTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "MuseTrimSaveTests-\(UUID().uuidString)")
    private lazy var store = FileSessionStore(rootURL: root)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// A saved 10 s session in a jam sesh with an audio file covering 1...9 s.
    private func savedSession() throws -> RecordingSession {
        let session = RecordingSession(
            title: "Take", startedAt: Date(timeIntervalSince1970: 1_000), duration: 10,
            midiEvents: [
                RecordedMIDIEvent(time: 3, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 80)),
                RecordedMIDIEvent(time: 4, sourceID: 1, channel: 0, message: .noteOff(note: 60, velocity: 0)),
            ],
            audio: AudioTrack(fileName: "audio.m4a", startOffset: 1, duration: 8, sampleRate: 48_000),
            jamSeshID: UUID())
        try Data("original audio".utf8).write(to: store.directory(for: session.id).appending(path: "audio.m4a"))
        try store.save(session)
        return session
    }

    private func files(in id: UUID) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: store.directory(for: id).path))
    }

    @Test func saveReplacesInPlaceKeepingIdentity() async throws {
        let original = try savedSession()
        let saved = try await SessionTrimmer.save(original, from: 2, to: 6, as: .replacingOriginal, in: store,
                                                  exportAudio: fakeExport)

        #expect(saved.id == original.id)
        #expect(saved.title == "Take")
        #expect(saved.jamSeshID == original.jamSeshID)
        #expect(saved.startedAt == Date(timeIntervalSince1970: 1_002))
        #expect(saved.duration == 4)
        #expect(try store.load(id: original.id) == saved)
        #expect(try store.list().map(\.id) == [original.id])

        // The trimmed audio replaced the original file, which is gone.
        let audio = try #require(saved.audio)
        #expect(audio.fileName != "audio.m4a")
        #expect(audio.startOffset == 0 && audio.duration == 4)
        #expect(try files(in: original.id) == [FileSessionStore.sessionFileName, audio.fileName])
        let written = try String(contentsOf: store.directory(for: original.id).appending(path: audio.fileName), encoding: .utf8)
        #expect(written == "1.0...5.0")
    }

    @Test func failedReplaceLeavesOriginalIntact() async throws {
        let original = try savedSession()
        await #expect(throws: CocoaError.self) {
            _ = try await SessionTrimmer.save(original, from: 2, to: 6, as: .replacingOriginal, in: self.store,
                                          exportAudio: failingExport)
        }
        #expect(try store.load(id: original.id) == original)
        #expect(try files(in: original.id) == [FileSessionStore.sessionFileName, "audio.m4a"])
        let audio = try String(contentsOf: store.directory(for: original.id).appending(path: "audio.m4a"), encoding: .utf8)
        #expect(audio == "original audio")
    }

    @Test func replaceWithACutOutsideTheAudioDropsTheAudio() async throws {
        let original = try savedSession()
        let saved = try await SessionTrimmer.save(original, from: 0, to: 0.5, as: .replacingOriginal, in: store,
                                                  exportAudio: fakeExport)
        #expect(saved.audio == nil)
        #expect(try files(in: original.id) == [FileSessionStore.sessionFileName])
    }

    @Test func saveAsNewKeepsTheOriginal() async throws {
        let original = try savedSession()
        let saved = try await SessionTrimmer.save(original, from: 2, to: 6, as: .asNewSession, in: store,
                                                  exportAudio: fakeExport)

        #expect(saved.id != original.id)
        #expect(saved.title == "Take (trim)")
        #expect(saved.jamSeshID == original.jamSeshID)
        #expect(try store.load(id: saved.id) == saved)
        #expect(try store.load(id: original.id) == original)
        #expect(try files(in: original.id) == [FileSessionStore.sessionFileName, "audio.m4a"])
        #expect(try files(in: saved.id) == [FileSessionStore.sessionFileName, "audio.m4a"])
    }

    @Test func failedSaveAsNewLeavesNothingBehind() async throws {
        let original = try savedSession()
        await #expect(throws: CocoaError.self) {
            _ = try await SessionTrimmer.save(original, from: 2, to: 6, as: .asNewSession, in: self.store,
                                          exportAudio: failingExport)
        }
        #expect(try store.list().map(\.id) == [original.id])
        let folders = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(folders == [original.id.uuidString])
        #expect(try store.load(id: original.id) == original)
    }
}
