import Foundation

/// Saves a jam session's recordings into the app's Documents folder, which the Files app shows as
/// On My iPad › Muse. From there the user can move or copy them to iCloud Drive themselves.
///
///     <Documents>/Exports/<jam session title>/<recording title>/session.json
///                                                              /<recording title>.m4a
///
/// One recording or the whole jam session at a time. Saving again replaces the files Muse wrote, so it
/// is safe to repeat after more takes or a trim; other files in the folder are left alone. Recordings deleted in Muse are not deleted from Exports.
///
/// Gather a `Plan` on the main actor (it reads the store), then hand it to `export(_:)`, which copies
/// the files off the main actor.
enum FolderExport {
    /// The folder inside Documents that holds every export.
    static let exportsFolderName = "Exports"
    static let sessionFileName = "session.json"
    /// Longest folder name we write; the Files app copes badly with very long names. The audio copy
    /// adds its extension to its folder's name.
    static let maxNameLength = 80
    /// iOS allows 255 UTF-8 bytes per name. Capping titles at 180 (measured both as given and
    /// decomposed, whichever is longer) leaves room
    /// for the id tag, the audio extension and the hidden temporary copy's name.
    static let maxNameBytes = 180
    /// Zero-width space and byte order mark; bidirectional controls are caught by `isBidiControl`.
    private static let hiddenScalars: Set<UInt32> = [0x200B, 0xFEFF]
    /// Whitespace, plus joiners with nothing to join at either end.
    private static let edgeTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200C}\u{200D}"))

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
        /// The session as the store has it. Written as session.json with its audio file name set to
        /// the copy actually in the export folder (see `write`).
        var session: RecordingSession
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

    /// Reads the jam session's recordings from `store`. Pass `sessionIDs` to save only those recordings.
    @MainActor
    static func plan(for jamSesh: JamSesh, store: any SessionStore, only sessionIDs: Set<UUID>? = nil) throws -> Plan {
        let sessions = try store.list().filter { $0.jamSeshID == jamSesh.id }
        let names = recordingFolderNames(for: sessions)

        var recordings: [Recording] = []
        for session in sessions where sessionIDs?.contains(session.id) ?? true {
            let audioURL = try session.audio.map { try store.directory(for: session.id).appending(path: $0.fileName) }
            recordings.append(Recording(sessionID: session.id,
                                        folderName: names[session.id] ?? session.id.uuidString,
                                        session: session,
                                        audioURL: audioURL))
        }
        return Plan(jamFolderName: folderName(title: jamSesh.title, id: jamSesh.id, fallback: "Jam Session"),
                    recordings: recordings)
    }

    // MARK: - Writing (off the main actor)

    /// Saves everything in `plan` under `root` (normally `defaultRoot`) on a background thread and
    /// returns how many recordings were saved.
    static func export(_ plan: Plan, to root: URL = FolderExport.defaultRoot) async throws -> Int {
        try await writer.write(plan, to: root)
    }

    /// Every save in the app goes through this one actor, so saves run one after another even if
    /// the screen that started one has gone. Its method never suspends, so calls can't interleave.
    private static let writer = Writer()

    private actor Writer {
        func write(_ plan: Plan, to root: URL) throws -> Int {
            try FolderExport.write(plan, to: root)
        }
    }

    /// Writes every recording in `plan` under `root`. Returns the number of recordings written.
    static func write(_ plan: Plan, to root: URL) throws -> Int {
        for recording in plan.recordings {
            try write(recording, jamFolderName: plan.jamFolderName, to: root)
        }
        return plan.recordings.count
    }

    /// Writes one recording's folder. Only the exact files Muse writes are touched (session.json and
    /// "<folder name>.<audio ext>"), so anything the user added in the Files app stays. The audio
    /// is copied under a hidden temporary name and swapped in whole; session.json is written after
    /// it, so a failed audio copy leaves the earlier save as it was.
    static func write(_ recording: Recording, jamFolderName: String, to root: URL) throws {
        let fileManager = FileManager.default
        let jamFolder = root.appending(path: jamFolderName, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: jamFolder, withIntermediateDirectories: true)
        let folder = destination(in: root, jamFolderName: jamFolderName, recordingFolderName: recording.folderName)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        // Left over from a save the app was killed in the middle of; cleared first to free the space.
        for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix(".") && name.hasSuffix(partialSuffix) {
            try? fileManager.removeItem(at: folder.appending(path: name))
        }

        let audioSourceIsMissing = recording.audioURL.map { !fileManager.fileExists(atPath: $0.path) } ?? false
        let newAudioName = recording.audioURL.flatMap {
            audioSourceIsMissing ? nil : audioFileName(for: recording.folderName, source: $0)
        }

        // session.json names the audio file that will be beside it: the new copy, or the earlier copy
        // kept because the source went missing (its own extension first); with neither, no audio.
        // Encoded before any file is touched, so an encoding error leaves the earlier save intact.
        var exported = recording.session
        if exported.audio != nil {
            var keptAudioName: String?
            if audioSourceIsMissing {
                let ownExtension = recording.audioURL?.pathExtension.lowercased() ?? ""
                let order = [ownExtension] + audioExtensions.sorted().filter { $0 != ownExtension }
                keptAudioName = order.lazy
                    .compactMap { existingItem(named: "\(recording.folderName).\($0)", in: folder)?.lastPathComponent }
                    .first
            }
            if let name = newAudioName ?? keptAudioName {
                exported.audio?.fileName = name
            } else {
                exported.audio = nil
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let sessionData = try encoder.encode(exported)

        var written: String?
        if let audioURL = recording.audioURL, let name = newAudioName {
            let copy = folder.appending(path: name)
            let partial = folder.appending(path: ".\(name).\(UUID().uuidString)\(partialSuffix)")
            do {
                try fileManager.copyItem(at: audioURL, to: partial)
                if let existing = existingItem(named: name, in: folder) {
                    _ = try fileManager.replaceItemAt(existing, withItemAt: partial)
                    // The file system ignores case, so make the name match exactly (".M4A" → ".m4a").
                    if existing.lastPathComponent != name { try? fileManager.moveItem(at: existing, to: copy) }
                } else {
                    try fileManager.moveItem(at: partial, to: copy)
                }
            } catch {
                try? fileManager.removeItem(at: partial)
                throw error
            }
            written = name
        }

        try sessionData.write(to: folder.appending(path: sessionFileName), options: .atomic)

        // A take whose audio file went missing on this device keeps its earlier exported audio: it may
        // be the last copy. Otherwise remove copies under another extension, or all of them if a trim
        // dropped the audio.
        if !audioSourceIsMissing {
            for ext in audioExtensions {
                let name = "\(recording.folderName).\(ext)"
                guard written?.caseInsensitiveCompare(name) != .orderedSame,
                      let stale = existingItem(named: name, in: folder) else { continue }
                try? fileManager.removeItem(at: stale)
            }
        }
    }

    /// The item in `folder` whose name matches `name` ignoring case, as the iPad's file system does.
    private static func existingItem(named name: String, in folder: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.first { $0.caseInsensitiveCompare(name) == .orderedSame }.map { folder.appending(path: $0) }
    }

    private static let partialSuffix = ".partial"
    /// Extensions of audio copies Muse may have written; only these exact names are cleaned up.
    private static let audioExtensions: Set<String> = ["m4a", "caf", "wav", "aac", "aif", "aiff", "mp3"]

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
        var name = String(title.unicodeScalars.compactMap { scalar -> Character? in
            if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
            // Invisible characters that flip text direction or hide in a name are dropped. Other
            // format characters (joiners, flag tags, soft hyphens) are kept.
            if scalar.properties.isBidiControl || hiddenScalars.contains(scalar.value) { return nil }
            if scalar.properties.generalCategory == .control || CharacterSet.newlines.contains(scalar) { return " " }
            return Character(scalar)
        })
        name = name.trimmingCharacters(in: edgeTrim)
        // By scalar: a dot followed by a combining mark or joiner is one Character that still hides it.
        while name.unicodeScalars.first == "." {
            name = String(name.unicodeScalars.dropFirst()).trimmingCharacters(in: edgeTrim)
        }
        if name.count > maxNameLength {
            name = String(name.prefix(maxNameLength))
        }
        // Measured both as given and decomposed, as the file system may store accents and Hangul
        // split apart, while some symbols (such as the Kelvin sign) only shrink when decomposed.
        while max(name.utf8.count, name.decomposedStringWithCanonicalMapping.utf8.count) > maxNameBytes {
            name.removeLast()
        }
        name = name.trimmingCharacters(in: edgeTrim)
        return name.isEmpty ? fallback : name
    }

    /// A folder name per recording.
    static func recordingFolderNames(for sessions: [RecordingSession]) -> [UUID: String] {
        folderNames(for: sessions.map { ($0.id, $0.title) }, fallback: "Recording")
    }

    /// A folder name per item: its cleaned-up title plus a tag from its own id, such as
    /// "Dec 5, 2026 [3f9a1c2b]". Jam sessions default to the date and takes to the minute, so titles
    /// repeat often; the tag keeps every folder separate, and because it depends only on the item
    /// itself, a folder's name never changes when other items are added, renamed or deleted.
    /// Renaming the item itself saves to a new folder; the old one is left for the user.
    static func folderNames(for items: [(id: UUID, title: String)], fallback: String) -> [UUID: String] {
        var names: [UUID: String] = [:]
        for item in items { names[item.id] = folderName(title: item.title, id: item.id, fallback: fallback) }
        return names
    }

    static func folderName(title: String, id: UUID, fallback: String) -> String {
        let tag = " [\(shortTag(id))]"
        let base = name(for: title, fallback: fallback)
        return String(base.prefix(maxNameLength - tag.count)).trimmingCharacters(in: edgeTrim) + tag
    }

    /// The first eight hex digits of `id`, lowercased.
    static func shortTag(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }
}
