import Foundation
import Testing
@testable import Muse

@MainActor
final class RecordingFileSessionStoreTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "MuseStoreTests-\(UUID().uuidString)")
    private lazy var store = FileSessionStore(rootURL: root)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func session(title: String, startedAt: Date) -> RecordingSession {
        RecordingSession(title: title, startedAt: startedAt, duration: 3,
                         midiEvents: [RecordedMIDIEvent(time: 0.5, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 80))])
    }

    @Test func emptyStoreListsNothing() throws {
        #expect(try store.list().isEmpty)
    }

    @Test func saveLoadListDeleteRoundTrip() throws {
        let older = session(title: "Older", startedAt: Date(timeIntervalSince1970: 1_000))
        let newer = session(title: "Newer", startedAt: Date(timeIntervalSince1970: 2_000))
        try store.save(older)
        try store.save(newer)

        #expect(try store.load(id: older.id) == older)
        #expect(try store.list().map(\.title) == ["Newer", "Older"])
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "\(older.id.uuidString)/session.json").path))

        try store.delete(id: older.id)
        #expect(try store.list().map(\.title) == ["Newer"])
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: older.id.uuidString).path))
        #expect(throws: FileSessionStore.StoreError.self) { try store.load(id: older.id) }
        try store.delete(id: older.id) // idempotent
    }

    @Test func saveOverwritesSameID() throws {
        var s = session(title: "First", startedAt: .now)
        try store.save(s)
        s.title = "Renamed"
        try store.save(s)
        #expect(try store.list().map(\.title) == ["Renamed"])
    }

    @Test func listSkipsCorruptEntries() throws {
        let good = session(title: "Good", startedAt: .now)
        try store.save(good)
        let corrupt = try store.directory(for: UUID())
        try Data("not json".utf8).write(to: corrupt.appending(path: "session.json"))
        _ = try store.directory(for: UUID()) // empty folder, no session.json
        #expect(try store.list().map(\.id) == [good.id])
    }

    @Test func directoryIsCreatedInsideRoot() throws {
        let id = UUID()
        let dir = try store.directory(for: id)
        #expect(dir.lastPathComponent == id.uuidString)
        #expect(dir.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    }
}
