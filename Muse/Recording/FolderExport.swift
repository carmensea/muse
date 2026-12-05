import Foundation

/// Saves a jam session's recordings into the app's Documents folder, which the Files app shows as
/// On My iPad › Muse. From there the user can move or copy them to iCloud Drive themselves.
///
///     <Documents>/Exports/<jam session title>/<recording title>/session.json
///                                                              /<recording title>.m4a
///
/// One recording or the whole jam session at a time. Saving again replaces that recording's folder, so
/// it is safe to repeat after more takes or a trim. Recordings deleted in Muse are not deleted from Exports.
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
    /// folder names are still worked out against the whole jam session (and the jam folder against
    /// every jam session), so a recording lands in the same folder whether saved alone or with the rest.
    @MainActor
    static func plan(for jamSesh: JamSesh, store: any SessionStore, only sessionIDs: Set<UUID>? = nil) throws -> Plan {
        let sessions = try store.list().filter { $0.jamSeshID == jamSesh.id }
        let names = recordingFolderNames(for: sessions)
        let jamNames = folderNames(for: try store.listJamSeshes().map { ($0.id, $0.title) })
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
        let jamFolderName = jamNames[jamSesh.id]
            ?? name(for: jamSesh.title, fallback: "Jam Session \(shortTag(jamSesh.id))")
        return Plan(jamFolderName: jamFolderName, recordings: recordings)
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

    /// Writes one recording's folder, replacing the whole folder so nothing from an earlier save
    /// (such as audio a trim has since dropped) is left behind. The new folder is built next to the
    /// old one and swapped in only once it is complete.
    static func write(_ recording: Recording, jamFolderName: String, to root: URL) throws {
        let fileManager = FileManager.default
        let folder = destination(in: root, jamFolderName: jamFolderName, recordingFolderName: recording.folderName)
        let parent = folder.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        // A leading dot keeps the half-written folder hidden in the Files app.
        let staging = parent.appending(path: ".saving-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try recording.sessionJSON.write(to: staging.appending(path: sessionFileName), options: .atomic)
            // A take whose audio file went missing still saves its MIDI.
            if let audioURL = recording.audioURL, fileManager.fileExists(atPath: audioURL.path) {
                let copy = staging.appending(path: audioFileName(for: recording.folderName, source: audioURL))
                try fileManager.copyItem(at: audioURL, to: copy)
            }
            if fileManager.fileExists(atPath: folder.path) {
                _ = try fileManager.replaceItemAt(folder, withItemAt: staging)
            } else {
                try fileManager.moveItem(at: staging, to: folder)
            }
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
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

    /// A folder name per recording, unique within the jam session.
    static func recordingFolderNames(for sessions: [RecordingSession]) -> [UUID: String] {
        folderNames(for: sessions.map { ($0.id, $0.title) })
    }

    /// A folder name per item, unique among `items`. A title no other item shares is used as is.
    /// Items that share a title each get a tag from their own id, such as "Dec 5, 2026 [3f9a1c]".
    /// Because the tag depends only on the item itself, trimming, reordering or deleting other items
    /// never moves a folder onto another one's name.
    static func folderNames(for items: [(id: UUID, title: String)]) -> [UUID: String] {
        let bases = Dictionary(uniqueKeysWithValues: items.map { ($0.id, name(for: $0.title, fallback: $0.id.uuidString)) })
        // Case-insensitive, as the iPad's file system is.
        var counts: [String: Int] = [:]
        for base in bases.values { counts[base.lowercased(), default: 0] += 1 }
        var names: [UUID: String] = [:]
        for (id, base) in bases {
            if counts[base.lowercased(), default: 0] > 1 {
                let tag = " [\(shortTag(id))]"
                names[id] = String(base.prefix(maxNameLength - tag.count)) + tag
            } else {
                names[id] = base
            }
        }
        return names
    }

    /// The first six hex digits of `id`, lowercased.
    static func shortTag(_ id: UUID) -> String {
        String(id.uuidString.prefix(6)).lowercased()
    }
}
