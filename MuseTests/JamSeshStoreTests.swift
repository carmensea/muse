import Foundation
import Testing
@testable import Muse

@MainActor
final class JamSeshStoreTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "MuseJamSeshTests-\(UUID().uuidString)")
    private lazy var store = FileSessionStore(rootURL: root)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func session(title: String, in jamSesh: JamSesh? = nil) -> RecordingSession {
        RecordingSession(title: title, startedAt: .now, duration: 3,
                         midiEvents: [RecordedMIDIEvent(time: 0.5, sourceID: 1, channel: 0, message: .noteOn(note: 60, velocity: 80))],
                         jamSeshID: jamSesh?.id)
    }

    @Test func blankTitleGetsDatedDefault() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let jamSesh = JamSesh(title: "   ", createdAt: date)
        #expect(jamSesh.title == JamSesh.defaultTitle(for: date))
        #expect(JamSesh(title: "  Blues in F ").title == "Blues in F")
    }

    @Test func defaultTitleIsTheDate() throws {
        // 2023-11-14 22:13:20 UTC
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(JamSesh.defaultTitle(for: date, locale: Locale(identifier: "en_US"), timeZone: utc) == "Nov 14, 2023")
        // Same day, any time of day: no clock time in the title.
        let morning = Date(timeIntervalSince1970: 1_699_920_000) // 2023-11-14 00:00 UTC
        #expect(JamSesh.defaultTitle(for: morning, locale: Locale(identifier: "en_US"), timeZone: utc) == "Nov 14, 2023")
    }

    @Test func createRenameDeletePersist() throws {
        #expect(try store.listJamSeshes().isEmpty)
        let older = try store.createJamSesh(title: "Older", createdAt: Date(timeIntervalSince1970: 1_000))
        let newer = try store.createJamSesh(createdAt: Date(timeIntervalSince1970: 2_000))
        #expect(newer.title == JamSesh.defaultTitle(for: newer.createdAt))

        // A fresh store reads what the first one wrote, newest first.
        #expect(try FileSessionStore(rootURL: root).listJamSeshes() == [newer, older])

        let renamed = try store.renameJamSesh(newer, to: "Late Night")
        #expect(renamed.id == newer.id)
        #expect(try FileSessionStore(rootURL: root).listJamSeshes().map(\.title) == ["Late Night", "Older"])

        // Renaming to blank goes back to the dated default.
        _ = try store.renameJamSesh(renamed, to: "")
        #expect(try store.listJamSeshes().first?.title == JamSesh.defaultTitle(for: newer.createdAt))

        try store.deleteJamSesh(id: older.id)
        #expect(try FileSessionStore(rootURL: root).listJamSeshes().map(\.id) == [newer.id])
        try store.deleteJamSesh(id: older.id) // idempotent
    }

    @Test func deletingJamSeshDeletesItsRecordingsOnly() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let other = try store.createJamSesh(title: "Other")
        let inside = session(title: "Inside", in: jam)
        let elsewhere = session(title: "Elsewhere", in: other)
        let loose = session(title: "Loose")
        for s in [inside, elsewhere, loose] { try store.save(s) }

        try store.deleteJamSesh(id: jam.id)
        #expect(Set(try store.list().map(\.id)) == [elsewhere.id, loose.id])
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: inside.id.uuidString).path))
        #expect(try store.listJamSeshes().map(\.id) == [other.id])
    }

    @Test func moveFilesAndUnfilesASession() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = session(title: "Take")
        try store.save(take)

        try store.move(sessionID: take.id, toJamSesh: jam.id)
        #expect(try store.load(id: take.id).jamSeshID == jam.id)
        try store.move(sessionID: take.id, toJamSesh: nil)
        #expect(try store.load(id: take.id).jamSeshID == nil)
    }

    @Test func unreadableJamSeshFileIsMovedAsideNotFatal() throws {
        let loose = session(title: "Still Here")
        try store.save(loose)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("[{\"id\": tru".utf8).write(to: root.appending(path: FileSessionStore.jamSeshesFileName))

        #expect(try store.listJamSeshes().isEmpty)
        #expect(try store.list().map(\.id) == [loose.id])
        let created = try store.createJamSesh(title: "Fresh")
        #expect(try FileSessionStore(rootURL: root).listJamSeshes() == [created])
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.contains { $0.hasPrefix("jamseshes-unreadable-") })
    }

    @Test func jamSeshFileDoesNotShowUpAsASession() throws {
        try store.createJamSesh(title: "Jam")
        let take = session(title: "Take")
        try store.save(take)
        #expect(try store.list().map(\.id) == [take.id])
    }

    @Test func sessionSavedBeforeJamSeshesStillLoads() throws {
        let id = UUID()
        let folder = try store.directory(for: id)
        let json = """
        {"duration":3,"formatVersion":1,"id":"\(id.uuidString)","midiEvents":[],"startedAt":0,"title":"Old Take"}
        """
        try Data(json.utf8).write(to: folder.appending(path: FileSessionStore.sessionFileName))

        let loaded = try store.load(id: id)
        #expect(loaded.title == "Old Take")
        #expect(loaded.jamSeshID == nil)
        #expect(try store.list().map(\.id) == [id])
    }

    @Test func looseSessionEncodesWithoutJamSeshKey() throws {
        let data = try JSONEncoder().encode(session(title: "Loose"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["jamSeshID"] == nil)
    }

    @Test func recordingGoesIntoActiveJamSesh() async throws {
        let jam = try store.createJamSesh(title: "Jam")
        let controller = RecordingController(store: store)
        controller.jamSesh = jam
        controller.start()
        controller.jamSesh = nil // leaving mid-take files the next take, not this one
        await controller.stop()
        let filed = try #require(controller.lastSaved)
        #expect(filed.jamSeshID == jam.id)

        controller.start()
        await controller.stop()
        let loose = try #require(controller.lastSaved)
        #expect(loose.jamSeshID == nil)
    }

    @Test func controllerFollowsRenameAndDelete() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let controller = RecordingController(store: store)
        controller.jamSesh = jam
        let renamed = try store.renameJamSesh(jam, to: "Renamed")
        controller.jamSeshRenamed(renamed)
        #expect(controller.jamSesh?.title == "Renamed")
        controller.jamSeshDeleted(id: UUID())
        #expect(controller.jamSesh != nil)
        controller.jamSeshDeleted(id: jam.id)
        #expect(controller.jamSesh == nil)
    }
}
