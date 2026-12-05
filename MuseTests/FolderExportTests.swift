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
        // Byte limit for emoji and non-Latin titles, keeping joined emoji whole.
        #expect(FolderExport.name(for: String(repeating: "🧑‍🎤", count: 70), fallback: "x").utf8.count <= FolderExport.maxNameBytes)
        #expect(FolderExport.name(for: String(repeating: "音", count: 70), fallback: "x").utf8.count <= FolderExport.maxNameBytes)
        let hangul = FolderExport.name(for: String(repeating: "각", count: 70), fallback: "x")
        #expect(hangul.decomposedStringWithCanonicalMapping.utf8.count <= FolderExport.maxNameBytes)
        #expect(hangul.count >= 20)
        #expect(FolderExport.name(for: "🧑‍🎤 Jam", fallback: "x") == "🧑‍🎤 Jam")
        let scotland = "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} Gig"
        #expect(FolderExport.name(for: scotland, fallback: "x") == scotland)
        #expect(FolderExport.name(for: "co\u{00AD}op", fallback: "x") == "co\u{00AD}op")
        #expect(FolderExport.name(for: "Jam\u{202E}Live", fallback: "x") == "JamLive")
        #expect(FolderExport.name(for: "\u{200D}\u{202E}", fallback: "fallback") == "fallback")
        #expect(FolderExport.name(for: "Jam\u{061C}Live", fallback: "x") == "JamLive")
        #expect(FolderExport.name(for: ".\u{200D}Jam", fallback: "x") == "Jam")
        let kelvin = FolderExport.name(for: String(repeating: "\u{212A}", count: 80), fallback: "x")
        #expect(kelvin.utf8.count <= FolderExport.maxNameBytes)
    }

    @Test func destinationIsJamThenRecording() {
        let root = URL(filePath: "/tmp/Exports", directoryHint: .isDirectory)
        let url = FolderExport.destination(in: root, jamFolderName: "Dec 5, 2026", recordingFolderName: "Take 1")
        #expect(Array(url.pathComponents.suffix(3)) == ["Exports", "Dec 5, 2026", "Take 1"])
        #expect(FolderExport.audioFileName(for: "Take 1", source: URL(filePath: "/x/audio.m4a")) == "Take 1.m4a")
        #expect(FolderExport.audioFileName(for: "Take 1", source: URL(filePath: "/x/audio")) == "Take 1.m4a")
    }

    @Test func everyFolderNameIsItsTitlePlusItsOwnTag() {
        let first = RecordingSession(title: "Dec 5, 3:41 PM", startedAt: Date(timeIntervalSince1970: 100), duration: 1, midiEvents: [])
        let second = RecordingSession(title: "Dec 5, 3:41 PM", startedAt: Date(timeIntervalSince1970: 130), duration: 1, midiEvents: [])
        let blank = RecordingSession(title: "...", startedAt: Date(timeIntervalSince1970: 150), duration: 1, midiEvents: [])
        let names = FolderExport.recordingFolderNames(for: [second, blank, first])
        #expect(names[first.id] == "Dec 5, 3-41 PM [\(FolderExport.shortTag(first.id))]")
        #expect(names[second.id] == "Dec 5, 3-41 PM [\(FolderExport.shortTag(second.id))]")
        #expect(names[blank.id] == "Recording [\(FolderExport.shortTag(blank.id))]")
        #expect(names[first.id] != names[second.id])
        #expect(FolderExport.shortTag(first.id).count == 8)
        let long = FolderExport.folderName(title: String(repeating: "a", count: 200), id: first.id, fallback: "x")
        #expect(long.count == FolderExport.maxNameLength)
        #expect(long.hasSuffix("[\(FolderExport.shortTag(first.id))]"))
    }

    @Test func aNameDoesNotDependOnOtherItems() {
        let a = RecordingSession(title: "Same", startedAt: Date(timeIntervalSince1970: 100), duration: 1, midiEvents: [])
        var b = RecordingSession(title: "Same", startedAt: Date(timeIntervalSince1970: 200), duration: 1, midiEvents: [])
        let unique = RecordingSession(title: "Unique", startedAt: Date(timeIntervalSince1970: 300), duration: 1, midiEvents: [])
        let before = FolderExport.recordingFolderNames(for: [a, b, unique])
        // A trim in place moves b's start; deleting a takes it out of the list.
        b.startedAt = Date(timeIntervalSince1970: 400)
        let after = FolderExport.recordingFolderNames(for: [b, unique])
        #expect(after[b.id] == before[b.id])
        #expect(after[unique.id] == before[unique.id])
        // A new item with the same title doesn't rename the unique one.
        let twin = RecordingSession(title: "Unique", startedAt: Date(timeIntervalSince1970: 500), duration: 1, midiEvents: [])
        #expect(FolderExport.recordingFolderNames(for: [unique, twin])[unique.id] == before[unique.id])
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
        let jamFolder = "Late- Night [\(FolderExport.shortTag(jam.id))]"
        #expect(plan.jamFolderName == jamFolder)
        #expect(Set(plan.recordings.map(\.sessionID)) == [a.id, b.id])
        #expect(plan.recordings.first { $0.sessionID == a.id }?.audioURL?.lastPathComponent == "audio.m4a")
        #expect(plan.recordings.first { $0.sessionID == b.id }?.audioURL == nil)
        #expect(FolderExport.filesAppLocation(of: plan) == "On My iPad › Muse › Exports › \(jamFolder)")
    }

    @Test func singleRecordingPlanUsesTheSameFolderAsSaveAll() throws {
        let jam = try store.createJamSesh(title: "Jam")
        _ = try saveTake("Same", in: jam, startedAt: Date(timeIntervalSince1970: 100))
        let second = try saveTake("Same", in: jam, startedAt: Date(timeIntervalSince1970: 200))

        let single = try FolderExport.plan(for: jam, store: store, only: [second.id])
        let all = try FolderExport.plan(for: jam, store: store)
        #expect(single.recordings.map(\.sessionID) == [second.id])
        #expect(single.recordings.first?.folderName == all.recordings.first { $0.sessionID == second.id }?.folderName)
        #expect(single.jamFolderName == all.jamFolderName)
    }

    @Test func jamSessionsWithTheSameTitleGetSeparateFolders() throws {
        let morning = try store.createJamSesh(title: "Dec 5, 2026")
        let evening = try store.createJamSesh(title: "Dec 5, 2026")
        let morningFolder = try FolderExport.plan(for: morning, store: store).jamFolderName
        let eveningFolder = try FolderExport.plan(for: evening, store: store).jamFolderName
        #expect(morningFolder != eveningFolder)
        // Deleting the other one doesn't move this one's folder.
        try store.deleteJamSesh(id: evening.id)
        #expect(try FolderExport.plan(for: morning, store: store).jamFolderName == morningFolder)
    }

    // MARK: - Writing

    /// Where `id`'s files land for `plan`.
    private func folder(_ plan: FolderExport.Plan, _ id: UUID) throws -> URL {
        let name = try #require(plan.recordings.first { $0.sessionID == id }?.folderName)
        return FolderExport.destination(in: exportRoot, jamFolderName: plan.jamFolderName, recordingFolderName: name)
    }

    private func audioCopy(_ plan: FolderExport.Plan, _ id: UUID) throws -> URL {
        let folder = try folder(plan, id)
        return folder.appending(path: "\(folder.lastPathComponent).m4a")
    }

    @Test func exportWritesSessionAndNamedAudio() async throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "sound")
        let plan = try FolderExport.plan(for: jam, store: store)

        let count = try await FolderExport.export(plan, to: exportRoot)
        #expect(count == 1)

        let json = try Data(contentsOf: folder(plan, take.id).appending(path: FolderExport.sessionFileName))
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: json)
        #expect(decoded.id == take.id)
        #expect(decoded.jamSeshID == jam.id)
        #expect(decoded.audio?.fileName == (try audioCopy(plan, take.id)).lastPathComponent)
        #expect(try String(contentsOf: audioCopy(plan, take.id), encoding: .utf8) == "sound")
    }

    @Test func exportingAgainOverwritesAndKeepsTheUsersFiles() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "first")
        var plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)
        let notes = try folder(plan, take.id).appending(path: "notes.txt")
        try Data("mine".utf8).write(to: notes)

        // Re-record the audio and add a take, then save again.
        try Data("second".utf8).write(to: store.directory(for: take.id).appending(path: "audio.m4a"))
        let another = try saveTake("Another", in: jam)
        plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 2)

        #expect(try String(contentsOf: audioCopy(plan, take.id), encoding: .utf8) == "second")
        #expect(exists(notes))
        #expect(exists(try folder(plan, another.id).appending(path: FolderExport.sessionFileName)))
        #expect(!exists(try audioCopy(plan, another.id)))
    }

    @Test func concurrentExportsOfTheSameJamBothSucceed() async throws {
        let jam = try store.createJamSesh(title: "Jam")
        _ = try saveTake("Take", in: jam, audioBytes: "sound")
        let plan = try FolderExport.plan(for: jam, store: store)
        async let one = FolderExport.export(plan, to: exportRoot)
        async let two = FolderExport.export(plan, to: exportRoot)
        #expect(try await one + two == 2)
    }

    @Test func singleRecordingExportCopiesOnlyThatRecording() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let chosen = try saveTake("Chosen", in: jam, audioBytes: "yes")
        _ = try saveTake("Skipped", in: jam, audioBytes: "no")

        let plan = try FolderExport.plan(for: jam, store: store, only: [chosen.id])
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)

        let jamFolder = exportRoot.appending(path: plan.jamFolderName)
        let contents = try FileManager.default.contentsOfDirectory(atPath: jamFolder.path)
        #expect(contents == [try folder(plan, chosen.id).lastPathComponent])
        #expect(exists(try folder(plan, chosen.id).appending(path: FolderExport.sessionFileName)))
        #expect(exists(try audioCopy(plan, chosen.id)))
    }

    @Test func savingAgainRemovesAudioTheRecordingNoLongerHas() throws {
        let jam = try store.createJamSesh(title: "Jam")
        var take = try saveTake("Take", in: jam, audioBytes: "old")
        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)
        #expect(exists(try audioCopy(plan, take.id)))

        // A trim that falls outside the audio drops the track.
        take.audio = nil
        try store.save(take)
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        #expect(exists(try folder(plan, take.id).appending(path: FolderExport.sessionFileName)))
        #expect(!exists(try audioCopy(plan, take.id)))
        // No half-written files left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder(plan, take.id).path) == [FolderExport.sessionFileName])
    }

    @Test func missingSourceAudioKeepsTheEarlierExportedCopy() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "precious")
        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)

        try FileManager.default.removeItem(at: store.directory(for: take.id).appending(path: "audio.m4a"))
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        #expect(try String(contentsOf: audioCopy(plan, take.id), encoding: .utf8) == "precious")
        // session.json still points at that kept copy.
        let json = try Data(contentsOf: folder(plan, take.id).appending(path: FolderExport.sessionFileName))
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: json)
        #expect(decoded.audio?.fileName == (try audioCopy(plan, take.id)).lastPathComponent)
    }

    @Test func userFilesThatLookLikeAudioCopiesAreKept() throws {
        let jam = try store.createJamSesh(title: "Jam")
        var take = try saveTake("Take", in: jam, audioBytes: "sound")
        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)
        let folder = try folder(plan, take.id)
        let bounce = folder.appending(path: "\(folder.lastPathComponent).master.wav")
        try Data("mine".utf8).write(to: bounce)

        take.audio = nil // Even when the take no longer has audio of its own.
        try store.save(take)
        #expect(try FolderExport.write(FolderExport.plan(for: jam, store: store), to: exportRoot) == 1)
        #expect(exists(bounce))
        #expect(!exists(try audioCopy(plan, take.id)))
    }

    @Test func missingAudioWithNoEarlierCopyExportsNoAudioName() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "gone")
        try FileManager.default.removeItem(at: store.directory(for: take.id).appending(path: "audio.m4a"))
        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)
        let json = try Data(contentsOf: folder(plan, take.id).appending(path: FolderExport.sessionFileName))
        #expect(try JSONDecoder().decode(RecordingSession.self, from: json).audio == nil)
    }

    @Test func missingAudioStillExportsTheMIDI() throws {
        let jam = try store.createJamSesh(title: "Jam")
        let take = try saveTake("Take", in: jam, audioBytes: "gone")
        try FileManager.default.removeItem(at: store.directory(for: take.id).appending(path: "audio.m4a"))

        let plan = try FolderExport.plan(for: jam, store: store)
        #expect(try FolderExport.write(plan, to: exportRoot) == 1)
        #expect(exists(try folder(plan, take.id).appending(path: FolderExport.sessionFileName)))
        #expect(!exists(try audioCopy(plan, take.id)))
    }
}
