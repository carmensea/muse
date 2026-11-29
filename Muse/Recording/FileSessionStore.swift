import Foundation

/// Sessions on disk: `<root>/<uuid>/session.json`, with any audio next to it in the same folder.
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
