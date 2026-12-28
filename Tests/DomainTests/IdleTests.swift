import Foundation
import Testing
@testable import Domain

@Suite("Idle time")
struct IdleTests {
    private let calendar = Fixture.calendar()
    private func at(_ time: String, day: String = "2026-03-03") -> Date { Fixture.date("\(day) \(time)", calendar: calendar) }
    private func span(_ from: String, _ to: String) -> DateInterval { DateInterval(start: at(from), end: at(to)) }

    /// Reads as macOS would: `input` is the last input, `slept` the sleep so far.
    private func reading(_ time: String, input: String, slept: TimeInterval = 0, isAway: Bool = false, countsSleep: Bool = false) -> IdleReading {
        let now = at(time)
        let since = now.timeIntervalSince(at(input))
        return IdleReading(
            at: now, uptime: now.timeIntervalSince1970 - slept,
            secondsSinceInput: countsSleep ? since : max(0, since - slept), isAway: isAway
        )
    }

    @Test("Idle runs from the last input, not from when the limit was reached")
    func countsFromLastInput() {
        var tracker = IdleTracker()
        _ = tracker.observe(reading("09:59", input: "09:59"), limitMinutes: 5)
        #expect(tracker.observe(reading("10:00", input: "10:00"), limitMinutes: 5) == nil)
        #expect(tracker.observe(reading("10:04", input: "10:00"), limitMinutes: 5) == nil)
        #expect(!tracker.isIdle(limitMinutes: 5))
        #expect(tracker.observe(reading("10:06", input: "10:00"), limitMinutes: 5) == nil)
        #expect(tracker.isIdle(limitMinutes: 5))
        #expect(tracker.observe(reading("10:20", input: "10:20"), limitMinutes: 5) == span("10:00", "10:20"))
        #expect(!tracker.isIdle(limitMinutes: 5))
    }

    @Test("A pause shorter than the limit is not idle, unless the screen was locked")
    func shortPauses() {
        for isLocked in [false, true] {
            var tracker = IdleTracker()
            _ = tracker.observe(reading("10:00", input: "10:00"), limitMinutes: 5)
            _ = tracker.observe(reading("10:01", input: "10:00", isAway: isLocked), limitMinutes: 5)
            #expect(tracker.isIdle(limitMinutes: 5) == isLocked)
            let ended = tracker.observe(reading("10:03", input: "10:03"), limitMinutes: 5)
            #expect(ended == (isLocked ? span("10:00", "10:03") : nil))
        }
    }

    @Test("Input on a locked screen does not end the idle time")
    func lockedInput() {
        var tracker = IdleTracker()
        _ = tracker.observe(reading("10:00", input: "10:00"), limitMinutes: 5)
        #expect(tracker.observe(reading("10:10", input: "10:10", isAway: true), limitMinutes: 5) == nil)
        #expect(tracker.observe(reading("10:30", input: "10:30"), limitMinutes: 5) == span("10:00", "10:30"))
    }

    @Test("Sleep counts, whether or not macOS counts it since the last input", arguments: [false, true])
    func sleep(countsSleep: Bool) {
        var tracker = IdleTracker()
        _ = tracker.observe(reading("10:00", input: "10:00"), limitMinutes: 5)
        // Awake for a moment without the user: still away.
        #expect(tracker.observe(reading("10:40", input: "10:00", slept: 1800, countsSleep: countsSleep), limitMinutes: 5) == nil)
        #expect(tracker.observe(reading("11:00", input: "11:00", slept: 3000, countsSleep: countsSleep), limitMinutes: 5) == span("10:00", "11:00"))
    }

    @Test("Nothing before Kynora started is claimed, and a clock set back starts over")
    func startingOver() {
        var tracker = IdleTracker()
        _ = tracker.observe(reading("10:00", input: "08:00"), limitMinutes: 5)
        #expect(tracker.observe(reading("10:01", input: "10:01"), limitMinutes: 5) == nil)
        #expect(tracker.observe(reading("09:00", input: "09:00"), limitMinutes: 5) == nil)
        #expect(tracker.observe(reading("09:01", input: "09:01"), limitMinutes: 5) == nil)
    }

    @Test("Only counted time is kept, without meetings, one piece per day")
    func pieces() {
        let kept = IdleTime.pieces(
            of: span("16:00", "19:00"), counted: [span("09:00", "17:00"), span("16:30", "18:00")],
            meetings: [span("16:32", "17:00")], limitMinutes: 5, calendar: calendar
        )
        #expect(kept == [span("16:00", "16:32"), span("17:00", "18:00")])
        // Two minutes beside a meeting are not worth a note.
        #expect(IdleTime.pieces(
            of: span("09:58", "11:00"), counted: [span("09:00", "17:00")], meetings: [span("10:00", "11:00")],
            limitMinutes: 5, calendar: calendar
        ).isEmpty)
        let night = DateInterval(start: at("23:00"), end: at("08:00", day: "2026-03-04"))
        #expect(IdleTime.pieces(of: night, counted: [night], meetings: [], limitMinutes: 5, calendar: calendar)
            == [DateInterval(start: at("23:00"), end: at("00:00", day: "2026-03-04")),
                DateInterval(start: at("00:00", day: "2026-03-04"), end: at("08:00", day: "2026-03-04"))])
    }

    @Test("The Gantt shows idle on every task that ran, and the rest on its own row")
    func gantt() {
        let day = Fixture.day("2026-03-03", calendar: calendar)
        let a = Fixture.task("A", day: day, start: 9 * 60, estimate: 60), b = Fixture.task("B", day: day)
        let sessions = [
            a.id: [WorkSession(taskID: a.id, startedAt: at("09:00"), endedAt: at("10:00"))],
            b.id: [WorkSession(taskID: b.id, startedAt: at("09:50"), endedAt: at("10:05"))],
        ]
        let idle = [IdlePeriod(startedAt: at("09:45"), endedAt: at("10:15"))]
        let rows = DayGanttBuilder(calendar: calendar, defaultEstimateMinutes: 30)
            .rows(day: day, tasks: [a, b], sessions: sessions, idle: idle, now: at("12:00"))
        #expect(rows.map(\.idleMinutes) == [15, 15, 10])
        #expect(rows.last?.subject == .idle)
        #expect(rows.last?.idle.map(\.start) == [10 * 60 + 5])
        // Task time is not cut.
        #expect(rows[0].actualMinutes == 60)
        #expect(DayGanttBuilder(calendar: calendar, defaultEstimateMinutes: 30)
            .rows(day: day, tasks: [a], sessions: sessions, now: at("12:00")).count == 1)
    }

    @Test("The summary groups by note, whatever its case, and puts missing notes last")
    func summary() {
        let summary = IdleSummary([
            IdlePeriod(startedAt: at("09:00"), endedAt: at("09:30")),
            IdlePeriod(startedAt: at("10:00"), endedAt: at("10:05"), note: "Toilet"),
            IdlePeriod(startedAt: at("11:00"), endedAt: at("11:05"), note: "toilet"),
            IdlePeriod(startedAt: at("12:00"), endedAt: at("12:20"), note: "Makan"),
        ])
        #expect(summary.minutes == 60)
        #expect(summary.reasons.map(\.note) == ["Makan", "Toilet", nil])
        #expect(summary.reasons.map(\.count) == [1, 2, 1])
    }

    @Test("Preferences survive saving, and settings without them get the defaults")
    func preferences() throws {
        var settings = AppSettings.default
        settings.idle.limitMinutes = 12
        settings.idle.quickNotes = ["Kopi"]
        settings.idle.isEnabled = false
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).idle == IdlePreferences())
        #expect(IdlePreferences().limitMinutes == 5)
    }

    @Test("The changelog is read by version, without what is not released")
    func changelog() {
        let log = Changelog(markdown: """
        # Changelog

        Words.

        ## [Unreleased]

        ### Added

        - Secret

        ## [0.4.0] - 2026-12-28

        ### Added

        - One
          goes on
        - Two

        ### Fixed

        - Three

        ## [0.3.2] - 2026-12-24
        """)
        #expect(log.releases.map(\.version) == ["0.4.0", "0.3.2"])
        #expect(log.releases[0].date == "2026-12-28")
        #expect(log.releases[0].sections.map(\.title) == ["Added", "Fixed"])
        #expect(log.releases[0].sections[0].items == ["One goes on", "Two"])
    }
}
