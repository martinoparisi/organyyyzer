import ActivityKit
import EventKit
import SwiftData
import SwiftUI
import WidgetKit

@main struct OrganyyyzerWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        WeekWidget()
        BlockLiveActivity()
        AddControl()
    }
}

// MARK: widget «Oggi»

struct Item: Hashable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
}

struct TodoItem: Hashable {
    var id: UUID
    var title: String
}

struct DayEntry: TimelineEntry {
    let date: Date
    /// Eventi non ancora finiti a `date`; se oggi è vuoto, il primo dei prossimi giorni.
    let items: [Item]
    /// To-do aperti di oggi (e quelli rimasti indietro, che l'app riporta a oggi).
    let todos: [TodoItem]
    let denied: Bool
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry {
        let now = Date.now
        return DayEntry(date: now, items: [
            Item(title: "Palestra", start: now, end: now.addingTimeInterval(3600), allDay: false, color: .teal),
            Item(title: "Cena", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600), allDay: false, color: .orange),
        ], todos: [TodoItem(id: UUID(), title: "Latte"), TodoItem(id: UUID(), title: "Chiamare Luca")], denied: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entries(from: .now).first!)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date.now
        // l'app ricarica il widget quando il calendario cambia o la si lascia; l'ora basta per il resto
        completion(Timeline(entries: entries(from: now), policy: .after(now.addingTimeInterval(3600))))
    }

    /// Una voce adesso e una a ogni inizio e fine evento delle prossime 6 ore, così il widget scorre da solo.
    private func entries(from now: Date) -> [DayEntry] {
        let todos = openTodos(now)
        guard let found = calendarItems(in: DateInterval(start: now, duration: 7 * 86400)) else {
            return [DayEntry(date: now, items: [], todos: todos, denied: true)]
        }
        // in ordine di inizio: se oggi non c'è più niente, il primo dei giorni dopo
        let all = found.sorted { ($0.start, $0.allDay ? 0 : 1) < ($1.start, $1.allDay ? 0 : 1) }
        let cal = Logic.calendar
        // a ogni inizio («fino alle…») e a ogni fine (sparisce) delle prossime 6 ore
        let times = all.filter { !$0.allDay }.flatMap { [$0.start, $0.end] } + [Logic.day(now).end] // e a mezzanotte
        let stops = [now] + Set(times.filter { $0 > now && $0 < now.addingTimeInterval(6 * 3600) }).sorted()
        return stops.map { t in
            let endOfDay = cal.dateInterval(of: .day, for: t)?.end ?? t
            let left = all.filter { $0.end > t }
            let today = left.filter { $0.start < endOfDay }
            return DayEntry(date: t, items: today.isEmpty ? Array(left.prefix(1)) : today, todos: todos, denied: false)
        }
    }

    private func openTodos(_ now: Date) -> [TodoItem] {
        guard let tomorrow = Logic.calendar.date(byAdding: .day, value: 1, to: Logic.calendar.startOfDay(for: now)) else { return [] }
        return openDatedTodos().filter { $0.day.map { $0 < tomorrow } ?? false }.map { TodoItem(id: $0.id, title: $0.title) }
    }
}

/// To-do non fatti con un giorno, in sola lettura. Se l'app non ha ancora creato il database non lo si apre:
/// ne nascerebbe uno vuoto prima che l'app copi lì i dati della prima versione.
func openDatedTodos() -> [Todo] {
    guard FileManager.default.fileExists(atPath: Store.url.path(percentEncoded: false)),
          let container = try? ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(url: Store.url, allowsSave: false))
    else { return [] }
    let d = FetchDescriptor<Todo>(predicate: #Predicate { !$0.done && $0.day != nil }, sortBy: [SortDescriptor(\.createdAt)])
    return (try? ModelContext(container).fetch(d)) ?? []
}

/// Eventi dei calendari visibili nell'intervallo, già come `Item`; nil se il Calendario non è consentito.
func calendarItems(in range: DateInterval) -> [Item]? {
    guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
    let store = EKEventStore()
    let hidden = Set(Store.defaults.stringArray(forKey: "hiddenCalendars") ?? [])
    let cals = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
    guard !cals.isEmpty else { return [] }
    return store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: cals))
        .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
        .map { Item(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                    color: Color(cgColor: $0.calendar?.cgColor ?? UIColor.systemGray.cgColor)) }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: Provider()) { e in
            TodayView(entry: e)
                .tint(Theme.current) // come l'app
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(dayURL(e.items.first?.start ?? e.date))
        }
        .configurationDisplayName("Oggi")
        .description("I prossimi impegni e i to-do di oggi.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct TodayView: View {
    let entry: DayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            if let i = entry.items.first {
                Text(!i.allDay && i.start <= entry.date ? "\(i.title) \(time(i))" : "\(time(i)) \(i.title)")
            } else { Text(todoText ?? "Niente in programma") }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let i = entry.items.first(where: { !$0.allDay }) {
                    if i.start <= entry.date {
                        // in corso: anello che si svuota fino alla fine del blocco
                        ProgressView(timerInterval: i.start...max(i.start, i.end), countsDown: true) { Text(i.title) }
                            .progressViewStyle(.circular)
                    } else {
                        VStack(spacing: 0) {
                            Image(systemName: "calendar").font(.caption2)
                            Text(Logic.calendar.isDate(i.start, inSameDayAs: entry.date)
                                 ? i.start.formatted(date: .omitted, time: .shortened)
                                 : i.start.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption.bold()).minimumScaleFactor(0.6).lineLimit(1)
                        }
                        .padding(4)
                    }
                } else {
                    VStack(spacing: 0) {
                        Image(systemName: "checklist").font(.caption2)
                        Text("\(entry.todos.count)").font(.headline)
                    }
                }
            }
            .accessibilityLabel(entry.items.first(where: { !$0.allDay }).map { "\($0.title), \(time($0))" } ?? "\(entry.todos.count) to-do da fare")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                if let i = entry.items.first {
                    Text(i.title).font(.headline).lineLimit(1)
                    Text(day(i) + time(i)).font(.caption)
                } else {
                    Text(entry.denied ? "Apri organyyyzer" : "Niente in programma").font(.headline)
                }
                if let todoText { Text(todoText).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(alignment: .top, spacing: 12) {
                events(limit: 4)
                if !entry.todos.isEmpty {
                    Divider()
                    todoList(limit: 4)
                }
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                events(limit: entry.todos.isEmpty ? 9 : 6)
                if !entry.todos.isEmpty {
                    Divider()
                    todoList(limit: 5)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                events(limit: entry.todos.isEmpty ? 3 : 2)
                if let todoText {
                    Label(todoText, systemImage: "circle").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    /// «3 to-do» o il titolo, se è uno solo.
    private var todoText: String? {
        switch entry.todos.count {
        case 0: nil
        case 1: entry.todos[0].title
        default: "\(entry.todos.count) to-do da fare"
        }
    }

    private func events(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.date.formatted(.dateTime.weekday(.wide).day()).sentence)
                .font(.caption.bold()).foregroundStyle(.tint)
            if entry.denied {
                Text("Apri organyyyzer e consenti l'accesso al Calendario").font(.caption)
            } else if entry.items.isEmpty {
                Text("Niente in programma").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entry.items.prefix(limit), id: \.self) { i in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(i.color).frame(width: 4)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(i.title).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(day(i) + time(i)).font(.caption2).foregroundStyle(.secondary)
                        if !i.allDay, i.start <= entry.date { // in corso: si riempie da sola fino alla fine
                            ProgressView(timerInterval: i.start...max(i.start, i.end), countsDown: false) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .tint(i.color)
                            .padding(.top, 2)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func todoList(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("To-do").font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(entry.todos.prefix(limit), id: \.self) { t in
                // tocco sul cerchio = fatto (lo esegue l'app); il resto del widget apre la giornata
                Button(intent: DoneTodoIntent(id: t.id.uuidString)) {
                    Label(t.title, systemImage: "circle").font(.caption).lineLimit(1)
                }
                .buttonStyle(.plain)
            }
            if entry.todos.count > limit {
                Text("+\(entry.todos.count - limit)").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func time(_ i: Item) -> String {
        if i.allDay { return "Tutto il giorno" }
        // già cominciato: quando finisce, non quando è iniziato
        if i.start <= entry.date { return "fino alle \(i.end.formatted(date: .omitted, time: .shortened))" }
        return i.start.formatted(date: .omitted, time: .shortened)
    }

    /// Solo per il primo dei giorni dopo, quando oggi non c'è più niente.
    private func day(_ i: Item) -> String {
        Calendar.current.isDate(i.start, inSameDayAs: entry.date) || i.start < entry.date
            ? "" : i.start.formatted(.dateTime.weekday(.abbreviated)) + " "
    }
}

/// Apre l'app su quella giornata.
func dayURL(_ d: Date) -> URL? { URL(string: "organyyyzer://day/\(Int(d.timeIntervalSince1970))") }

// MARK: Live Activity

struct BlockLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BlockAttributes.self) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(color(ctx.attributes)).frame(width: 10, height: 10)
                    Text(ctx.attributes.title).font(.headline).lineLimit(1)
                    Spacer()
                    timer(ctx.state, stale: ctx.isStale).font(.title2.bold())
                }
                ProgressView(timerInterval: ctx.state.start...ctx.state.end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(color(ctx.attributes))
                HStack {
                    Text("\(ctx.attributes.category) · fino alle \(ctx.state.end.formatted(date: .omitted, time: .shortened))"
                         + (ctx.attributes.next.map { " · \($0)" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    done(ctx.attributes)
                }
            }
            .padding(16)
            .widgetURL(dayURL(ctx.state.start))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.attributes.title, systemImage: "circle.fill").font(.headline).lineLimit(1)
                        .foregroundStyle(color(ctx.attributes), .primary)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timer(ctx.state, stale: ctx.isStale).font(.title2.bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(timerInterval: ctx.state.start...ctx.state.end, countsDown: false) {
                            EmptyView()
                        } currentValueLabel: {
                            EmptyView()
                        }
                        .tint(color(ctx.attributes))
                        HStack {
                            if let next = ctx.attributes.next {
                                Text(next).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            done(ctx.attributes)
                        }
                    }
                }
            } compactLeading: {
                Circle().fill(color(ctx.attributes)).frame(width: 12, height: 12)
            } compactTrailing: {
                timer(ctx.state, stale: ctx.isStale).frame(maxWidth: 64)
            } minimal: {
                Circle().fill(color(ctx.attributes)).frame(width: 12, height: 12)
            }
            .widgetURL(dayURL(ctx.state.start))
        }
    }

    /// Blocco di un to-do: «Fatto» lo spunta e chiude la Live Activity.
    @ViewBuilder private func done(_ a: BlockAttributes) -> some View {
        if let todo = a.todo {
            Button(intent: DoneTodoIntent(id: todo)) {
                Label("Fatto", systemImage: "checkmark").font(.caption.bold())
            }
            .buttonStyle(.bordered)
            .tint(color(a))
        }
    }

    private func color(_ a: BlockAttributes) -> Color {
        a.rgb.count == 3 ? Color(red: a.rgb[0], green: a.rgb[1], blue: a.rgb[2]) : .teal
    }

    /// Conto alla rovescia fino alla fine; dopo la fine «finito» (iOS segna la Live Activity come scaduta).
    @ViewBuilder private func timer(_ s: BlockAttributes.ContentState, stale: Bool) -> some View {
        if stale {
            Text("finito")
        } else {
            Text(timerInterval: s.start...s.end, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}
