import Foundation

/// A folder of recordings made in one sitting. Sessions point at it with `RecordingSession.jamSeshID`.
struct JamSesh: Identifiable, Sendable, Hashable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date

    /// A blank `title` gets a dated default, so a jam sesh can be named now or later.
    init(id: UUID = UUID(), title: String = "", createdAt: Date = .now) {
        self.id = id
        self.createdAt = createdAt
        self.title = ""
        rename(to: title)
    }

    /// Trims whitespace; a blank title goes back to the dated default.
    mutating func rename(to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        title = trimmed.isEmpty ? Self.defaultTitle(for: createdAt) : trimmed
    }

    /// "Jam Sesh – Dec 2, 3:41 PM"
    static func defaultTitle(for date: Date) -> String {
        "Jam Sesh – " + date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
