import EventKit
import SwiftData
import SwiftUI

/// La settimana a 7 colonne con gli orari, come nel Calendario. Tocco su un giorno = giornata, su un blocco = scheda.
struct WeekGrid: View {
    let weekStart: Date
    let events: [EKEvent]
    /// Giorni con to-do ancora da fare (pallino arancione).
    let openTodos: Set<Date>
    /// To-do da fare senza orario, di questa settimana o senza giorno: si trascinano sulla griglia.
    let tray: [Todo]
    /// Blocchi di to-do già fatti: barrati.
    let doneBlocks: Set<String>
    let open: (EKEvent) -> Void
    /// Tocco su un orario vuoto: evento nuovo lì (nil = calendario non autorizzato).
    let create: ((Date) -> Void)?
    @Environment(\.modelContext) private var context
    /// To-do con un blocco: dal menu del blocco si segnano fatti.
    @Query(filter: #Predicate<Todo> { $0.eventID != nil }) private var linked: [Todo]
    @State private var nav = Nav.shared
    @State private var error: String?
    @State private var moved = 0
    @State private var deleting: EKEvent?
    @State private var duplicating: EKEvent?
    /// To-do appena piazzati da «Piazza»: per qualche secondo si tolgono tutti insieme.
    @State private var placed: [Todo] = []
    /// Ultimo blocco spostato col trascinamento, con dov'era: per qualche secondo si può rimettere lì.
    @State private var undoMove: (event: EKEvent, start: Date, end: Date)?
    /// Altezza di un'ora: si cambia con due dita (pizzico) e resta salvata.
    @AppStorage("gridHour") private var savedHour = 42.0
    @State private var pinch: CGFloat = 1
    private var hourHeight: CGFloat { min(max(savedHour * pinch, 28), 110) }
    private let gutter: CGFloat = 26

    var body: some View {
        let days = Logic.days(of: weekStart)
        let hours = hours // una volta per disegno: durante il pizzico si ridisegna a ogni fotogramma
        VStack(spacing: 0) {
            header(days)
            allDay(days)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        hourLabels(hours, now: Logic.week(weekStart).contains(.now) ? Logic.calendar.component(.hour, from: .now) : nil)
                        ZStack(alignment: .topLeading) {
                            lines(hours.count)
                            HStack(spacing: 0) { ForEach(days, id: \.self) { column($0, hours: hours) } }
                        }
                    }
                    .frame(height: hourHeight * CGFloat(hours.count))
                    .padding(.vertical, 8)
                }
                .onAppear { proxy.scrollTo(firstHour, anchor: .top) }
                .onChange(of: weekStart) { proxy.scrollTo(firstHour, anchor: .top) }
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { pinch = $0.magnification }
                    .onEnded { _ in savedHour = hourHeight; pinch = 1 })
                // VoiceOver non pizzica: zoom con l'azione apposita
                .accessibilityZoomAction { a in savedHour = min(max(savedHour + (a.direction == .zoomIn ? 10 : -10), 28), 110) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if !placed.isEmpty {
                    HStack(spacing: 10) {
                        Text(placed.count == 1 ? "Piazzato 1 to-do" : "Piazzati \(placed.count) to-do").foregroundStyle(.secondary)
                        Button("Annulla") {
                            placed.forEach(Agenda.shared.unschedule)
                            placed = []
                        }
                        .bold()
                    }
                    .font(.caption)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(in: .capsule)
                }
                if let u = undoMove {
                    HStack(spacing: 10) {
                        Text("Spostato «\(u.event.title ?? "")»").foregroundStyle(.secondary).lineLimit(1)
                        Button("Annulla") { revertMove(u) }.bold()
                    }
                    .font(.caption)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(in: .capsule)
                }
                trayView
            }
        }
        .sensoryFeedback(.success, trigger: moved)
        .confirmDelete($deleting, error: $error)
        .duplicateSheet($duplicating, error: $error)
        .alert("Errore", isPresented: Binding(present: $error)) {
            Button("Ok") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    /// Ore mostrate: dalla prima cosa della settimana (o dall'inizio della giornata) all'ultima, niente notte vuota.
    private var hours: Range<Int> {
        let spans = Logic.days(of: weekStart).flatMap { d in
            let r = Logic.day(d)
            return events.filter { !$0.isAllDay && $0.startDate < r.end && $0.endDate > r.start }
                .map { (start: Logic.minute($0.startDate, of: d), end: Logic.minute($0.endDate, of: d, isEnd: true)) }
        }
        let now = Logic.week(weekStart).contains(.now) ? Logic.minute(.now, of: .now) : nil
        return Logic.hourRange(spans, dayStart: Agenda.shared.dayStart, dayEnd: Agenda.shared.dayEnd, now: now)
    }

    /// Minuto in cima alla griglia.
    private var base: Int { hours.lowerBound * 60 }

    /// Settimana di oggi: un'ora prima di adesso. Le altre: in cima, che è già la prima cosa della settimana.
    private var firstHour: Int {
        guard Logic.week(weekStart).contains(.now) else { return hours.lowerBound }
        return min(max(Logic.calendar.component(.hour, from: .now) - 1, hours.lowerBound), hours.upperBound - 1)
    }

    /// To-do da pianificare: trascinati su un giorno e un'ora diventano un blocco di un'ora.
    @ViewBuilder private var trayView: some View {
        if !tray.isEmpty && Agenda.shared.access {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if tray.contains(where: { $0.day != nil }) {
                        Button("Piazza", systemImage: "wand.and.stars", action: placeAll)
                            .font(.subheadline)
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .accessibilityHint("Mette ogni to-do con un giorno nel primo spazio libero di quel giorno")
                    }
                    ForEach(tray) { t in
                        Label([t.title, t.day?.formatted(.dateTime.weekday(.abbreviated)), t.minutes.map(WeekView.hours)]
                                .compactMap { $0 }.joined(separator: " · "),
                              systemImage: t.day == nil ? "tray" : "circle.dashed")
                            .font(.subheadline)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassEffect(in: .capsule)
                            .draggable("todo:\(t.id.uuidString)")
                            .todoActions(t)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical, 4)
        }
    }

    /// Blocco lasciato su un altro giorno o orario: si sposta lì con la sua durata (una ripetizione si sposta da sola).
    /// Un to-do del vassoio diventa un blocco lì, lungo quanto la sua durata (un'ora se non ce l'ha).
    private func drop(_ items: [String], day: Date, y: CGFloat) -> Bool {
        guard let item = items.first else { return false }
        let m = min(base + Logic.slot(y: y, hourHeight: hourHeight), 24 * 60 - 15)
        guard let start = Logic.calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) else { return false }
        if item.hasPrefix("todo:") {
            guard let t = tray.first(where: { "todo:\($0.id.uuidString)" == item }) else { return false }
            do {
                try Agenda.shared.schedule(t, at: start)
                moved += 1
                return true
            } catch {
                self.error = "Blocco non salvato: \(error.localizedDescription)"
                return false
            }
        }
        guard let e = events.first(where: { "event:\(LiveBlock.key($0))" == item }) else { return false }
        let before = (event: e, start: e.startDate!, end: e.endDate!)
        let length = e.endDate.timeIntervalSince(e.startDate)
        e.startDate = start
        e.endDate = start.addingTimeInterval(length)
        do {
            try Agenda.shared.save(e)
            // il blocco di un to-do si porta dietro il to-do
            if let id = e.eventIdentifier,
               let t = try? context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.eventID == id })).first {
                t.day = Logic.calendar.startOfDay(for: start)
            }
            moved += 1
            undoMove = before
            Task {
                try? await Task.sleep(for: .seconds(6))
                if undoMove?.event === e { undoMove = nil }
            }
            return true
        } catch {
            self.error = "Blocco non spostato: \(error.localizedDescription)"
            return false
        }
    }

    /// Ogni to-do del vassoio con un giorno (da oggi in poi) nel primo buco libero di quel giorno, lungo quanto la sua durata.
    private func placeAll() {
        let today = Logic.calendar.startOfDay(for: .now)
        var done: [Todo] = []
        var left = 0
        for t in tray {
            guard let day = t.day else { continue }
            let m = t.minutes ?? 60
            guard let start = Agenda.shared.firstFree(on: max(day, today), minutes: m),
                  (try? Agenda.shared.schedule(t, at: start, minutes: m)) != nil else { left += 1; continue }
            done.append(t)
        }
        if !done.isEmpty {
            moved += 1
            placed = done
            Task {
                try? await Task.sleep(for: .seconds(8))
                if placed.map(\.id) == done.map(\.id) { placed = [] }
            }
        }
        if left > 0 { error = "\(left) to-do non trovano posto \(Agenda.shared.windowText) nel loro giorno: restano nel vassoio." }
    }

    private func revertMove(_ u: (event: EKEvent, start: Date, end: Date)) {
        undoMove = nil
        u.event.startDate = u.start
        u.event.endDate = u.end
        do {
            try Agenda.shared.save(u.event)
            if let id = u.event.eventIdentifier,
               let t = try? context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.eventID == id })).first {
                t.day = Logic.calendar.startOfDay(for: u.start)
            }
        } catch {
            self.error = "Non rimesso a posto: \(error.localizedDescription)"
        }
    }

    private func header(_ days: [Date]) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { d in
                let today = Logic.calendar.isDateInToday(d)
                Button { withAnimation { nav.show(d) } } label: {
                    VStack(spacing: 3) {
                        Text(d.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(today ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        Text(d.formatted(.dateTime.day()))
                            .font(.subheadline.weight(today ? .bold : .medium))
                            .foregroundStyle(today ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: 28, height: 28)
                            .background { if today { Circle().fill(.tint) } }
                        Circle().fill(openTodos.contains(d) ? Color.orange : .clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityHint("Apre la giornata")
            }
        }
        .padding(.vertical, 4)
        .fixedSize(horizontal: false, vertical: true) // solo l'altezza che serve: il resto è della griglia
        .contentShape(Rectangle())
        // swipe sui giorni = settimana prima o dopo, come nell'elenco
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height), abs(v.translation.width) > 60 else { return }
            withAnimation {
                nav.weekStart = Logic.calendar.date(byAdding: .weekOfYear, value: v.translation.width < 0 ? 1 : -1, to: weekStart) ?? weekStart
            }
        })
        .sensoryFeedback(.selection, trigger: weekStart)
    }

    /// Eventi di tutto il giorno: il primo per giorno, «+n» se ce ne sono altri.
    @ViewBuilder private func allDay(_ days: [Date]) -> some View {
        let all = events.filter(\.isAllDay)
        if !all.isEmpty {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { d in
                    let r = Logic.day(d)
                    let list = all.filter { $0.startDate < r.end && $0.endDate > r.start }
                    Group {
                        if let e = list.first {
                            // più di uno: la giornata li mostra tutti
                            Button { if list.count > 1 { withAnimation { nav.show(d) } } else { open(e) } } label: {
                                // evento cominciato prima (non nella prima colonna): solo la barra, il nome è già a sinistra
                                let continues = e.startDate < r.start && d != days.first
                                Text(continues ? (list.count > 1 ? "+\(list.count - 1)" : " ")
                                     : list.count > 1 ? "\(e.title ?? "") +\(list.count - 1)" : e.title ?? "")
                                    .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                                    .padding(.horizontal, 4).padding(.vertical, 3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(e.calendar.color.opacity(0.35), in: .rect(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(list.compactMap(\.title).joined(separator: ", "))
                        } else {
                            Color.clear.frame(height: 18)
                        }
                    }
                    .padding(.horizontal, 1)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Ore a sinistra; `id` = ora, per scorrere lì.
    /// `now`: ora attuale se la settimana è questa, in rosso come la linea di adesso.
    private func hourLabels(_ hours: Range<Int>, now: Int?) -> some View {
        VStack(spacing: 0) {
            ForEach(hours, id: \.self) { h in
                Text(h == hours.lowerBound ? "" : "\(h)")
                    .font(.system(size: 9, weight: h == now ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(h == now ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: gutter - 5, height: hourHeight, alignment: .topTrailing)
                    .offset(y: -6)
                    .id(h)
            }
        }
        .frame(width: gutter, alignment: .leading)
    }

    /// Righe delle ore: sottili, dietro ai blocchi.
    private func lines(_ count: Int) -> some View {
        Canvas { ctx, size in
            for h in 0...count {
                let y = CGFloat(h) * hourHeight
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                           with: .color(.gray.opacity(0.25)), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
    }

    private func column(_ day: Date, hours: Range<Int>) -> some View {
        let base = hours.lowerBound * 60
        let r = Logic.day(day)
        let timed = events.filter { !$0.isAllDay && $0.startDate < r.end && $0.endDate > r.start }
        let spans = timed.map { (start: Logic.minute($0.startDate, of: day), end: Logic.minute($0.endDate, of: day, isEnd: true)) }
        let cols = Logic.columns(spans)
        let today = Logic.calendar.isDateInToday(day)
        return GeometryReader { geo in
            Color.clear.contentShape(Rectangle())
                .onTapGesture { p in
                    let m = min(base + Logic.slot(y: p.y, hourHeight: hourHeight), 24 * 60 - 15)
                    if let create, let d = Logic.calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) { create(d) }
                }
            ForEach(timed.indices, id: \.self) { i in
                let e = timed[i], s = spans[i], c = cols[i]
                let w = geo.size.width / CGFloat(c.of)
                let h = max(CGFloat(s.end - s.start) / 60 * hourHeight - 2, 16)
                Button { open(e) } label: { block(e, roomy: h >= 34, tall: h >= 64) }
                    .buttonStyle(.plain)
                    .draggable(e.calendar.allowsContentModifications ? "event:\(LiveBlock.key(e))" : "")
                    .contextMenu { menu(e) }
                    .frame(width: max(w - 2, 4), height: h)
                    .offset(x: CGFloat(c.col) * w + 1, y: CGFloat(s.start - base) / 60 * hourHeight + 1)
                    .accessibilityLabel("\(e.title ?? ""), \(e.timeText)")
            }
            if today {
                TimelineView(.everyMinute) { t in
                    HStack(spacing: 0) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Rectangle().fill(.red).frame(height: 1.5)
                    }
                    .offset(x: -3.5, y: CGFloat(Logic.minute(t.date, of: day) - base) / 60 * hourHeight - 3.5)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: hourHeight * CGFloat(hours.count))
        .frame(maxWidth: .infinity)
        .background(today ? AnyShapeStyle(.tint.opacity(0.08))
                     : AnyShapeStyle(Color.primary.opacity(Logic.calendar.isDateInWeekend(day) ? 0.03 : 0)))
        .dropDestination(for: String.self) { items, p in drop(items, day: day, y: p.y) }
        .overlay(alignment: .leading) { Rectangle().fill(.gray.opacity(0.25)).frame(width: 0.5) }
    }

    /// Pressione lunga su un blocco: come nella giornata.
    @ViewBuilder private func menu(_ e: EKEvent) -> some View {
        let todo = linked.first(where: { $0.eventID != nil && $0.eventID == e.eventIdentifier })
        if let todo {
            Button(todo.done ? "Segna da fare" : "Segna fatto", systemImage: todo.done ? "circle" : "checkmark.circle") { todo.toggle() }
        }
        Button("Apri", systemImage: "info.circle") { open(e) }
        Menu("Duplica", systemImage: "plus.square.on.square") {
            Button("Giorno dopo") { duplicate(e, days: 1) }
            Button("Tra una settimana") { duplicate(e, days: 7) }
            Button("Altro giorno…") { duplicating = e }
        }
        if e.endDate > .now {
            Button("Mostra in Dynamic Island", systemImage: "platter.filled.top.iphone") { LiveBlock.start(e) }
        }
        // il blocco di un to-do si toglie dal to-do («Togli dal calendario»)
        if todo == nil, e.calendar.allowsContentModifications {
            Button("Elimina", systemImage: "trash", role: .destructive) { deleting = e }
        }
    }

    private func duplicate(_ e: EKEvent, days: Int) {
        do {
            try Agenda.shared.duplicate(e, days: days)
            moved += 1
        } catch {
            self.error = "Copia non salvata: \(error.localizedDescription)"
        }
    }

    /// Blocco come nel Calendario: colore pieno della categoria, barra a sinistra, titolo (e ora se c'è posto).
    private func block(_ e: EKEvent, roomy: Bool, tall: Bool) -> some View {
        let color = e.calendar.color
        let done = doneBlocks.contains(e.eventIdentifier ?? "")
        return HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                // blocco di un to-do: cerchio come nella giornata
                let isTodo = linked.contains { $0.eventID != nil && $0.eventID == e.eventIdentifier }
                Text("\(isTodo ? Text("\(Image(systemName: done ? "checkmark.circle.fill" : "circle")) ") : Text(""))\(e.title ?? "")")
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(roomy ? 3 : 1)
                    .strikethrough(done)
                if roomy {
                    Text(e.startDate.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 9, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if tall, let place = e.location?.split(separator: "\n").first, !place.isEmpty {
                    Text(place).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(color.opacity(0.32))
        .clipShape(.rect(cornerRadius: 5))
        .opacity(e.endDate < .now || done ? 0.5 : 1) // passati e fatti: più leggeri
    }
}
