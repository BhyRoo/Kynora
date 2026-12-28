import Foundation
import Domain

public struct IdleStore: IdleRepository {
    let database: SQLiteDatabase

    public func periods(overlapping interval: DateInterval) async throws -> [IdlePeriod] {
        try await Self.fetch(
            database, "WHERE started_at < ? AND ended_at > ? ORDER BY started_at", [.date(interval.end), .date(interval.start)]
        )
    }

    public func period(id: IdlePeriodID) async throws -> IdlePeriod? {
        try await Self.fetchFirst(database, "WHERE id = ?", [.text(id.rawValue)])
    }
}

extension IdleStore: TableMapping {
    static let table = "idle_periods"
    static let columns = ["id", "started_at", "ended_at", "note"]
    static let updatedColumns = ["ended_at", "note"]

    static func values(_ period: IdlePeriod) -> [SQLValue] {
        [.text(period.id.rawValue), .date(period.startedAt), .date(period.endedAt), .text(period.note)]
    }

    static func decode(_ row: Row) throws -> IdlePeriod {
        let start = row.date("started_at") ?? Date(timeIntervalSince1970: 0)
        return IdlePeriod(
            id: try row.identifier("id", in: "idle period"), startedAt: start,
            endedAt: row.date("ended_at") ?? start, note: row.string("note")
        )
    }
}
