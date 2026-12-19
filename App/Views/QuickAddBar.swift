import EventKit
import SwiftData
import SwiftUI

/// «dentista giovedì 15:30» → evento nel calendario; «latte domani» → to-do.
/// Chiusa è un + rotondo in basso a destra; aperta, il campo con anteprima e suggerimenti. Dopo, per qualche secondo, «Annulla».
struct QuickAddBar: View {
    /// Giorno usato quando la frase non ne dice uno.
    let base: Date
    @Environment(\.modelContext) private var context
    @State private var text = ""
    @State private var feedback: String?
    @State private var undo: Undo?
    @State private var hide: Task<Void, Never>?
    @FocusState private var focused: Bool
    /// Campo aperto (dal +, o dal controllo «Aggiungi»); si richiude se si esce senza aver scritto niente.
    @State private var open = false
    /// Titoli di eventi e to-do degli ultimi due mesi, i più usati prima: suggeriti mentre si scrive la prima parola.
    @State private var recent: [String] = []

    /// Cosa togliere se si tocca «Annulla».
    private enum Undo {
        case event(String)
        case todo(Todo)
        /// Nota del giorno com'era prima.
        case note(Date, String)
        case goal(Date, UUID)
    }

    var body: some View {
        let typing = !text.trimmingCharacters(in: .whitespaces).isEmpty
        let preview = QuickAdd.parse(text, base: base).map(Agenda.shared.resolved)
        VStack(spacing: 6) {
            let hints = suggestions
            if !hints.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(hints, id: \.self) { h in
                            Button(h) { text = h + " " }
                                .font(.caption).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .accessibilityLabel("Suggerimenti")
            }
            if open && typing {
                Label(Self.describe(preview) + clash(preview) + calendarHint(preview), systemImage: Self.icon(preview))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .glassEffect(in: .capsule)
                    .accessibilityLabel("Anteprima: \(Self.describe(preview))")
            } else if open, let feedback {
                done(feedback)
            }
            if open {
                HStack {
                    TextField("Cosa e quando? «latte domani»", text: $text)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(add)
                        .task { focused = true } // appena compare: tastiera su
                    Button("Aggiungi", systemImage: "arrow.up.circle.fill", action: add)
                        .labelStyle(.iconOnly)
                        .font(.title)
                        .disabled(!typing)
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .glassEffect(in: .capsule)
                .transition(.scale(scale: 0.2, anchor: .bottomTrailing).combined(with: .opacity))
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    if let feedback { done(feedback) }
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.snappy) { open = true }
                    } label: {
                        Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                    }
                    .glassEffect(.regular.tint(Theme.current).interactive(), in: .circle)
                    .accessibilityLabel("Aggiungi")
                    .accessibilityHint("Scrivi un evento o un to-do")
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(.default, value: feedback)
        .animation(.default, value: typing)
        .animation(.snappy, value: open)
        .sensoryFeedback(.success, trigger: feedback) { _, new in new != nil && undo != nil }
        .onChange(of: focused) { _, now in
            if now { loadRecent() } else if text.trimmingCharacters(in: .whitespaces).isEmpty { open = false } // uscito senza scrivere
        }
        .onChange(of: Nav.shared.wantsAdd, initial: true) { _, wants in
            guard wants else { return }
            Nav.shared.wantsAdd = false
            open = true
        }
    }

    /// «Evento: Palestra, lunedì 18:00 · Annulla», per qualche secondo dopo l'invio.
    private func done(_ feedback: String) -> some View {
        HStack(spacing: 10) {
            Text(feedback).foregroundStyle(.secondary).lineLimit(2)
            if undo != nil {
                Button("Annulla", action: revert).bold()
            }
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(in: .capsule)
        .transition(.opacity)
    }

    /// Nomi che cominciano come la prima parola scritta (solo finché è una parola); a barra vuota, i più usati.
    private var suggestions: [String] {
        guard focused, !text.contains(" ") else { return [] }
        if text.isEmpty { return Array(recent.prefix(4)) }
        return Array(recent.filter {
            $0.range(of: text, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
                && $0.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
        }.prefix(4))
    }

    private func loadRecent() {
        var count: [String: Int] = [:]
        let since = Date.now.addingTimeInterval(-60 * 86400)
        let todos = (try? context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.createdAt > since }))) ?? []
        for t in Agenda.shared.recent.compactMap(\.title) + todos.map(\.title) {
            let t = t.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { count[t, default: 0] += 1 }
        }
        recent = count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    private func add() {
        // invio a vuoto: si chiude la tastiera
        if text.trimmingCharacters(in: .whitespaces).isEmpty { focused = false; return }
        guard let q = QuickAdd.parse(text, base: base) else {
            show("Scrivi anche cosa, non solo quando", undo: nil)
            return
        }
        if q.goal {
            let week = Logic.weekStart(q.day)
            let g = Goal(text: q.title)
            context.weekNote(week).goals.append(g)
            show("Obiettivo della settimana \(WeekPicker.title(week))", undo: .goal(week, g.id))
        } else if q.note {
            let before = context.dayNote(q.day).text
            context.appendNote(q.title, to: q.day)
            show("Nota di \(Self.day(q.day))", undo: .note(q.day, before))
        } else if q.isEvent {
            let agenda = Agenda.shared
            let e = agenda.newEvent(q)
            let id: String?
            do {
                id = try agenda.save(e)
            } catch {
                show(agenda.access ? "Evento non salvato: \(error.localizedDescription)" : "Consenti l'accesso al Calendario", undo: nil)
                return
            }
            show("Evento: \(q.title), \(Self.when(agenda.resolved(q)))" + overlap(e), undo: id.map(Undo.event))
        } else {
            let t = Todo(title: q.title, day: q.someday ? nil : q.day)
            t.minutes = q.minutes
            context.insert(t)
            show(q.someday ? "To-do senza giorno: \(q.title)" : "To-do: \(q.title), \(Self.day(q.day))",
                 undo: .todo(t))
        }
        text = ""
        focused = true // tastiera aperta per il prossimo: si scrivono spesso più cose di fila
    }

    private func revert() {
        switch undo {
        case .event(let id):
            // dalla prima volta in poi: un evento che si ripete sparisce tutto
            if let e = Agenda.shared.event(id) { try? Agenda.shared.store.remove(e, span: .futureEvents, commit: true) }
        case .todo(let t):
            if t.modelContext != nil, !t.isDeleted { context.delete(t) } // già eliminato nel frattempo: niente
        case .note(let day, let before):
            context.dayNote(day).text = before
        case .goal(let week, let id):
            context.weekNote(week).goals.removeAll { $0.id == id }
        case nil:
            break
        }
        show("Annullato", undo: nil)
    }

    /// « · si sovrappone a «Riunione»» se c'è già qualcosa a quell'ora.
    private func overlap(_ e: EKEvent) -> String {
        guard !e.isAllDay, !e.hasRecurrenceRules else { return "" }
        let other = Agenda.shared.events(in: DateInterval(start: e.startDate, end: e.endDate))
            .first { !$0.isAllDay && $0.eventIdentifier != e.eventIdentifier && $0.availability != .free }
        return other.map { " · si sovrappone a «\($0.title ?? "")»" } ?? ""
    }

    /// Già nell'anteprima: « · si sovrappone a «Cena»» (una volta sola, con orario).
    private func clash(_ q: QuickAdd?) -> String {
        guard let q, q.isEvent, q.repeats == nil, !q.monthly, let s = q.start, let e = q.end, e > s else { return "" }
        let other = Agenda.shared.events(in: DateInterval(start: s, end: e)).first { !$0.isAllDay && $0.availability != .free }
        return other.map { " · si sovrappone a «\($0.title ?? "")»" } ?? ""
    }

    /// « · in Lavoro», o l'avviso se «#tag» non corrisponde a nessun calendario.
    private func calendarHint(_ q: QuickAdd?) -> String {
        guard let q, !q.note, !q.goal else { return "" }
        guard let tag = q.category else {
            // senza #: dove andrà se un evento con lo stesso nome c'è già (solo se non è il calendario di default)
            let agenda = Agenda.shared
            guard q.isEvent, let c = agenda.usualCalendar(for: q.title),
                  c.calendarIdentifier != agenda.defaultCalendar?.calendarIdentifier else { return "" }
            return " · in \(c.title)"
        }
        if !q.isEvent { return " · #\(tag) vale solo per gli eventi" } // i to-do non hanno calendario
        return Agenda.shared.calendar(matching: tag).map { " · in \($0.title)" } ?? " · #\(tag)? va nel calendario di default"
    }

    static func icon(_ q: QuickAdd?) -> String {
        guard let q else { return "questionmark.circle" }
        return q.note ? "note.text" : q.goal ? "target" : q.isEvent ? "calendar" : "checklist"
    }

    /// Anteprima mentre si scrive.
    static func describe(_ q: QuickAdd?) -> String {
        guard let q else { return "Scrivi anche cosa, non solo quando" }
        if q.goal { return "Obiettivo della settimana \(WeekPicker.title(Logic.weekStart(q.day))): \(q.title)" }
        if q.note { return "Nota di \(day(q.day)): \(q.title)" }
        if q.isEvent { return "Evento «\(q.title)» · \(when(q))" }
        let length = q.minutes.map { " · \(WeekView.hours($0))" } ?? ""
        if q.someday { return "To-do «\(q.title)» · senza giorno" + length }
        return "To-do «\(q.title)» · \(day(q.day))" + length
    }

    /// «giovedì 17»; col mese se è oltre la settimana che viene, così «15 gennaio» non sembra domani.
    static func day(_ d: Date) -> String {
        let far = d > Date.now.addingTimeInterval(6 * 86400) || d < Logic.calendar.startOfDay(for: .now)
        return far ? d.formatted(.dateTime.weekday(.wide).day().month(.wide)) : d.formatted(.dateTime.weekday(.wide).day())
    }

    /// «giovedì 17, 15:30», «ogni lun e gio, 07:00», «ogni giorno, tutto il giorno».
    static func when(_ q: QuickAdd) -> String {
        if let u = q.until {
            return "dal \(q.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) al \(u.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), tutto il giorno"
        }
        var time = q.start.map { $0.formatted(date: .omitted, time: .shortened) } ?? "tutto il giorno"
        if let s = q.start, let e = q.end { time = "\(time)–\(e.formatted(date: .omitted, time: .shortened))" + (Logic.calendar.isDate(s, inSameDayAs: e) ? "" : " del giorno dopo") }
        if q.monthly { return "ogni mese il \(q.day.formatted(.dateTime.day())), dal \(day(q.day)), \(time)" }
        guard let days = q.repeats else {
            return "\(day(q.day)), \(time)"
        }
        if days.isEmpty { return "ogni giorno, \(time)" }
        let names = days.map { Logic.calendar.shortWeekdaySymbols[($0 - 1) % 7] }
        return "ogni \(names.formatted(.list(type: .and))), \(time)"
    }

    private func show(_ s: String, undo: Undo?) {
        feedback = s
        self.undo = undo
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 3 : 6))
            if !Task.isCancelled {
                feedback = nil
                self.undo = nil
            }
        }
    }
}
