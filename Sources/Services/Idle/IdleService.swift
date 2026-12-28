import Foundation
import os
import Domain

/// Notices when nobody is at the Mac and keeps those times, so a running
/// task's chart shows them. Task time itself is never changed.
public actor IdleService {
    private static let logger = Logger(subsystem: "com.kynora.app", category: "idle")
    /// A break in idle time this short was a bump of the desk.
    private static let joinable: TimeInterval = 60

    private let store: any IdleRepository
    private let sessions: any WorkSessionRepository
    private let plans: any DailyPlanRepository
    private let writer: any PersistenceWriting
    private let calendar: CalendarService
    private let reader: any ActivityReading
    private let reminders: ReminderScheduler
    private let timeSource: any TimeSource
    private let settings: any SettingsProviding
    private var tracker = IdleTracker()

    init(
        store: any IdleRepository, sessions: any WorkSessionRepository, plans: any DailyPlanRepository,
        writer: any PersistenceWriting, calendar: CalendarService, reader: any ActivityReading,
        reminders: ReminderScheduler, timeSource: any TimeSource, settings: any SettingsProviding
    ) {
        self.store = store
        self.sessions = sessions
        self.plans = plans
        self.writer = writer
        self.calendar = calendar
        self.reader = reader
        self.reminders = reminders
        self.timeSource = timeSource
        self.settings = settings
    }

    private var preferences: IdlePreferences { settings.current.idle }

    /// Nobody there at the last look.
    public var isIdle: Bool { preferences.isEnabled && tracker.isIdle(limitMinutes: preferences.limitMinutes) }

    /// Called every few seconds. Returns whether something was recorded.
    @discardableResult
    public func check() async -> Bool {
        let preferences = preferences
        guard preferences.isEnabled else {
            // Turned on again later, it starts from then.
            tracker = IdleTracker()
            return false
        }
        guard let gap = tracker.observe(reader.read(at: timeSource.now), limitMinutes: preferences.limitMinutes) else { return false }
        do {
            let recorded = try await record(gap, limitMinutes: preferences.limitMinutes)
            guard !recorded.isEmpty else { return false }
            let minutes = recorded.reduce(0) { $0 + $1.minutes }
            if preferences.notifiesOnReturn, minutes >= preferences.limitMinutes { await reminders.notifyIdle(minutes: minutes) }
            return true
        } catch {
            Self.logger.error("Idle time not recorded: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func record(_ gap: DateInterval, limitMinutes: Int) async throws -> [IdlePeriod] {
        let current = settings.current, dates = timeSource.calendar
        let days = dates.epochDay(for: gap.start)...dates.epochDay(for: gap.end)
        let dayPlans = Dictionary(
            try await plans.plans(in: days.lowerBound.value...days.upperBound.value).map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var counted = try await sessions.sessions(in: gap.start...gap.end).map {
            DateInterval(start: $0.startedAt, end: max($0.startedAt, $0.endedAt ?? gap.end))
        }
        for value in days.lowerBound.value...days.upperBound.value {
            let day = EpochDay(value), plan = dayPlans[day]
            guard current.isWorkingDay(day, calendar: dates) || plan?.isConfirmed == true else { continue }
            let hours = plan?.workingHours(settings: current) ?? WorkingHours(settings: current)
            counted.append(DateInterval(
                start: dates.date(day: day, minutesFromMidnight: hours.window.lowerBound),
                end: hours.window.upperBound >= 24 * 60
                    ? dates.date(from: day.adding(days: 1)) : dates.date(day: day, minutesFromMidnight: hours.window.upperBound)
            ))
        }
        // Without the calendar the time still counts; it can be removed by hand.
        let meetings = ((try? await calendar.events(in: days)) ?? [])
            .filter { $0.blocksTime && !$0.needsResponse }
            .map { DateInterval(start: $0.start, end: $0.end) }

        var changes = ChangeSet()
        for piece in IdleTime.pieces(of: gap, counted: counted, meetings: meetings, limitMinutes: limitMinutes, calendar: dates) {
            let before = DateInterval(start: piece.start.addingTimeInterval(-Self.joinable), end: piece.start.addingTimeInterval(1))
            if var previous = try await store.periods(overlapping: before).last, previous.note == nil,
               dates.epochDay(for: previous.startedAt) == dates.epochDay(for: piece.start) {
                previous.endedAt = max(previous.endedAt, piece.end)
                changes.idlePeriods.append(previous)
            } else {
                changes.idlePeriods.append(IdlePeriod(startedAt: piece.start, endedAt: piece.end))
            }
        }
        if !changes.isEmpty { try await writer.commit(changes) }
        return changes.idlePeriods
    }

    // MARK: - Looking

    /// Periods in these days. Recorded ones never cross midnight.
    public func periods(in days: ClosedRange<Int>) async throws -> [IdlePeriod] {
        let dates = timeSource.calendar
        return try await store.periods(overlapping: DateInterval(
            start: dates.date(from: EpochDay(days.lowerBound)), end: dates.date(from: EpochDay(days.upperBound).adding(days: 1))
        ))
    }

    /// The idle part of the given sessions.
    public func slices(in sessions: [WorkSession]) async throws -> [IdleSlice] {
        let now = timeSource.now
        guard let start = sessions.map(\.startedAt).min() else { return [] }
        let end = max(start, sessions.map { $0.endedAt ?? now }.max() ?? now)
        return IdleTime.slices(try await store.periods(overlapping: DateInterval(start: start, end: end)), in: sessions, now: now)
    }

    /// Today's latest period that says nothing yet.
    public func latestWithoutNote() async throws -> IdlePeriod? {
        let today = timeSource.today.value
        return try await periods(in: today...today).last { $0.note == nil }
    }

    // MARK: - Correcting

    /// An empty note removes it.
    public func setNote(_ id: IdlePeriodID, _ note: String) async throws {
        guard var period = try await store.period(id: id) else { throw DomainError.notFound(entity: "Idle period", id: id.rawValue) }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        period.note = trimmed.isEmpty ? nil : trimmed
        var changes = ChangeSet()
        changes.idlePeriods = [period]
        try await writer.commit(changes)
    }

    /// The user was working after all, reading or talking.
    public func markNotIdle(_ id: IdlePeriodID) async throws {
        var changes = ChangeSet()
        changes.deletedIdleIDs = [id]
        try await writer.commit(changes)
    }
}
