import Foundation

/// Saves a jam session's recordings into the app's Documents folder, which the Files app shows as
/// On My iPad › Muse. From there the user can move or copy them to iCloud Drive themselves.
///
///     <Documents>/Exports/<jam session title>/<recording title>/session.json
///                                                              /<recording title>.m4a
///
/// One recording or the whole jam session at a time. Saving again overwrites what is there, so it is
/// safe to repeat after more takes or a trim. Recordings deleted in Muse are not deleted from Exports.
///
/// Gather a `Plan` on the main actor (it reads the store), then hand it to `export(_:)`, which copies
/// the files off the main actor.
enum FolderExport {
    /// The folder inside Documents that holds every export.
    static let exportsFolderName = "Exports"
    static let sessionFileName = "session.json"
    /// Longest folder or file name we write; the Files app copes badly with very long names.
    static let maxNameLength = 80

    /// What to save for one jam session. Built on the main actor; safe to send to a background task.
    struct Plan: Sendable, Equatable {
        var jamFolderName: String
        var recordings: [Recording]
    }

    /// One recording's files.
    struct Recording: Sendable, Equatable {
        var sessionID: UUID
        /// Also the audio copy's file name, so it plays from the Files app under a readable name.
        var folderName: String
        /// The session encoded the same way the store writes it.
        var sessionJSON: Data
        /// The recording's audio file on this device, if it has one.
        var audioURL: URL?
    }

    /// Where exports go: `<Documents>/Exports`, shown in Files as On My iPad › Muse › Exports.
    static var defaultRoot: URL {
        URL.documentsDirectory.appending(path: exportsFolderName, directoryHint: .isDirectory)
    }

    /// "On My iPad › Muse › Exports › Dec 5, 2026", for telling the user where to look.
    static func filesAppLocation(of plan: Plan) -> String {
        "On My iPad › Muse › \(exportsFolderName) › \(plan.jamFolderName)"
    }

    // MARK: - Planning (main actor)

    /// Reads the jam session's recordings from `store`. Pass `sessionIDs` to save only those recordings;
    /// folder names are still worked out against the whole jam session, so a recording always lands in
    /// the same folder whether it is saved alone or with the rest.
    @MainActor
    static func plan(for jamSesh: JamSesh, store: any SessionStore, only sessionIDs: Set<UUID>? = nil) throws -> Plan {
        let sessions = try store.list().filter { $0.jamSeshID == jamSesh.id }
        let names = recordingFolderNames(for: sessions)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var recordings: [Recording] = []
        for session in sessions where sessionIDs?.contains(session.id) ?? true {
            let audioURL = try session.audio.map { try store.directory(for: session.id).appending(path: $0.fileName) }
            recordings.append(Recording(sessionID: session.id,
                                        folderName: names[session.id] ?? session.id.uuidString,
                                        sessionJSON: try encoder.encode(session),
                                        audioURL: audioURL))
        }
        return Plan(jamFolderName: name(for: jamSesh.title, fallback: "Jam Session \(jamSesh.id.uuidString.prefix(8))"),
                    recordings: recordings)
    }

    // MARK: - Writing (off the main actor)

    /// Saves everything in `plan` under `root` (normally `defaultRoot`) on a background thread and
    /// returns how many recordings were saved.
    static func export(_ plan: Plan, to root: URL = FolderExport.defaultRoot) async throws -> Int {
        try await Task.detached(priority: .userInitiated) {
            try FolderExport.write(plan, to: root)
        }.value
    }

    /// Writes every recording in `plan` under `root`. Returns the number of recordings written.
    static func write(_ plan: Plan, to root: URL) throws -> Int {
        for recording in plan.recordings {
            try write(recording, jamFolderName: plan.jamFolderName, to: root)
        }
        return plan.recordings.count
    }

    /// Writes one recording's folder, replacing any files already there.
    static func write(_ recording: Recording, jamFolderName: String, to root: URL) throws {
        let folder = destination(in: root, jamFolderName: jamFolderName, recordingFolderName: recording.folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try recording.sessionJSON.write(to: folder.appending(path: sessionFileName), options: .atomic)

        // A take whose audio file went missing still saves its MIDI.
        guard let audioURL = recording.audioURL, FileManager.default.fileExists(atPath: audioURL.path) else { return }
        let copy = folder.appending(path: audioFileName(for: recording.folderName, source: audioURL))
        if FileManager.default.fileExists(atPath: copy.path) {
            try FileManager.default.removeItem(at: copy)
        }
        try FileManager.default.copyItem(at: audioURL, to: copy)
    }

    // MARK: - Names and paths

    /// `<root>/<jam folder>/<recording folder>/`
    static func destination(in root: URL, jamFolderName: String, recordingFolderName: String) -> URL {
        root
            .appending(path: jamFolderName, directoryHint: .isDirectory)
            .appending(path: recordingFolderName, directoryHint: .isDirectory)
    }

    /// "<recording folder name>.m4a", keeping the source's extension.
    static func audioFileName(for recordingFolderName: String, source: URL) -> String {
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension
        return "\(recordingFolderName).\(ext)"
    }

    /// A title made safe for a file or folder name: no slashes or colons, no control characters, no
    /// leading dot (which would hide it), trimmed and capped in length. Nothing left uses `fallback`.
    static func name(for title: String, fallback: String) -> String {
        var name = String(title.unicodeScalars.map { scalar -> Character in
            if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) { return " " }
            return Character(scalar)
        })
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") {
            name = String(name.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if name.count > maxNameLength {
            name = String(name.prefix(maxNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? fallback : name
    }

    /// A folder name per recording, unique within the jam session. Recordings with the same title
    /// (two takes in one minute) get " (2)", " (3)"… in the order they were recorded, so names stay
    /// put as newer takes are added.
    static func recordingFolderNames(for sessions: [RecordingSession]) -> [UUID: String] {
        let ordered = sessions.sorted { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }
        var names: [UUID: String] = [:]
        var used: Set<String> = []
        for session in ordered {
            let base = name(for: session.title, fallback: session.id.uuidString)
            var candidate = base
            var suffix = 2
            // Case-insensitive, as the iPad's file system is.
            while used.contains(candidate.lowercased()) {
                candidate = "\(base) (\(suffix))"
                suffix += 1
            }
            used.insert(candidate.lowercased())
            names[session.id] = candidate
        }
        return names
    }
}
