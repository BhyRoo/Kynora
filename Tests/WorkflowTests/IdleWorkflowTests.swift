import Foundation
import Testing
@testable import Domain
@testable import Persistence
@testable import Services

/// Someone who touches the Mac only when the test says so.
private final class FakeActivity: ActivityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var lastInput = Date.distantPast
    private var isLocked = false

    func touch(_ date: Date) { lock.withLock { lastInput = date; isLocked = false } }
    func lockScreen() { lock.withLock { isLocked = true } }

    func read(at now: Date) -> IdleReading {
        lock.withLock {
            IdleReading(at: now, uptime: now.timeIntervalSince1970, secondsSinceInput: now.timeIntervalSince(lastInput), isAway: isLocked)
        }
    }
}

@Suite("Idle time, end to end")
struct IdleWorkflowTests {
    private struct Setup {
        var environment: AppEnvironment
        var clock: MutableClock
        var notifications: RecordingNotificationService
        var activity: FakeActivity

        /// Away from now on for `minutes`, then back.
        @discardableResult
        func away(_ minutes: Int) async -> Bool {
            activity.touch(clock.now)
            await environment.idle.check()
            clock.advance(minutes: minutes)
            await environment.idle.check()
            clock.advance(minutes: 1)
            activity.touch(clock.now)
            return await environment.idle.check()
        }

        func today() async throws -> [IdlePeriod] {
            let day = environment.timeSource.today.value
            return try await environment.idle.periods(in: day...day)
        }
    }

    /// Monday 10:00, inside the default working hours.
    private func makeSetup(
        _ start: String = "2026-03-02 10:00", events: [CalendarEvent] = [], _ edit: (inout AppSettings) -> Void = { _ in }
    ) async throws -> Setup {
        var settings = AppSettings.default
        edit(&settings)
        let clock = MutableClock(now: TestSupport.date(start), calendar: TestSupport.calendar)
        let notifications = RecordingNotificationService(), activity = FakeActivity()
        let environment = try await AppEnvironment.inMemory(
            timeSource: clock, settings: settings, notifications: notifications,
            calendarSource: StaticCalendarSource(events: events), activity: activity
        )
        return Setup(environment: environment, clock: clock, notifications: notifications, activity: activity)
    }

    @Test("Time away is kept, shown on the running task, and never cut from it")
    func recorded() async throws {
        let setup = try await makeSetup()
        let task = try await setup.environment.tasks.quickCapture("Write report today")
        _ = try await setup.environment.tasks.start(task.id)
        #expect(await setup.away(9))

        let period = try #require(try await setup.today().first)
        #expect(period.minutes == 10)
        #expect(period.startedAt == TestSupport.date("2026-03-02 10:00"))
        let sessions = try await setup.environment.tasks.sessions(for: task.id)
        #expect(IdleTime.minutes(try await setup.environment.idle.slices(in: sessions)) == 10)
        #expect(sessions.count == 1 && sessions[0].isRunning)
        #expect(setup.notifications.pending.contains { $0.category == .idle })
    }

    @Test("The limit, the switch and the notification follow Settings")
    func settings() async throws {
        let patient = try await makeSetup { $0.idle.limitMinutes = 15 }
        #expect(await patient.away(9) == false)
        #expect(await patient.away(20))

        let off = try await makeSetup { $0.idle.isEnabled = false }
        #expect(await off.away(30) == false)
        #expect(await off.environment.idle.isIdle == false)

        let quiet = try await makeSetup { $0.idle.notifiesOnReturn = false }
        #expect(await quiet.away(9))
        #expect(!quiet.notifications.pending.contains { $0.category == .idle })
    }

    @Test("Evenings count only while a task runs")
    func workingHours() async throws {
        let setup = try await makeSetup("2026-03-02 20:00")
        #expect(await setup.away(30) == false)
        let task = try await setup.environment.tasks.quickCapture("Late work today")
        _ = try await setup.environment.tasks.start(task.id)
        #expect(await setup.away(30))
    }

    @Test("An accepted meeting is not idle; an unanswered one says nothing")
    func meetings() async throws {
        func meeting(_ participation: CalendarEvent.Participation) -> CalendarEvent {
            CalendarEvent(
                id: "m", calendarID: "c", calendarTitle: "Work", title: "Sync",
                start: TestSupport.date("2026-03-02 10:00"), end: TestSupport.date("2026-03-02 11:00"), participation: participation
            )
        }
        let accepted = try await makeSetup(events: [meeting(.accepted)]) { $0.calendarSyncEnabled = true }
        #expect(await accepted.away(40) == false)
        let pending = try await makeSetup(events: [meeting(.pending)]) { $0.calendarSyncEnabled = true }
        #expect(await pending.away(40))
    }

    @Test("A bump of the desk does not split idle time; a noted period is left alone")
    func joining() async throws {
        let setup = try await makeSetup()
        await setup.away(9)
        await setup.away(9)
        #expect(try await setup.today().map(\.minutes) == [20])
        try await setup.environment.idle.setNote(try #require(try await setup.today().first).id, "Makan")
        await setup.away(9)
        #expect(try await setup.today().map(\.minutes) == [20, 10])
    }

    @Test("A note can be added, changed and removed, and a period can be not idle")
    func correcting() async throws {
        let setup = try await makeSetup()
        await setup.away(9)
        let id = try #require(try await setup.environment.idle.latestWithoutNote()).id
        try await setup.environment.idle.setNote(id, "  Toilet ")
        #expect(try await setup.today().map(\.note) == ["Toilet"])
        #expect(try await setup.environment.idle.latestWithoutNote() == nil)
        try await setup.environment.idle.setNote(id, "Diskusi")
        #expect(try await setup.today().map(\.note) == ["Diskusi"])
        try await setup.environment.idle.setNote(id, " ")
        #expect(try await setup.today().map(\.note) == [nil])
        try await setup.environment.idle.markNotIdle(id)
        #expect(try await setup.today().isEmpty)
        await #expect(throws: DomainError.self) { try await setup.environment.idle.setNote(id, "x") }
    }

    @Test("A locked screen is idle at once, so screenshots can stop")
    func locked() async throws {
        let setup = try await makeSetup()
        setup.activity.touch(setup.clock.now)
        await setup.environment.idle.check()
        #expect(await setup.environment.idle.isIdle == false)
        setup.activity.lockScreen()
        await setup.environment.idle.check()
        #expect(await setup.environment.idle.isIdle)
    }

    @Test("Idle time travels in the archive, is filtered by month and is erased with the rest")
    func archive() async throws {
        let setup = try await makeSetup()
        await setup.away(9)
        let data = try await setup.environment.backup.exportArchive()
        let other = try await makeSetup()
        try await other.environment.importArchive(data)
        #expect(try await other.today() == (try await setup.today()))

        let archive = try BackupService.decodeArchive(data)
        var preferences = CloudBackupPreferences()
        preferences.months = 1
        let calendar = TestSupport.calendar
        #expect(archive.limited(to: preferences, today: setup.environment.timeSource.today, calendar: calendar).idlePeriods.count == 1)
        #expect(archive.limited(to: preferences, today: setup.environment.timeSource.today.adding(days: 90), calendar: calendar).idlePeriods.isEmpty)

        try await setup.environment.stack.erase(.work)
        #expect(try await setup.today().isEmpty)
    }

    @Test("Excel lists idle time per task and on a sheet of its own")
    func excel() async throws {
        let setup = try await makeSetup()
        let range = ReportRange.day(setup.environment.timeSource.today)
        #expect(try await !setup.environment.export.workbook(for: range).sheets.contains { $0.name == "Idle" })
        let task = try await setup.environment.tasks.quickCapture("Write report today")
        _ = try await setup.environment.tasks.start(task.id)
        await setup.away(9)
        let report = try await setup.environment.export.reportData(for: range)
        #expect(report.idleMinutes(for: try #require(report.tasks.first)) == 10)
        #expect(try await setup.environment.export.workbook(for: range).sheets.contains { $0.name == "Idle" })
    }
}
