import Foundation

public typealias IdlePeriodID = Identifier<IdlePeriod>

/// A stretch of time without anyone at the Mac. It belongs to no task: what a
/// task was idle is the part that overlaps its work sessions, which stays
/// right when two tasks run at once or a session is changed.
public struct IdlePeriod: Identifiable, Hashable, Codable, Sendable {
    public var id: IdlePeriodID
    public var startedAt: Date
    public var endedAt: Date
    /// What the user was doing, in their words.
    public var note: String?

    public init(id: IdlePeriodID = IdlePeriodID(), startedAt: Date, endedAt: Date, note: String? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = max(startedAt, endedAt)
        self.note = note
    }

    public var interval: DateInterval { DateInterval(start: startedAt, end: endedAt) }
    public var minutes: Int { Int(interval.duration / 60) }
}

public struct IdlePreferences: Hashable, Codable, Sendable {
    public static let defaultQuickNotes = ["Ambil air minum", "Toilet", "Diskusi", "Makan", "Ibadah", "Telepon"]

    public var isEnabled = true
    /// Minutes without keyboard or mouse before it counts as idle.
    public var limitMinutes = 5
    /// Offered when adding a note.
    public var quickNotes = Self.defaultQuickNotes
    /// Ask for a note when the user is back.
    public var notifiesOnReturn = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? isEnabled
        limitMinutes = max(1, try container.decodeIfPresent(Int.self, forKey: .limitMinutes) ?? limitMinutes)
        quickNotes = try container.decodeIfPresent([String].self, forKey: .quickNotes) ?? quickNotes
        notifiesOnReturn = try container.decodeIfPresent(Bool.self, forKey: .notifiesOnReturn) ?? notifiesOnReturn
    }
}
