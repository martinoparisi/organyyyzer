import EventKit
import SwiftData
import SwiftUI

/// La settimana: un giorno alla volta (striscia dei 7 giorni sopra, timeline sotto) o tutta in griglia.
struct WeekView: View {
    @Environment(\.modelContext) private var context
    @State private var agenda = Agenda.shared
    @State private var nav = Nav.shared
    @State private var editing: EditTarget?
    @State private var naming = false
    @State private var templateName = ""
    @State private var applying: WeekTemplate?
    @State private var copyingPrevious = false
    /// Eventi appena creati in blocco: si possono togliere tutti insieme.
    @State private var created: [String]?
    @State private var createFailed = 0
    @State private var error: String?
    @State private var searching = false
    @State private var repeating = false
    @Query(sort: \Todo.createdAt) private var todos: [Todo]
    @Query(sort: \WeekTemplate.createdAt) private var templates: [WeekTemplate]
    @AppStorage("weekGrid") private var grid = false

    var body: some View {
        let range = Logic.week(weekStart)
        let events = agenda.events(in: range)
        NavigationStack {
            VStack(spacing: 0) {
                if agenda.asked && !agenda.access { // senza Calendario sarebbe tutto vuoto senza dire perché
                    AccessBanner().padding().frame(maxWidth: .infinity, alignment: .leading).background(.fill.tertiary)
                }
                if grid {
                    weekGrid(events, range: range)
                } else {
                    strip(events).padding(.horizontal, 8)
                    Divider()
                    DayView(day: nav.day).id(nav.day)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .principal) { WeekPicker(weekStart: $nav.weekStart) }
                ToolbarItem(placement: .topBarLeading) {
                    Button(grid ? "Giorno" : "Settimana", systemImage: grid ? "calendar.day.timeline.left" : "rectangle.split.3x1") {
                        withAnimation { grid.toggle() }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Cerca", systemImage: "magnifyingglass") { searching = true }
                    menu(events)
                }
            }
            .safeAreaInset(edge: .bottom) { QuickAddBar(base: grid ? base : nav.day) }
            .sheet(item: $editing) { EventSheet(target: $0) }
            .sheet(isPresented: $searching) { SearchView() }
            .sheet(isPresented: $repeating) { RepeatTemplate(weekStart: weekStart, templates: templates) }
            .alert("Salva come settimana tipo", isPresented: $naming) {
                TextField("Nome, es. Settimana lavoro", text: $templateName)
                Button("Salva") { saveTemplate(events) }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Si salvano gli eventi con orario di questa settimana, tranne quelli che si ripetono già e quelli dei calendari in sola lettura.")
            }
            .confirmationDialog("Applica settimana tipo", isPresented: Binding(present: $applying), presenting: applying) { t in
                Button("Crea \(t.blocks.count) eventi") { apply(t) }
                Button("Annulla", role: .cancel) { applying = nil }
            } message: { t in
                Text("«\(t.name)» nella settimana \(WeekPicker.title(weekStart)). Gli eventi vanno nel calendario di ogni blocco.")
            }
            .confirmationDialog("Copia la settimana scorsa", isPresented: $copyingPrevious) {
                Button("Copia in questa settimana", action: copyPrevious)
            } message: {
                Text("Gli eventi con orario della settimana prima, stessi giorni e stesse ore, nei loro calendari. Routine e doppioni restano fuori.")
            }
            .alert("Fatto", isPresented: Binding(present: $created), presenting: created) { ids in
                Button("Ok", role: .cancel) { created = nil }
                if !ids.isEmpty { Button(ids.count == 1 ? "Toglilo" : "Togli i \(ids.count) eventi", role: .destructive) { undoCreated(ids) } }
            } message: { ids in
                Text((ids.isEmpty ? "Niente di nuovo: quegli eventi ci sono già." : ids.count == 1 ? "Creato 1 evento in questa settimana." : "Creati \(ids.count) eventi in questa settimana.")
                     + (createFailed > 0 ? " \(createFailed) non creati." : ""))
            }
            .alert("Errore", isPresented: Binding(present: $error)) {
                Button("Ok") { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
    }

    private var weekStart: Date { nav.weekStart }

    private func weekGrid(_ events: [EKEvent], range: DateInterval) -> some View {
        WeekGrid(weekStart: weekStart, events: events,
                 openTodos: Set(todos.filter { !$0.done }.compactMap(\.day)),
                 tray: todos.filter { !$0.done && $0.eventID == nil && ($0.day.map(range.contains) ?? true) },
                 doneBlocks: Set(todos.filter(\.done).compactMap(\.eventID)),
                 open: { editing = EditTarget($0) },
                 create: agenda.access ? { editing = EditTarget(agenda.newEvent(start: $0), new: true) } : nil)
    }

    /// Giorno usato dall'inserimento rapido quando la frase non ne dice uno.
    private var base: Date {
        Logic.week(weekStart).contains(.now) ? .now : weekStart
    }


    /// I 7 giorni in fila: tocco = quel giorno sotto, swipe = settimana prima o dopo. La barretta è il tempo pianificato.
    private func strip(_ events: [EKEvent]) -> some View {
        HStack(spacing: 0) {
            ForEach(Logic.days(of: weekStart), id: \.self) { day in
                let isToday = Logic.calendar.isDateInToday(day)
                let selected = day == nav.day
                let m = planned(day, events)
                let open = todos.filter { $0.day == day && !$0.done }.count
                Button { withAnimation(.snappy) { nav.day = day } } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(isToday ? .bold : .regular))
                            .foregroundStyle(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        // giorno mostrato: cerchio pieno; oggi (se non è quello mostrato): numero colorato
                        Text(day.formatted(.dateTime.day()))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(selected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .frame(width: 34, height: 34)
                            .background { if selected { Circle().fill(.tint) } }
                        load(day, events)
                        Circle().fill(open > 0 ? Color.orange : .clear).frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(m > 0 ? Self.hours(m) : "niente") in calendario, \(open) to-do da fare")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height), abs(v.translation.width) > 60 else { return }
            withAnimation { shift(v.translation.width < 0 ? 1 : -1) }
        })
        .sensoryFeedback(.selection, trigger: nav.day)
    }

    /// Barretta del giorno a colori di categoria: lunga 32 punti a 10 ore.
    @ViewBuilder private func load(_ day: Date, _ events: [EKEvent]) -> some View {
        let timed = events.filter { !$0.isAllDay }
        let mins = Logic.minutesByCategory(timed.map { Logic.Span(key: $0.calendar.calendarIdentifier, start: $0.startDate, end: $0.endDate) },
                                           in: Logic.day(day))
        let colors = Dictionary(timed.map { ($0.calendar.calendarIdentifier, $0.calendar.color) }, uniquingKeysWith: { a, _ in a })
        let segs = mins.sorted { $0.value > $1.value }
        let scale = 32 / CGFloat(max(600, segs.map(\.value).reduce(0, +)))
        if segs.isEmpty {
            Capsule().fill(.tint.opacity(0.15)).frame(width: 6, height: 4)
        } else {
            HStack(spacing: 1) {
                ForEach(segs, id: \.key) { k, v in
                    Capsule().fill(colors[k] ?? .gray).frame(width: max(3, CGFloat(v) * scale), height: 4)
                }
            }
        }
    }

    private func shift(_ n: Int) {
        nav.weekStart = Logic.calendar.date(byAdding: .weekOfYear, value: n, to: weekStart) ?? weekStart
    }

    /// Minuti occupati da eventi con orario in quel giorno (le sovrapposizioni contano una volta).
    private func planned(_ day: Date, _ events: [EKEvent]) -> Int {
        Logic.busyMinutes(events.filter { !$0.isAllDay }.map { (start: $0.startDate!, end: $0.endDate!) }, in: Logic.day(day))
    }

    static func hours(_ m: Int) -> String {
        m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)"
    }

    private func menu(_ events: [EKEvent]) -> some View {
        Menu("Settimana tipo", systemImage: "square.stack.3d.up") {
            Button("Salva come settimana tipo", systemImage: "square.and.arrow.down") {
                templateName = ""
                naming = true
            }
            .disabled(!agenda.access)
            Button("Copia la settimana scorsa", systemImage: "doc.on.doc") { copyingPrevious = true }
                .disabled(!agenda.access)
            if !templates.isEmpty {
                Button("Ripeti ogni settimana…", systemImage: "repeat") { repeating = true }
                    .disabled(!agenda.access)
                Menu("Applica solo a questa settimana", systemImage: "square.and.arrow.up") {
                    ForEach(templates) { t in Button(t.name) { applying = t } }
                }
                .disabled(!agenda.access)
            }
        }
    }

    /// Eventi con orario di una settimana come blocchi. Solo calendari propri (quelli in sola lettura non si copiano)
    /// e niente routine (si ripetono già da sole) né blocchi dei to-do (sono una volta sola).
    private func blocks(_ events: [EKEvent], weekStart: Date) -> [Block] {
        let linked = Set(todos.compactMap(\.eventID))
        return events.filter { !$0.isAllDay && !$0.hasRecurrenceRules && $0.calendar.allowsContentModifications
            && !linked.contains($0.eventIdentifier ?? "") }.compactMap { e -> Block? in
            guard let b = Logic.block(start: e.startDate, end: e.endDate, weekStart: weekStart) else { return nil }
            return Block(weekday: b.weekday, startMinutes: b.startMinutes, minutes: b.minutes, title: e.title ?? "",
                         calendarID: e.calendar.calendarIdentifier)
        }
    }

    private func saveTemplate(_ events: [EKEvent]) {
        let blocks = blocks(events, weekStart: weekStart)
        guard !blocks.isEmpty else {
            error = "In questa settimana non ci sono eventi con orario da salvare (restano fuori quelli che si ripetono e quelli dei calendari in sola lettura)."
            return
        }
        let name = templateName.trimmingCharacters(in: .whitespaces)
        context.insert(WeekTemplate(name: name.isEmpty ? "Settimana tipo" : name, blocks: blocks))
    }

    /// La settimana prima, copiata in questa (gli eventi già uguali non si duplicano).
    private func copyPrevious() {
        guard let prev = Logic.calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart) else { return }
        let b = blocks(agenda.events(in: Logic.week(prev)), weekStart: prev)
        if b.isEmpty {
            error = "La settimana scorsa non ha eventi con orario da copiare (restano fuori routine e calendari in sola lettura)."
        } else {
            create(b)
        }
    }

    private func apply(_ t: WeekTemplate) {
        applying = nil
        create(t.blocks)
    }

    private func create(_ blocks: [Block]) {
        var failed = 0
        var made: [String] = []
        // già applicata (anche a metà): non si duplicano i blocchi uguali
        let existing = Set(agenda.events(in: Logic.week(weekStart)).map { "\($0.title ?? "")@\($0.startDate.timeIntervalSince1970)" })
        for b in blocks {
            guard let d = Logic.blockDates(weekStart: weekStart, weekday: b.weekday, startMinutes: b.startMinutes, minutes: b.minutes),
                  !existing.contains("\(b.title)@\(d.start.timeIntervalSince1970)")
            else { continue }
            let cal = agenda.store.calendar(withIdentifier: b.calendarID).flatMap { $0.allowsContentModifications ? $0 : nil }
            do {
                if let id = try agenda.save(agenda.newEvent(title: b.title, start: d.start, end: d.end, calendar: cal)) { made.append(id) }
            } catch {
                failed += 1
            }
        }
        // un avviso solo: se qualcosa è stato creato, i mancati vanno nel suo messaggio
        createFailed = failed
        if made.isEmpty && failed > 0 {
            error = "\(failed) eventi su \(blocks.count) non creati."
        } else {
            created = made // vuoto = c'era già tutto
        }
    }

    /// Toglie gli eventi appena creati da settimana tipo o copia.
    /// Gli id arrivano dall'alert: quando parte il tasto, `created` può essere già stato azzerato dalla chiusura.
    private func undoCreated(_ ids: [String]) {
        for id in ids {
            if let e = agenda.event(id) { try? agenda.store.remove(e, span: .thisEvent, commit: false) }
        }
        try? agenda.store.commit()
        created = nil
    }
}

extension WeekPicker {
    static func title(_ weekStart: Date) -> String {
        let end = Logic.calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        return "\(weekStart.formatted(.dateTime.day())) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }
}
