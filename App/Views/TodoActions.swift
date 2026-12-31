import SwiftData
import SwiftUI

extension View {
    /// Pressione lunga su un to-do: fatto, rinomina, sposta, pianifica a un orario, elimina.
    func todoActions(_ todo: Todo) -> some View { modifier(TodoActions(todo: todo)) }
}

private struct TodoActions: ViewModifier {
    let todo: Todo
    @Environment(\.modelContext) private var context
    @State private var renaming = false
    @State private var name = ""
    @State private var picking: Pick?
    @State private var error: String?

    enum Pick: Identifiable {
        case day, time
        var id: Self { self }
    }

    func body(content: Content) -> some View {
        let cal = Logic.calendar
        let today = cal.startOfDay(for: .now)
        content
            .contextMenu {
                Button(todo.done ? "Segna da fare" : "Segna fatto", systemImage: todo.done ? "circle" : "checkmark.circle") {
                    todo.toggle()
                }
                Button("Rinomina", systemImage: "pencil") {
                    name = todo.title
                    renaming = true
                }
                Menu("Sposta", systemImage: "calendar") {
                    if todo.day != today {
                        Button("Oggi") { Agenda.shared.move(todo, to: today) }
                    }
                    if let tomorrow = cal.date(byAdding: .day, value: 1, to: today), todo.day != tomorrow {
                        Button("Domani") { Agenda.shared.move(todo, to: tomorrow) }
                    }
                    if let monday = cal.date(byAdding: .weekOfYear, value: 1, to: Logic.weekStart(.now)) {
                        Button("Lunedì prossimo") { Agenda.shared.move(todo, to: monday) }
                    }
                    Button("Scegli giorno…") { picking = .day }
                    if todo.day != nil {
                        Button("Prima o poi (senza giorno)") { Agenda.shared.undate(todo) }
                    }
                }
                if Agenda.shared.access && !todo.done && todo.eventID == nil {
                    Button("Primo spazio libero", systemImage: "sparkles") { firstFree() }
                }
                if Agenda.shared.access && !todo.done {
                    Button(todo.eventID == nil ? "Pianifica a un orario…" : "Cambia orario…", systemImage: "clock") {
                        picking = .time
                    }
                }
                if todo.eventID != nil {
                    Button("Togli dal calendario", systemImage: "calendar.badge.minus") { Agenda.shared.unschedule(todo) }
                }
                if !todo.done && todo.eventID == nil { // lunghezza del blocco quando lo si mette in calendario
                    Picker(selection: Binding(get: { todo.minutes ?? 0 }, set: { todo.minutes = $0 == 0 ? nil : $0 })) {
                        Text("Nessuna").tag(0)
                        ForEach([15, 30, 45, 60, 90, 120, 180], id: \.self) { Text(WeekView.hours($0)).tag($0) }
                    } label: {
                        Label("Durata" + (todo.minutes.map { ": \(WeekView.hours($0))" } ?? ""), systemImage: "hourglass")
                    }
                    .pickerStyle(.menu)
                }
                Button("Elimina", systemImage: "trash", role: .destructive) { Agenda.shared.delete(todo, in: context) }
            }
            // nelle liste: scorri da sinistra per le due cose che si fanno più spesso
            .swipeActions(edge: .leading) {
                Button(todo.done ? "Da fare" : "Fatto", systemImage: todo.done ? "circle" : "checkmark") { todo.toggle() }
                    .tint(.green)
                if !todo.done, let tomorrow = cal.date(byAdding: .day, value: 1, to: today), todo.day != tomorrow {
                    Button("Domani", systemImage: "arrow.right") { Agenda.shared.move(todo, to: tomorrow) }
                        .tint(.orange)
                }
            }
            .alert("Rinomina", isPresented: $renaming) {
                TextField("Titolo", text: $name)
                Button("Salva") {
                    let t = name.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { Agenda.shared.rename(todo, t) }
                }
                Button("Annulla", role: .cancel) {}
            }
            .alert("Nessuno spazio", isPresented: Binding(present: $error)) {
                Button("Ok") { error = nil }
            } message: {
                Text(error ?? "")
            }
            .sheet(item: $picking) { p in
                PickSheet(todo: todo, pick: p).presentationDetents([.medium, .large])
            }
    }
}

extension TodoActions {
    /// Blocco di un'ora nel primo buco del suo giorno (oggi, se non ne ha uno).
    fileprivate func firstFree() {
        let agenda = Agenda.shared
        let day = todo.day ?? Logic.calendar.startOfDay(for: .now)
        guard let start = agenda.firstFree(on: max(day, Logic.calendar.startOfDay(for: .now)), minutes: todo.minutes ?? 60) else {
            error = "Nessun'ora libera \(agenda.windowText) in quel giorno. Scegli tu l'orario o un altro giorno."
            return
        }
        do { try agenda.schedule(todo, at: start) } catch { self.error = "Non salvato: \(error.localizedDescription)" }
    }
}

/// Scelta del giorno (sposta) o dell'orario (pianifica): l'alternativa al trascinamento, anche per VoiceOver.
private struct PickSheet: View {
    let todo: Todo
    let pick: TodoActions.Pick
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date.now
    @State private var minutes = 60
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if pick == .day {
                    DatePicker("Giorno", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
                } else {
                    DatePicker("Inizio", selection: $date)
                    Picker("Durata", selection: $minutes) {
                        ForEach([15, 30, 45, 60, 90, 120, 180], id: \.self) { m in
                            Text(m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)").tag(m)
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(todo.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(pick == .day ? "Sposta" : "Pianifica", action: confirm)
                }
            }
            .onAppear(perform: setup)
        }
    }

    private func setup() {
        let cal = Logic.calendar
        let day = todo.day ?? cal.startOfDay(for: .now)
        if pick == .day {
            date = day
        } else if let e = Agenda.shared.block(of: todo) {
            date = e.startDate
            minutes = max(15, Int(e.endDate.timeIntervalSince(e.startDate) / 60))
        } else {
            // proposta: il primo buco libero di quel giorno (lungo quanto il to-do), se no le 9
            let from = max(day, cal.startOfDay(for: .now))
            minutes = todo.minutes ?? 60
            date = Agenda.shared.firstFree(on: from, minutes: minutes) ?? cal.date(bySettingHour: 9, minute: 0, second: 0, of: from) ?? from
        }
    }

    private func confirm() {
        if pick == .day {
            Agenda.shared.move(todo, to: date)
            dismiss()
            return
        }
        do {
            try Agenda.shared.schedule(todo, at: date, minutes: minutes)
            dismiss()
        } catch {
            self.error = "Non salvato: \(error.localizedDescription)"
        }
    }
}
