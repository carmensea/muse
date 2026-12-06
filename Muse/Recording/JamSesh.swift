import Foundation

/// A jam session: a folder of recordings made in one sitting. Sessions point at it with `RecordingSession.jamSeshID`.
struct JamSesh: Identifiable, Sendable, Hashable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date

    /// A blank `title` gets the date as its title, so a jam session can be named now or later.
    init(id: UUID = UUID(), title: String = "", createdAt: Date = .now) {
        self.id = id
        self.createdAt = createdAt
        self.title = ""
        rename(to: title)
    }

    /// Trims whitespace; a blank title goes back to the date.
    mutating func rename(to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        title = trimmed.isEmpty ? Self.defaultTitle(for: createdAt) : trimmed
    }

    /// The day it was started, e.g. "Dec 5, 2026" in the US.
    static func defaultTitle(for date: Date, locale: Locale = .autoupdatingCurrent,
                             timeZone: TimeZone = .autoupdatingCurrent) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
    }
}
