import Charts
import EventKit
import SwiftData
import SwiftUI

/// Fine settimana: obiettivi, dove sono finite le ore, to-do fatti, voto e due righe di review.
struct ReviewView: View {
    @Environment(\.modelContext) private var context
    @State private var agenda = Agenda.shared
    @State private var nav = Nav.shared
    @Query private var todos: [Todo]
    @Query(sort: \WeekNote.weekStart, order: .reverse) private var allWeeks: [WeekNote]
    @Query(sort: \DayNote.day) private var dayNotes: [DayNote]

    private struct Row: Identifiable {
        let id: String
        let name: String
        let minutes: Int
        /// Minuti della settimana prima, stessa categoria.
        let before: Int
        /// Obiettivo della settimana in minuti, 0 = nessuno.
        let target: Int
        let color: Color
    }

    var body: some View {
        let weekStart = nav.reviewWeek
        let range = Logic.week(weekStart)
        let events = agenda.events(in: range).filter { !$0.isAllDay }
        let mins = Logic.minutesByCategory(
            events.map { Logic.Span(key: $0.calendar.calendarIdentifier, start: $0.startDate, end: $0.endDate) }, in: range)
        let cals = Dictionary(events.map { ($0.calendar.calendarIdentifier, $0.calendar!) }, uniquingKeysWith: { a, _ in a })
        let prevStart = Logic.calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart) ?? weekStart
        let prevRange = Logic.week(prevStart)
        let prev = Logic.minutesByCategory(agenda.events(in: prevRange).filter { !$0.isAllDay }
            .map { Logic.Span(key: $0.calendar.calendarIdentifier, start: $0.startDate, end: $0.endDate) }, in: prevRange)
        // anche le categorie con un obiettivo e zero ore: si vede cosa manca
        let keys = Set(mins.keys).union(agenda.targets.filter { $0.value > 0 }.keys)
        let rows = keys.compactMap { k -> Row? in
            guard let c = cals[k] ?? agenda.visible.first(where: { $0.calendarIdentifier == k }) else { return nil }
            return Row(id: k, name: c.title, minutes: mins[k] ?? 0, before: prev[k] ?? 0, target: agenda.targets[k] ?? 0, color: c.color)
        }.sorted { ($0.minutes, $0.target, $0.name) > ($1.minutes, $1.target, $1.name) }
        let weekTodos = todos.filter { $0.day.map(range.contains) ?? false }
        NavigationStack {
            List {
                GoalsSection(weekStart: weekStart)
                Section("Ore per categoria") {
                    if rows.isEmpty {
                        Text("Nessun evento con orario in questa settimana").foregroundStyle(.secondary)
                    } else {
                        Chart(rows) { r in
                            if r.target > 0 { // l'obiettivo: barra chiara dietro
                                RuleMark(xStart: .value("Inizio", 0), xEnd: .value("Obiettivo", Double(r.target) / 60), y: .value("Categoria", r.name))
                                    .lineStyle(StrokeStyle(lineWidth: 18, lineCap: .round))
                                    .foregroundStyle(r.color.opacity(0.2))
                            }
                            BarMark(x: .value("Ore", Double(r.minutes) / 60), y: .value("Categoria", r.name), height: 18)
                                .foregroundStyle(r.color)
                                .annotation(position: .trailing) {
                                    Text(hours(r.minutes) + (r.target > 0 ? " di \(hours(r.target))" : "") + delta(r.minutes - r.before))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                        }
                        .chartXAxis(.hidden)
                        // spazio a destra per le scritte «5 h di 6 h (+1 h)»
                        .chartXScale(domain: 0...(Double(max(rows.map { max($0.minutes, $0.target) }.max() ?? 60, 60)) / 60 * 1.8))
                        .frame(height: CGFloat(rows.count) * 34 + 16)
                        let total = rows.map(\.minutes).reduce(0, +)
                        LabeledContent("Totale", value: hours(total) + delta(total - prev.values.reduce(0, +)))
                    }
                    if agenda.access {
                        DisclosureGroup("Ore che vuoi dare a ogni categoria") {
                            ForEach(agenda.visible, id: \.calendarIdentifier) { c in
                                Stepper(value: target(c.calendarIdentifier), in: 0...60) {
                                    Label {
                                        Text(c.title)
                                        Text(agenda.targets[c.calendarIdentifier].map { $0 > 0 ? hours($0) + " a settimana" : "nessun obiettivo" } ?? "nessun obiettivo")
                                    } icon: {
                                        Circle().fill(c.color).frame(width: 10, height: 10)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("To-do") {
                    LabeledContent("Fatti", value: "\(weekTodos.filter(\.done).count) su \(weekTodos.count)")
                    let carried = weekTodos.filter { $0.carried > 0 }.count
                    if carried > 0 { LabeledContent("Riportati almeno una volta", value: "\(carried)") }
                    // fine settimana: quelli rimasti si spostano in blocco al lunedì dopo
                    let left = weekTodos.filter { !$0.done }
                    if !left.isEmpty, range.contains(.now),
                       let monday = Logic.calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) {
                        Button("Sposta \(left.count == 1 ? "quello non fatto" : "i \(left.count) non fatti") a lunedì", systemImage: "arrow.right.to.line") {
                            withAnimation { left.forEach { agenda.move($0, to: monday) } }
                        }
                    }
                    // quelli che slittano ogni giorno: o si pianificano a un orario, o si tolgono dai giorni
                    let stuck = todos.filter { !$0.done && $0.carried >= 3 && $0.day != nil }.sorted { $0.carried > $1.carried }
                    if !stuck.isEmpty, range.contains(.now) {
                        DisclosureGroup("Rimandati 3 volte o più (\(stuck.count))") {
                            ForEach(stuck) { TodoRow(todo: $0).todoActions($0) }
                            Text("Tieni premuto: pianificalo a un orario, o «Prima o poi».").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                ReviewSection(weekStart: weekStart)
                history
            }
            .listSectionSpacing(.compact)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { WeekPicker(weekStart: $nav.reviewWeek) }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: markdown(weekStart, rows: rows, todos: weekTodos),
                              subject: Text("Review \(WeekPicker.title(weekStart))")) {
                        Label("Condividi la review", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    /// Le settimane passate con voto o review: tocco = si apre quella.
    @ViewBuilder private var history: some View {
        let weekStart = nav.reviewWeek
        let past = allWeeks.filter { $0.weekStart != weekStart && ($0.rating != nil || !$0.review.isEmpty) }.prefix(12)
        if !past.isEmpty {
            Section("Settimane passate") {
                ForEach(past) { w in
                    Button { withAnimation { nav.reviewWeek = w.weekStart } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(WeekPicker.title(w.weekStart)).foregroundStyle(.primary)
                                Spacer()
                                if let r = w.rating {
                                    Text(String(repeating: "★", count: r) + String(repeating: "☆", count: 5 - r))
                                        .foregroundStyle(.yellow)
                                        .accessibilityLabel("\(r) su 5")
                                }
                            }
                            if !w.review.isEmpty {
                                Text(w.review).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            let goals = w.goals.filter { !$0.text.isEmpty }
                            if !goals.isEmpty {
                                Text("Obiettivi: \(goals.filter(\.done).count) su \(goals.count)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func hours(_ m: Int) -> String { WeekView.hours(m) }

    /// La review in Markdown, da incollare in Obsidian o dove vuoi.
    private func markdown(_ weekStart: Date, rows: [Row], todos: [Todo]) -> String {
        let note = allWeeks.first { $0.weekStart == weekStart }
        var out = ["# Settimana \(WeekPicker.title(weekStart))", ""]
        if let r = note?.rating { out.append("Voto: \(String(repeating: "★", count: r))\(String(repeating: "☆", count: 5 - r))\n") }
        let goals = (note?.goals ?? []).filter { !$0.text.isEmpty }
        if !goals.isEmpty {
            out.append("## Obiettivi")
            out += goals.map { "- [\($0.done ? "x" : " ")] \($0.text)" }
            out.append("")
        }
        if !rows.isEmpty {
            out.append("## Ore")
            out += rows.filter { $0.minutes > 0 || $0.target > 0 }
                .map { "- \($0.name): \(hours($0.minutes))" + ($0.target > 0 ? " di \(hours($0.target))" : "") }
            out.append("")
        }
        if !todos.isEmpty {
            out.append("## To-do: \(todos.filter(\.done).count) su \(todos.count)")
            out += todos.sorted { ($0.day ?? .distantPast, $0.createdAt) < ($1.day ?? .distantPast, $1.createdAt) }
                .map { "- [\($0.done ? "x" : " ")] \($0.title)" }
            out.append("")
        }
        let days = dayNotes.filter { Logic.week(weekStart).contains($0.day) && !$0.text.isEmpty }
        if !days.isEmpty {
            out.append("## Note")
            for d in days { out += ["**\(d.day.formatted(.dateTime.weekday(.wide).day()).sentence)**", d.text, ""] }
        }
        if let review = note?.review, !review.isEmpty {
            out += ["## Com'è andata", review, ""]
        }
        return out.joined(separator: "\n")
    }

    /// Obiettivo in ore intere per lo Stepper; 0 lo toglie.
    private func target(_ id: String) -> Binding<Int> {
        Binding { (agenda.targets[id] ?? 0) / 60 } set: { agenda.targets[id] = $0 > 0 ? $0 * 60 : nil }
    }

    /// « (+2 h)» rispetto alla settimana prima; niente sotto il quarto d'ora.
    private func delta(_ m: Int) -> String {
        abs(m) < 15 ? "" : " (\(m > 0 ? "+" : "−")\(WeekView.hours(abs(m))))"
    }
}

/// Voto 1–5 e testo della review.
private struct ReviewSection: View {
    let weekStart: Date
    @Environment(\.modelContext) private var context
    @Query private var notes: [WeekNote]

    init(weekStart: Date) {
        self.weekStart = weekStart
        let ws = weekStart
        _notes = Query(filter: #Predicate<WeekNote> { $0.weekStart == ws })
    }

    var body: some View {
        let rating = notes.first?.rating ?? 0
        Section("Review") {
            HStack {
                Text("Voto")
                Spacer()
                ForEach(1...5, id: \.self) { n in
                    Button("\(n) su 5", systemImage: n <= rating ? "star.fill" : "star") {
                        let note = context.weekNote(weekStart)
                        note.rating = note.rating == n ? nil : n
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.yellow)
                }
            }
            TextField("Com'è andata? Cosa cambio la prossima settimana?", text: Binding {
                notes.first?.review ?? ""
            } set: {
                context.weekNote(weekStart).review = $0
            }, axis: .vertical)
            .lineLimit(3...10)
        }
    }
}
