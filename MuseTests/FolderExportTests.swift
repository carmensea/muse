import Foundation
import Testing
@testable import Muse

@MainActor
final class FolderExportTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "MuseFolderExportTests-\(UUID().uuidString)")
    private var storeRoot: URL { base.appending(path: "Sessions") }
    /// Stands in for <Documents>/Exports.
    private var exportRoot: URL { base.appending(path: "Exports") }
    private lazy var store = FileSessionStore(rootURL: storeRoot)

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    /// Saves a take in `jamSesh`, with an audio file holding `audioBytes` if given.
    private func saveTake(_ title: String, in jamSesh: JamSesh?, startedAt: Date = .now,
                          audioBytes: String? = nil) throws -> RecordingSession {
        let id = UUID()
        var audio: AudioTrack?
        if let audioBytes {
            try Data(audioBytes.utf8).write(to: store.directory(for: id).appending(path: "audio.m4a"))
            audio = AudioTrack(fileName: "audio.m4a", startOffset: 0, duration: 3, sampleRate: 48_000)
        }
        let session = RecordingSession(id: id, title: title, startedAt: startedAt, duration: 3,
                                       midiEvents: [RecordedMIDIEvent(time: 0.5, sourceID: 1, channel: 0,
                                                                      message: .noteOn(note: 60, velocity: 80))],
                                       audio: audio, jamSeshID: jamSesh?.id)
        try store.save(session)
        return session
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - Names and paths

    @Test func namesAreSafeForTheFileSystem() {
        #expect(FolderExport.name(for: "Dec 5, 3:41 PM", fallback: "x") == "Dec 5, 3-41 PM")
        #expect(FolderExport.name(for: "AC/DC\\Live", fallback: "x") == "AC-DC-Live")
        #expect(FolderExport.name(for: "  Blues\nin F  ", fallback: "x") == "Blues in F")
        #expect(FolderExport.name(for: "..hidden", fallback: "x") == "hidden")
        #expect(FolderExport.name(for: "   ", fallback: "fallback") == "fallback")
        #expect(FolderExport.name(for: ".", fallback: "fallback") == "fallback")
        #expect(FolderExport.name(for: String(repeating: "a", count: 200), fallback: "x").count == FolderExport.maxNameLength)
    }

    @Test func destinationIsJamThenRecording() {
        let root = URL(filePath: "/tmp/Exports", directoryHint: .isDirectory)
        let url = FolderExport.destination(in: root, jamFolderName: "Dec 5, 2026", recordingFolderName: "Take 1")
        #expect(Array(url.pathComponents.suffix(3)) == ["Exports", "Dec 5, 2026", "Take 1"])
        #expect(FolderExport.audioFileName(for: "Take 1", source: URL(filePath: "/x/audio.m4a")) == "Take 1.m4a")
        #expect(FolderExport.audioFileName(for: "Take 1", source: URL(filePath: "/x/audio")) == "Take 1.m4a")
    }

    @Test func sameTitlesGetTaggedWithTheirOwnID() {
        let first = RecordingSession(title: "Dec 5, 3:41 PM", startedAt: Date(timeIntervalSince1970: 100), duration: 1, midiEvents: [])
        let second = RecordingSession(title: "Dec 5, 3:41 PM", startedAt: Date(timeIntervalSince1970: 130), duration: 1, midiEvents: [])
        let third = RecordingSession(title: "dec 5, 3:41 pm", startedAt: Date(timeIntervalSince1970: 150), duration: 1, midiEvents: [])
        let other = RecordingSession(title: "Other", startedAt: Date(timeIntervalSince1970: 120), duration: 1, midiEvents: [])
        let names = FolderExport.recordingFolderNames(for: [third, other, second, first])
        #expect(names[first.id] == "Dec 5, 3-41 PM [\(FolderExport.shortTag(first.id))]")
        #expect(names[second.id] == "Dec 5, 3-41 PM [\(FolderExport.shortTag(second.id))]")
        #expect(names[third.id] == "dec 5, 3-41 pm [\(FolderExport.shortTag(third.id))]")
        #expect(names[other.id] == "Other")
        #expect(Set(names.values.map { $0.lowercased() }).count == 4)
    }

    @Test func aTagDoesNotDependOnTheOtherRecordings() {
        let a = RecordingSession(title: "Same", startedAt: Date(timeIntervalSince1970: 100), duration: 1, midiEvents: [])
        var b = RecordingSession(title: "Same", startedAt: Date(timeIntervalSince1970: 200), duration: 1, midiEvents: [])
        let c = RecordingSession(title: "Same", startedAt: Date(timeIntervalSince1970: 300), duration: 1, midiEvents: [])
        let before = FolderExport.recordingFolderNames(for: [a, b, c])
        // A trim in place moves b's start past c's; deleting a takes it out of the list.
        b.startedAt = Date(timeIntervalSince1970: 400)
        let after = FolderExport.recordingFolderNames(for: [b, c])
        #expect(after[b.id] == before[b.id])
        #expect(after[c.id] == before[c.id])
    }

    // MARK: - Planning

    @Test func planCoversOnlyThisJamSession() throws {
        let jam = try store.createJamSesh(title: "Late: Night")
        let other = try store.createJamSesh(title: "Other")
        let a = try saveTake("A", in: jam, audioBytes: "a")
        let b = try saveTake("B", in: jam)
        _ = try saveTake("Elsewhere", in: other)
        _ = try saveTake("Loose", in: nil)

        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(plan.jamFolderName == "Late- Night")
        #expect(Set(plan.recordings.map(\.sessionID)) == [a.id, b.id])
        #expect(plan.recordings.first { $0.sessionID == a.id }?.audioURL?.lastPathComponent == "audio.m4a")
        #expect(plan.recordings.first { $0.sessionID == b.id }?.audioURL == nil)
        #expect(FolderExport.filesAppLocation(of: plan) == "On My iPad › Muse › Exports › Late- Night")
    }

    @Test func singleRecordingPlanKeepsItsFolderName() throws {
        let jam = try store.createJamSesh(title: "Jam")
        _ = try saveTake("Same", in: jam, startedAt: Date(timeIntervalSince1970: 100))
        let second = try saveTake("Same", in: jam, startedAt: Date(timeIntervalSince1970: 200))

        let plan = try FolderExport.plan(for: jam, store: store, only: [second.id])
        #expect(plan.recordings.map(\.sessionID) == [second.id])
        // Named against the whole jam session, so it matches a Save All.
        #expect(plan.recordings.first?.folderName == "Same [\(FolderExport.shortTag(second.id))]")
    }

    @Test func jamSessionsWithTheSameTitleGetSeparateFolders() throws {
        let morning = try store.createJamSesh(title: "Dec 5, 2026")
        let evening = try store.createJamSesh(title: "Dec 5, 2026")
        let solo = try store.createJamSesh(title: "Solo")
        let morningFolder = try FolderExport.plan(for: morning, store: store).jamFolderName
        let eveningFolder = try FolderExport.plan(for: evening, store: store).jamFolderName
        #expect(morningFolder != eveningFolder)
        #expect(morningFolder == "Dec 5, 2026 [\(FolderExport.shortTag(morning.id))]")
        #expect(try FolderExport.plan(for: solo, store: store).jamFolderName == "Solo")
    }

    // MARK: - Writing

    @Test func exportWritesSessionAndNamedAudio() async throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "sound")
        let plan = try FolderExport.plan(for: jam, store: store)

        let count = try await FolderExport.export(plan, to: exportRoot)
        #expect(count == 1)

        let folder = FolderExport.destination(in: exportRoot, jamFolderName: "Jam", recordingFolderName: "Take")
        let json = try Data(contentsOf: folder.appending(path: FolderExport.sessionFileName))
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: json)
        #expect(decoded.id == take.id)
        #expect(decoded.jamSeshID == jam.id)
        #expect(try String(contentsOf: folder.appending(path: "Take.m4a"), encoding: .utf8) == "sound")
    }

    @Test func exportingAgainOverwrites() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "first")
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)

        // Re-record the audio and add a take, then save again.
        try Data("second".utf8).write(to: store.directory(for: take.id).appending(path: "audio.m4a"))
        _ = try saveTake("Another", in: jam)
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 2)

        let jamFolder = exportRoot.appending(path: "Jam")
        #expect(try String(contentsOf: jamFolder.appending(path: "Take/Take.m4a"), encoding: .utf8) == "second")
        #expect(exists(jamFolder.appending(path: "Another/session.json")))
        #expect(!exists(jamFolder.appending(path: "Another/Another.m4a")))
    }

    @Test func singleRecordingExportCopiesOnlyThatRecording() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let chosen = try saveTake("Chosen", in: jam, audioBytes: "yes")
        _ = try saveTake("Skipped", in: jam, audioBytes: "no")

        let plan = try FolderExport.plan(for: jam, store: store, only: [chosen.id])
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)

        let jamFolder = exportRoot.appending(path: "Jam")
        let contents = try FileManager.default.contentsOfDirectory(atPath: jamFolder.path)
        #expect(contents == ["Chosen"])
        #expect(exists(jamFolder.appending(path: "Chosen/session.json")))
        #expect(exists(jamFolder.appending(path: "Chosen/Chosen.m4a")))
    }

    @Test func savingAgainRemovesAudioTheRecordingNoLongerHas() throws {
        let jam = try store.createJamSesh(title: "Jam")
        var take = try saveTake("Take", in: jam, audioBytes: "old")
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        #expect(exists(exportRoot.appending(path: "Jam/Take/Take.m4a")))

        // A trim that falls outside the audio drops the track.
        take.audio = nil
        try store.save(take)
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        #expect(exists(exportRoot.appending(path: "Jam/Take/session.json")))
        #expect(!exists(exportRoot.appending(path: "Jam/Take/Take.m4a")))
        // No half-written folders left next to it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportRoot.appending(path: "Jam").path) == ["Take"])
    }

    @Test func missingAudioStillExportsTheMIDI() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "gone")
        try FileManager.default.removeItem(at: store.directory(for: take.id).appending(path: "audio.m4a"))

        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        let folder = exportRoot.appending(path: "Jam/Take")
        #expect(exists(folder.appending(path: FolderExport.sessionFileName)))
        #expect(!exists(folder.appending(path: "Take.m4a")))
    }
}
