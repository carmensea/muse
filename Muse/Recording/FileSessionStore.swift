import Foundation

/// Sessions on disk: `<root>/<uuid>/session.json`, with any audio next to it in the same folder.
/// Jam seshes are one list in `<root>/jamseshes.json`; a session joins one through its `jamSeshID`,
/// so session folders never move and `directory(for:)` stays put.
@MainActor
final class FileSessionStore: SessionStore {
    enum StoreError: LocalizedError {
        case notFound(UUID)

        var errorDescription: String? {
            switch self {
            case .notFound(let id): "No session with id \(id.uuidString)."
            }
        }
    }

    static let sessionFileName = "session.json"
    static let jamSeshesFileName = "jamseshes.json"

    let rootURL: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    /// Application Support/Muse/Sessions, which iOS backs up and never purges.
    convenience init() {
        self.init(rootURL: URL.applicationSupportDirectory.appending(path: "Muse/Sessions"))
    }

    func list() throws -> [RecordingSession] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        let folders = try FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil,
                                                                  options: .skipsHiddenFiles)
        // A folder without a readable session.json (corrupt, half-written) is skipped, not fatal.
        return folders.compactMap { try? read(sessionFile(in: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func load(id: UUID) throws -> RecordingSession {
        let file = sessionFile(in: folder(for: id))
        guard FileManager.default.fileExists(atPath: file.path) else { throw StoreError.notFound(id) }
        return try read(file)
    }

    func save(_ session: RecordingSession) throws {
        let folder = try directory(for: session.id)
        try encoder.encode(session).write(to: sessionFile(in: folder), options: .atomic)
    }

    /// Removes the session and every file in its folder. Deleting a missing session is not an error.
    func delete(id: UUID) throws {
        let folder = folder(for: id)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    func directory(for id: UUID) throws -> URL {
        let folder = folder(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func listJamSeshes() throws -> [JamSesh] {
        try readJamSeshes().sorted { $0.createdAt > $1.createdAt }
    }

    func saveJamSesh(_ jamSesh: JamSesh) throws {
        var all = try readJamSeshes()
        if let index = all.firstIndex(where: { $0.id == jamSesh.id }) {
            all[index] = jamSesh
        } else {
            all.append(jamSesh)
        }
        try writeJamSeshes(all)
    }

    func deleteJamSesh(id: UUID) throws {
        // Sessions first: if this fails partway, the jam sesh is still listed with what's left in it.
        for session in try list() where session.jamSeshID == id {
            try delete(id: session.id)
        }
        var all = try readJamSeshes()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all.remove(at: index)
        try writeJamSeshes(all)
    }

    private var jamSeshesFile: URL {
        rootURL.appending(path: Self.jamSeshesFileName)
    }

    /// The saved jam seshes. A file that can't be decoded (cut short, or from a newer version) is
    /// moved aside and treated as empty, so its recordings still show, loose, and new jam seshes work.
    private func readJamSeshes() throws -> [JamSesh] {
        guard FileManager.default.fileExists(atPath: jamSeshesFile.path) else { return [] }
        let data = try Data(contentsOf: jamSeshesFile)
        do {
            return try JSONDecoder().decode([JamSesh].self, from: data)
        } catch {
            debugLog("unreadable \(Self.jamSeshesFileName), moving it aside: \(error)")
            let aside = rootURL.appending(path: "jamseshes-unreadable-\(UUID().uuidString).json")
            // Start over only once the old file is safe; otherwise the next save would overwrite it.
            do {
                try FileManager.default.moveItem(at: jamSeshesFile, to: aside)
            } catch {
                try FileManager.default.copyItem(at: jamSeshesFile, to: aside)
            }
            return []
        }
    }

    private func writeJamSeshes(_ jamSeshes: [JamSesh]) throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try encoder.encode(jamSeshes).write(to: jamSeshesFile, options: .atomic)
    }

    private func folder(for id: UUID) -> URL {
        rootURL.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func sessionFile(in folder: URL) -> URL {
        folder.appending(path: Self.sessionFileName)
    }

    private func read(_ file: URL) throws -> RecordingSession {
        try JSONDecoder().decode(RecordingSession.self, from: Data(contentsOf: file))
    }
}
