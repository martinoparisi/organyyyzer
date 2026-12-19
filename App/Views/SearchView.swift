import EventKit
import SwiftData
import SwiftUI

/// Cerca per nome (o luogo, o note) negli eventi da un anno fa a un anno avanti, nei to-do e nelle note dei giorni.
/// Tocco = va alla giornata.
struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Todo.createdAt, order: .reverse) private var todos: [Todo]
    @Query(sort: \DayNote.day, order: .reverse) private var notes: [DayNote]
    @State private var text = ""
    /// Eventi caricati una volta all'apertura: si filtra in memoria a ogni lettera.
    @State private var all: [EKEvent] = []

    var body: some View {
        let q = text.trimmingCharacters(in: .whitespaces)
        let now = Date.now
        let events = q.isEmpty ? [] : all.filter { e in
            [e.title, e.location, e.notes].contains { $0?.localizedStandardContains(q) ?? false }
        }
        let next = events.filter { $0.endDate >= now }
        let past = events.filter { $0.endDate < now }.reversed()
        let found = q.isEmpty ? [] : Array(todos.filter { $0.title.localizedStandardContains(q) }.prefix(30))
        let foundNotes = q.isEmpty ? [] : Array(notes.filter { $0.text.localizedStandardContains(q) }.prefix(20))
        NavigationStack {
            List {
                if !found.isEmpty {
                    Section("To-do") {
                        ForEach(found) { t in
                            Button { go(t.day) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t.title).strikethrough(t.done)
                                        Text(t.day.map(QuickAddBar.day) ?? "Prima o poi").font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: t.done ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
                                }
                            }
                            .disabled(t.day == nil)
                            .foregroundStyle(.primary)
                        }
                    }
                }
                if !foundNotes.isEmpty {
                    Section("Note") {
                        ForEach(foundNotes) { n in
                            Button { go(n.day) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(QuickAddBar.day(n.day)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(n.text).lineLimit(3)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                if !next.isEmpty { section("Prossimi", Array(next.prefix(50))) }
                if !past.isEmpty { section("Passati", Array(past.prefix(50))) }
                if !q.isEmpty && found.isEmpty && foundNotes.isEmpty && events.isEmpty {
                    ContentUnavailableView.search(text: q)
                }
            }
            .navigationTitle("Cerca")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Eventi, to-do e note")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .task {
                let cal = Logic.calendar
                let start = cal.date(byAdding: .year, value: -1, to: .now) ?? .now
                let end = cal.date(byAdding: .year, value: 1, to: .now) ?? .now
                all = Agenda.shared.events(in: DateInterval(start: start, end: end)).sorted { $0.startDate < $1.startDate }
            }
        }
    }

    private func section(_ title: String, _ list: [EKEvent]) -> some View {
        Section(title) {
            ForEach(list, id: \.self) { e in
                Button { go(e.startDate) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(QuickAddBar.day(e.startDate)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        EventRow(event: e)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
    }

    /// Settimana di quel giorno, con la giornata aperta sopra.
    private func go(_ day: Date?) {
        guard let day else { return }
        Nav.shared.show(day)
        dismiss()
    }
}
