import SwiftUI
import Domain
import Services

/// Says what an idle period was for: a quick note, the user's own words, or
/// that it was not idle at all.
struct IdleNoteEditor: View {
    @Environment(AppModel.self) private var app
    var period: IdlePeriod
    var onDone: () -> Void
    @ViewState private var note: String

    init(period: IdlePeriod, onDone: @escaping () -> Void) {
        self.period = period
        self.onDone = onDone
        _note = ViewState(wrappedValue: period.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Idle for \(formatMinutes(period.minutes))").font(.headline)
                Text("\(app.formattedTime(period.startedAt)) – \(app.formattedTime(period.endedAt))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !app.settings.idle.quickNotes.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(app.settings.idle.quickNotes, id: \.self) { quick in
                        Button { save(quick) } label: {
                            Text(verbatim: quick).lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                    }
                }
            }
            TextField("What were you doing?", text: $note)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save(note) }
            HStack {
                Button("Not idle") {
                    let id = period.id
                    act { try await $0.idle.markNotIdle(id) }
                }
                .help("You were working, for example reading or talking. The idle mark is removed.")
                Spacer()
                Button("Cancel", role: .cancel, action: onDone).keyboardShortcut(.cancelAction)
                Button("Save") { save(note) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func save(_ note: String) {
        let id = period.id
        act { try await $0.idle.setNote(id, note) }
    }

    private func act(_ change: @escaping @Sendable (AppEnvironment) async throws -> Void) {
        let environment = app.environment
        Task { if await app.perform({ try await change(environment) }) { onDone() } }
    }
}

/// One idle period in a list; its note opens the editor.
struct IdleRow: View {
    @Environment(AppModel.self) private var app
    var period: IdlePeriod
    /// The part to show, when only some of it concerns this list.
    var interval: DateInterval?
    var showsDay = false
    @ViewState private var isEditing = false

    var body: some View {
        let shown = interval ?? period.interval
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.idle).frame(width: 10, height: 10).accessibilityHidden(true)
            Text((showsDay ? "\(app.dayLabel(app.calendar.epochDay(for: shown.start))) · " : "")
                + "\(app.formattedTime(shown.start)) – \(app.formattedTime(shown.end))")
                .foregroundStyle(.secondary)
            Text(formatMinutes(Int(shown.duration / 60))).monospacedDigit()
            Spacer(minLength: 8)
            Button { isEditing = true } label: {
                if let note = period.note { Text(verbatim: note).lineLimit(1) } else { Text("Add note") }
            }
            .buttonStyle(.link)
            .popover(isPresented: $isEditing) { IdleNoteEditor(period: period) { isEditing = false } }
        }
        .font(.caption)
    }
}

/// Today's idle time: how much, what for, and what still needs a note.
struct TodayIdleCard: View {
    var periods: [IdlePeriod]

    var body: some View {
        let summary = IdleSummary(periods)
        let open = periods.filter { $0.note == nil }
        Card("Idle", subtitle: "\(formatMinutes(summary.minutes)) away from the Mac today", systemImage: "moon.zzz") {
            VStack(alignment: .leading, spacing: 10) {
                IdleReasons(summary: summary)
                if !open.isEmpty {
                    SectionLabel(text: "Without a note", count: open.count)
                    ForEach(open) { IdleRow(period: $0) }
                }
            }
        }
    }
}

/// Idle time per note, as bars.
struct IdleReasons: View {
    var summary: IdleSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(summary.reasons) { reason in
                HStack(spacing: 10) {
                    Group {
                        if let note = reason.note { Text(verbatim: note) } else { Text("No note yet").foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
                    ProgressView(value: Double(reason.minutes), total: Double(max(1, summary.minutes))).tint(Theme.idle)
                    Text("\(formatMinutes(reason.minutes)) · \(reason.count)×")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Idle time while one task was running.
struct TaskIdleCard: View {
    var slices: [IdleSlice]

    var body: some View {
        if !slices.isEmpty {
            Card("Idle", subtitle: "\(formatMinutes(IdleTime.minutes(slices))) while this task was running", systemImage: "moon.zzz") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(slices.reversed()) { IdleRow(period: $0.period, interval: $0.interval, showsDay: true) }
                }
            }
        }
    }
}

struct IdleSettingsSection: View {
    @Binding var preferences: IdlePreferences
    @ViewState private var newNote = ""

    var body: some View {
        Section("Idle") {
            Toggle("Record idle time", isOn: $preferences.isEnabled)
            Group {
                MinutesPicker(title: "Idle after", minutes: $preferences.limitMinutes, presets: [3, 5, 10, 15])
                Toggle("Ask for a note when I am back", isOn: $preferences.notifiesOnReturn)
                LabeledContent("Quick notes") {
                    VStack(alignment: .trailing, spacing: 6) {
                        ForEach(preferences.quickNotes, id: \.self) { note in
                            HStack(spacing: 6) {
                                Text(verbatim: note)
                                Button { preferences.quickNotes.removeAll { $0 == note } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove \(note)")
                            }
                        }
                        HStack(spacing: 6) {
                            TextField("New quick note", text: $newNote, prompt: Text("New note"))
                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 160).onSubmit(add)
                            Button("Add", action: add).disabled(trimmed.isEmpty)
                        }
                    }
                }
            }
            .disabled(!preferences.isEnabled)
            Text("No keyboard or mouse for this long, a locked screen, the screen saver or sleep shows as grey on the running task. Task time itself does not change, and accepted meetings are left out. Kynora only sees how long ago the last input was, never what you type.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var trimmed: String { newNote.trimmingCharacters(in: .whitespaces) }

    private func add() {
        guard !trimmed.isEmpty else { return }
        if !preferences.quickNotes.contains(trimmed) { preferences.quickNotes.append(trimmed) }
        newNote = ""
    }
}
