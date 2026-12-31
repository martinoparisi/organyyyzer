import EventKit
import SwiftData
import SwiftUI

// MARK: settimane tipo che si ripetono da sole

extension Agenda {
    /// Da `weekStart` ogni settimana fino a `until` compreso (nil = senza fine): un evento che si ripete per blocco,
    /// nel Calendario (va avanti anche ad app chiusa). Le altre settimane tipo che si accavallano si fermano: in quei giorni vale questa.
    @discardableResult
    func repeatTemplate(_ t: WeekTemplate, from weekStart: Date, until: Date?, all: [WeekTemplate]) throws -> Int {
        for other in all where other.overlaps(from: weekStart, until: until) {
            stopRepeating(other, from: weekStart)
        }
        let cal = Logic.calendar
        let end = until.flatMap { cal.date(bySettingHour: 23, minute: 59, second: 59, of: $0) }
        // copie singole della prima settimana (settimana tipo applicata una volta): con la ripetizione sarebbero doppioni
        let single = events(in: Logic.week(weekStart)).filter { !$0.hasRecurrenceRules && $0.calendar.allowsContentModifications }
        var ids: [String] = []
        for b in t.blocks {
            guard let d = Logic.blockDates(weekStart: weekStart, weekday: b.weekday, startMinutes: b.startMinutes, minutes: b.minutes)
            else { continue }
            let c = store.calendar(withIdentifier: b.calendarID).flatMap { $0.allowsContentModifications ? $0 : nil }
            let e = newEvent(title: b.title, start: d.start, end: d.end, calendar: c)
            e.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: end.map { EKRecurrenceEnd(end: $0) }))
            if let id = try save(e) { ids.append(id) }
            for dup in single where dup.title == b.title && dup.startDate == d.start && dup.endDate == d.end {
                try? store.remove(dup, span: .thisEvent, commit: true)
            }
        }
        t.series = ids
        t.repeatFrom = weekStart
        t.repeatUntil = until.map { cal.startOfDay(for: $0) }
        return ids.count
    }

    /// Da `day` in poi la settimana tipo non si ripete più; prima resta com'era. Se non era ancora cominciata, sparisce.
    func stopRepeating(_ t: WeekTemplate, from day: Date) {
        let cutoff = Logic.calendar.startOfDay(for: day)
        for id in t.series {
            guard let e = store.event(withIdentifier: id) else { continue } // prima ripetizione della serie
            if e.startDate >= cutoff {
                try? store.remove(e, span: .futureEvents, commit: true)
            } else {
                e.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(end: cutoff.addingTimeInterval(-1)))]
                try? store.save(e, span: .futureEvents, commit: true)
            }
        }
        if let from = t.repeatFrom, from >= cutoff {
            t.series = []
            t.repeatFrom = nil
            t.repeatUntil = nil
        } else {
            t.repeatUntil = Logic.calendar.date(byAdding: .day, value: -1, to: cutoff)
        }
    }
}

/// «Ripeti ogni settimana»: quale settimana tipo, dalla settimana mostrata fino a che giorno.
struct RepeatTemplate: View {
    let weekStart: Date
    let templates: [WeekTemplate]
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: UUID?
    @State private var limited = true
    @State private var until = Date.now
    @State private var error: String?

    var body: some View {
        let t = templates.first { $0.id == chosen }
        let stopping = templates.filter { $0.id != chosen && $0.overlaps(from: weekStart, until: limited ? until : nil) }
        NavigationStack {
            Form {
                Section {
                    Picker("Settimana tipo", selection: $chosen) {
                        ForEach(templates) { Text("\($0.name) · \($0.blocks.count) blocchi").tag(Optional($0.id)) }
                    }
                    LabeledContent("Dalla settimana", value: WeekPicker.title(weekStart))
                    Toggle("Fino a un giorno", isOn: $limited)
                    if limited {
                        DatePicker("Fino al", selection: $until, in: weekStart..., displayedComponents: .date)
                            .environment(\.calendar, Logic.calendar)
                    }
                } footer: {
                    Text(limited ? "Ogni settimana fino a quel giorno compreso, poi basta." : "Ogni settimana finché non la fermi o non scegli un'altra settimana tipo.")
                }
                if let text = t?.repeatText() {
                    Section { Text("Ora: \(text). Si rifà da questa settimana con le date nuove.").foregroundStyle(.secondary) }
                }
                if !stopping.isEmpty {
                    Section {
                        ForEach(stopping) { Label("«\($0.name)» si ferma da questa settimana", systemImage: "stop.circle") }
                    } footer: {
                        Text("Una settimana tipo alla volta: le settimane prima restano com'erano.")
                    }
                }
            }
            .navigationTitle("Ripeti ogni settimana")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ripeti") { start(t) }.disabled(t?.blocks.isEmpty ?? true)
                }
            }
            .alert("Errore", isPresented: Binding(present: $error)) {
                Button("Ok") { error = nil }
            } message: {
                Text(error ?? "")
            }
            .onAppear {
                // proposta: quella già in uso, se no la prima; fino a tre mesi da qui
                chosen = (templates.first { $0.repeatText() != nil } ?? templates.first)?.id
                until = Logic.calendar.date(byAdding: .month, value: 3, to: weekStart) ?? weekStart
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func start(_ t: WeekTemplate?) {
        guard let t else { return }
        do {
            try Agenda.shared.repeatTemplate(t, from: weekStart, until: limited ? until : nil, all: templates)
            dismiss()
        } catch {
            self.error = "Non salvata: \(error.localizedDescription)"
        }
    }
}
