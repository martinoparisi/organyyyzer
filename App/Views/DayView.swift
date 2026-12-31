import EventKit
import SwiftData
import SwiftUI

/// La giornata, sotto la striscia dei giorni della settimana: nota, eventi di tutto il giorno, to-do, timeline.
/// I to-do del vassoio in basso si trascinano sugli orari. La barra per scrivere la mette la settimana.
struct DayView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @State private var agenda = Agenda.shared
    @State private var editing: EditTarget?
    @State private var error: String?
    @State private var moved = 0
    @State private var deleting: EKEvent?
    @State private var duplicating: EKEvent?
    /// Ultimo blocco spostato col trascinamento, con dov'era: per qualche secondo si può rimettere lì.
    @State private var undoMove: (event: EKEvent, start: Date, end: Date)?
    /// Blocco che si sta allungando o accorciando dal bordo in basso: chiave e spostamento del dito.
    @State private var resizing: (key: String, dy: CGFloat)?
    @Query private var todos: [Todo]
    @Query(filter: #Predicate<Todo> { $0.day == nil && !$0.done }, sort: \Todo.createdAt) private var someday: [Todo]
    @Query private var notes: [DayNote]
    /// Altezza di un'ora: si cambia con due dita (pizzico) e resta salvata.
    @AppStorage("dayHour") private var savedHour = 56.0
    @State private var pinch: CGFloat = 1
    private var hourHeight: CGFloat { min(max(savedHour * pinch, 36), 140) }

    init(day: Date) {
        self.day = day
        let d = day
        _todos = Query(filter: #Predicate<Todo> { $0.day == d }, sort: \Todo.createdAt)
        _notes = Query(filter: #Predicate<DayNote> { $0.day == d })
    }

    var body: some View {
        let events = agenda.events(in: Logic.day(day))
        let timed = events.filter { !$0.isAllDay }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)).sentence).font(.headline)
                            Text(relative).font(.subheadline).foregroundStyle(.secondary)
                        }
                        summary(timed)
                    }
                    TextField("Nota del giorno", text: note, axis: .vertical)
                        .lineLimit(1...6)
                        .padding(12)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                    ForEach(events.filter(\.isAllDay), id: \.self) { e in
                        Button { editing = EditTarget(e) } label: { EventRow(event: e, day: day) }
                            .buttonStyle(.plain)
                    }
                    if !todos.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(todos.sorted { ($0.done ? 1 : 0, $0.createdAt) < ($1.done ? 1 : 0, $1.createdAt) }) { t in
                                TodoRow(todo: t, time: timed.first { $0.eventIdentifier != nil && $0.eventIdentifier == t.eventID }?.timeText)
                                    .contentShape(Rectangle())
                                    .todoActions(t)
                            }
                        }
                        .padding(12)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                    }
                    timeline(timed)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(MagnifyGesture()
                .onChanged { pinch = $0.magnification }
                .onEnded { _ in savedHour = hourHeight; pinch = 1 })
            .accessibilityZoomAction { a in savedHour = min(max(savedHour + (a.direction == .zoomIn ? 12 : -12), 36), 140) }
            .onAppear {
                // la timeline parte già dalla prima cosa del giorno: si scorre solo se adesso è molto più in basso
                let now = Logic.calendar.component(.hour, from: .now)
                if Logic.calendar.isDateInToday(day), now - range(timed.map { (start: minute($0.startDate), end: minute($0.endDate, isEnd: true)) }).lowerBound > 5 {
                    proxy.scrollTo(now - 1, anchor: .top)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let u = undoMove {
                    HStack(spacing: 10) {
                        Text("Spostato «\(u.event.title ?? "")»").foregroundStyle(.secondary).lineLimit(1)
                        Button("Annulla") { revertMove(u) }.bold()
                    }
                    .font(.caption)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(in: .capsule)
                }
                tray
            }
        }
        .sensoryFeedback(.success, trigger: moved)
        .sheet(item: $editing) { EventSheet(target: $0) }
        .confirmDelete($deleting, error: $error)
        .duplicateSheet($duplicating, error: $error)
        .alert("Errore", isPresented: Binding(present: $error)) {
            Button("Ok") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    /// «5 h in calendario · 6 h 30 libere fino alle 22» (nella fascia delle Impostazioni, da adesso se è oggi; niente se è passato).
    @ViewBuilder private func summary(_ timed: [EKEvent]) -> some View {
        let spans = timed.filter { $0.availability != .free }.map { (start: $0.startDate!, end: $0.endDate!) }
        let busy = Logic.busyMinutes(spans, in: Logic.day(day))
        if let w = agenda.window(day), w.end > .now {
            let window = DateInterval(start: max(w.start, .now), end: w.end)
            let free = Int(window.duration / 60) - Logic.busyMinutes(spans, in: window)
            // to-do senza orario con una durata: quanto c'è da far stare nel tempo libero
            let toPlace = todos.filter { !$0.done && $0.eventID == nil }.compactMap(\.minutes).reduce(0, +)
            Text("\(busy > 0 ? WeekView.hours(busy) : "Niente") in calendario · \(WeekView.hours(free)) libere fino \(agenda.dayEnd >= 24 ? "a mezzanotte" : "alle \(agenda.dayEnd)")"
                 + (toPlace > 0 ? " · \(WeekView.hours(toPlace)) di to-do" + (toPlace > free ? ", non ci stanno" : "") : ""))
                .font(.footnote).foregroundStyle(toPlace > free ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }

    // MARK: timeline

    private func timeline(_ timed: [EKEvent]) -> some View {
        let spans = timed.map { (start: minute($0.startDate), end: minute($0.endDate, isEnd: true)) }
        let cols = Logic.columns(spans)
        let byEvent = Dictionary(todos.compactMap { t in t.eventID.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        let hours = range(spans)
        let base = hours.lowerBound * 60 // minuto in cima alla timeline
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(hours, id: \.self) { h in
                    HStack(alignment: .top, spacing: 6) {
                        let now = Logic.calendar.isDateInToday(day) && h == Logic.calendar.component(.hour, from: .now)
                        Text("\(h):00").font(.caption2.weight(now ? .bold : .regular))
                            .foregroundStyle(now ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .frame(width: 40, alignment: .trailing)
                            .offset(y: -6)
                        Rectangle().fill(.separator).frame(height: 0.5)
                    }
                    .frame(height: hourHeight, alignment: .top)
                    .background(alignment: .trailing) { // fuori dalla fascia della giornata: grigio
                        if h < Agenda.shared.dayStart || h >= Agenda.shared.dayEnd { Rectangle().fill(Color.primary.opacity(0.035)).padding(.leading, 46) }
                    }
                    .id(h)
                }
            }
            GeometryReader { geo in
                ForEach(timed.indices, id: \.self) { i in
                    let e = timed[i], s = spans[i], c = cols[i]
                    let w = geo.size.width / CGFloat(c.of)
                    let extra = resizing?.key == LiveBlock.key(e) ? resizing!.dy : 0
                    block(e, todo: byEvent[e.eventIdentifier ?? ""])
                        .frame(width: w - 2, height: max(CGFloat(s.end - s.start) / 60 * hourHeight - 2 + extra, 22))
                        .overlay(alignment: .bottom) { resizeHandle(e) }
                        .offset(x: CGFloat(c.col) * w, y: CGFloat(s.start - base) / 60 * hourHeight)
                }
                // buchi di almeno un'ora nella fascia della giornata (da adesso, se è oggi): dove c'è spazio per un blocco
                if day >= Logic.calendar.startOfDay(for: .now) {
                    let from = max(agenda.dayStart * 60, Logic.calendar.isDateInToday(day) ? (minute(.now) + 14) / 15 * 15 : 0)
                    ForEach(Logic.gaps(spans, from: from, to: agenda.dayEnd * 60, minimum: 60), id: \.start) { g in
                        Text("libero \(WeekView.hours(g.end - g.start))")
                            .font(.caption2).foregroundStyle(.tertiary)
                            .padding(.leading, 6)
                            .offset(y: CGFloat(g.start - base) / 60 * hourHeight + 4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                if Logic.calendar.isDateInToday(day) {
                    TimelineView(.everyMinute) { t in
                        Rectangle().fill(.red).frame(height: 2)
                            .offset(y: CGFloat(minute(t.date) - base) / 60 * hourHeight)
                    }
                }
            }
            .padding(.leading, 46)
            .frame(height: hourHeight * CGFloat(hours.count))
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard agenda.access else { return }
                editing = EditTarget(agenda.newEvent(start: at(minutes: base + Logic.slot(y: p.y, hourHeight: hourHeight))), new: true)
            }
            .dropDestination(for: String.self) { items, p in
                drop(items, minutes: min(base + Logic.slot(y: p.y, hourHeight: hourHeight), 24 * 60 - 15), timed: timed)
            }
        }
    }

    private func block(_ e: EKEvent, todo: Todo?) -> some View {
        let color = e.calendar.color
        let done = todo?.done == true
        // stesso stile della griglia: colore della categoria, barra piena a sinistra
        return HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let todo {
                        Image(systemName: todo.done ? "checkmark.circle.fill" : "circle").font(.caption)
                    }
                    Text(e.title ?? "").font(.caption.weight(.semibold)).strikethrough(done)
                    if e.hasRecurrenceRules { Image(systemName: "arrow.clockwise").font(.caption2) }
                }
                // luogo sulla stessa riga dell'orario: un blocco di mezz'ora non ha spazio per una terza
                Text([e.timeText, e.location?.split(separator: "\n").first.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: " · "))
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(color.opacity(0.32))
        .clipShape(.rect(cornerRadius: 6))
        .opacity(e.endDate < .now || done ? 0.5 : 1) // passati e fatti: più leggeri
        .contentShape(Rectangle())
        .onTapGesture { editing = EditTarget(e) }
        .draggable(e.calendar.allowsContentModifications ? "event:\(LiveBlock.key(e))" : "")
        .contextMenu {
            if let todo {
                Button(todo.done ? "Segna da fare" : "Segna fatto", systemImage: todo.done ? "circle" : "checkmark.circle") {
                    todo.toggle()
                }
            }
            Button("Apri", systemImage: "info.circle") { editing = EditTarget(e) }
            Menu("Duplica", systemImage: "plus.square.on.square") {
                Button("Domani") { duplicate(e, days: 1) }
                Button("Tra una settimana") { duplicate(e, days: 7) }
                Button("Altro giorno…") { duplicating = e }
            }
            if e.endDate > .now {
                Button("Mostra in Dynamic Island", systemImage: "platter.filled.top.iphone") { LiveBlock.start(e) }
            }
            if todo == nil, e.calendar.allowsContentModifications {
                Button("Elimina", systemImage: "trash", role: .destructive) { deleting = e }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { editing = EditTarget(e) }
    }

    /// Maniglia in basso: trascinata cambia la fine del blocco, a scatti di 15 minuti.
    @ViewBuilder private func resizeHandle(_ e: EKEvent) -> some View {
        if e.calendar.allowsContentModifications && Logic.calendar.isDate(e.endDate.addingTimeInterval(-1), inSameDayAs: day) {
            let key = LiveBlock.key(e)
            Capsule().fill(.secondary).frame(width: 22, height: 4)
                .padding(.vertical, 5).padding(.horizontal, 16)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 2)
                    .onChanged { resizing = (key, $0.translation.height) }
                    .onEnded { v in
                        resizing = nil
                        let old = e.endDate.timeIntervalSince(e.startDate) / 60
                        let minutes = max(15, ((old + v.translation.height / hourHeight * 60) / 15).rounded() * 15)
                        guard minutes != old else { return }
                        e.endDate = e.startDate.addingTimeInterval(minutes * 60)
                        do {
                            try agenda.save(e)
                            moved += 1
                        } catch {
                            self.error = "Durata non salvata: \(error.localizedDescription)"
                        }
                    })
                .accessibilityHidden(true) // per VoiceOver c'è l'editor
        }
    }

    // MARK: vassoio dei to-do

    @ViewBuilder private var tray: some View {
        let open = todos.filter { !$0.done && $0.eventID == nil } + someday
        if !open.isEmpty && agenda.access {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Trascina su un orario, o tieni premuto").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    let mine = todos.filter { !$0.done && $0.eventID == nil }
                    if !mine.isEmpty && Logic.calendar.startOfDay(for: .now) <= day {
                        Menu("Pianifica tutti") {
                            Button("Un'ora ciascuno") { planAll(mine, minutes: 60) }
                            Button("Mezz'ora ciascuno") { planAll(mine, minutes: 30) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(open) { t in
                            Label(t.minutes.map { "\(t.title) · \(WeekView.hours($0))" } ?? t.title, systemImage: t.day == nil ? "tray" : "circle.dashed")
                                .font(.subheadline)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(in: .capsule)
                                .draggable("todo:\(t.id.uuidString)")
                                .todoActions(t) // tieni premuto: primo spazio libero, orario, sposta…
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    /// I to-do del giorno senza orario, uno dopo l'altro nei primi buchi liberi della fascia scelta.
    private func planAll(_ list: [Todo], minutes: Int) {
        var left = 0
        for t in list {
            let m = t.minutes ?? minutes // chi ha una durata sua la tiene
            guard let start = agenda.firstFree(on: day, minutes: m), (try? agenda.schedule(t, at: start, minutes: m)) != nil
            else { left += 1; continue }
        }
        moved += 1
        if left > 0 { error = "\(left) to-do non trovano posto \(agenda.windowText): restano nel vassoio." }
    }

    /// Lasciato su un orario: un to-do diventa un blocco di un'ora, un blocco si sposta lì con la sua durata.
    private func drop(_ items: [String], minutes: Int, timed: [EKEvent]) -> Bool {
        guard let item = items.first else { return false }
        let start = at(minutes: minutes)
        do {
            if item.hasPrefix("todo:"), let id = UUID(uuidString: String(item.dropFirst(5))),
               let t = (todos + someday).first(where: { $0.id == id }) {
                try agenda.schedule(t, at: start)
            } else if item.hasPrefix("event:"), let e = timed.first(where: { "event:\(LiveBlock.key($0))" == item }) {
                // una ripetizione di una routine si sposta da sola, le altre restano dove sono
                let before = (event: e, start: e.startDate!, end: e.endDate!)
                let length = e.endDate.timeIntervalSince(e.startDate)
                e.startDate = start
                e.endDate = start.addingTimeInterval(length)
                try agenda.save(e)
                undoMove = before
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    if undoMove?.event === e { undoMove = nil }
                }
            } else {
                return false
            }
            moved += 1
            return true
        } catch {
            self.error = "Blocco non salvato: \(error.localizedDescription)"
            return false
        }
    }

    private func duplicate(_ e: EKEvent, days: Int) {
        do {
            try agenda.duplicate(e, days: days)
            moved += 1
        } catch {
            self.error = "Copia non salvata: \(error.localizedDescription)"
        }
    }

    // MARK: utilità

    private var note: Binding<String> {
        Binding { notes.first?.text ?? "" } set: { context.dayNote(day).text = $0 }
    }

    private func at(minutes: Int) -> Date {
        Logic.calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    /// «Oggi», «Domani», «Ieri», «tra 5 giorni», «3 giorni fa».
    private var relative: String {
        let cal = Logic.calendar
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: day).day ?? 0
        switch n {
        case 0: return "Oggi"
        case 1: return "Domani"
        case -1: return "Ieri"
        case 2...: return "tra \(n) giorni"
        default: return "\(-n) giorni fa"
        }
    }

    private func revertMove(_ u: (event: EKEvent, start: Date, end: Date)) {
        undoMove = nil
        u.event.startDate = u.start
        u.event.endDate = u.end
        do { try agenda.save(u.event) } catch { self.error = "Non rimesso a posto: \(error.localizedDescription)" }
    }

    private func minute(_ d: Date, isEnd: Bool = false) -> Int { Logic.minute(d, of: day, isEnd: isEnd) }

    /// Ore della timeline: niente notte vuota, ma sempre l'ora attuale se è oggi.
    private func range(_ spans: [(start: Int, end: Int)]) -> Range<Int> {
        Logic.hourRange(spans, dayStart: agenda.dayStart, dayEnd: agenda.dayEnd,
                        now: Logic.calendar.isDateInToday(day) ? minute(.now) : nil)
    }
}
