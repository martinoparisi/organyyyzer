import SwiftUI
import WidgetKit

// MARK: widget «Settimana»

struct WeekEntry: TimelineEntry {
    let date: Date
    let days: [WeekDay]
    let denied: Bool
}

struct WeekDay: Hashable {
    var day: Date
    /// Eventi del giorno: prima quelli di tutto il giorno, poi per ora.
    var items: [Item]
    /// To-do da fare quel giorno.
    var todos: Int
}

struct WeekProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekEntry {
        let start = Logic.weekStart(.now)
        let sample: [[Item]] = [[.init(title: "Lavoro", start: .now, end: .now, allDay: false, color: .teal)],
                                [.init(title: "Palestra", start: .now, end: .now, allDay: false, color: .orange)], []]
        return WeekEntry(date: .now, days: Logic.days(of: start).enumerated().map {
            WeekDay(day: $1, items: sample[$0 % 3], todos: $0 % 2)
        }, denied: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(.now))
    }

    /// Cambia giorno a mezzanotte; l'app lo ricarica quando il calendario o i to-do cambiano.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        let now = Date.now
        completion(Timeline(entries: [entry(now)], policy: .after(min(Logic.day(now).end, now.addingTimeInterval(3 * 3600)))))
    }

    private func entry(_ now: Date) -> WeekEntry {
        let start = Logic.weekStart(now)
        let items = calendarItems(in: Logic.week(start))
        let todos = Dictionary(grouping: openDatedTodos().compactMap(\.day), by: { $0 }).mapValues(\.count)
        let today = Logic.calendar.startOfDay(for: now)
        return WeekEntry(date: now, days: Logic.days(of: start).map { d in
            let r = Logic.day(d)
            // i to-do rimasti indietro l'app li porta a oggi: qui contano già su oggi
            let late = d == today ? todos.filter { $0.key < today }.values.reduce(0, +) : 0
            return WeekDay(day: d, items: (items ?? []).filter { $0.start < r.end && $0.end > r.start }, todos: (todos[d] ?? 0) + late)
        }, denied: items == nil)
    }
}

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "week", provider: WeekProvider()) { e in
            WeekWidgetView(entry: e)
                .tint(Theme.current) // come l'app
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Settimana")
        .description("I sette giorni della settimana: impegni e to-do. Tocca un giorno per aprirlo.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct WeekWidgetView: View {
    let entry: WeekEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.denied {
            Text("Apri organyyyzer e consenti l'accesso al Calendario").font(.caption)
        } else if family == .systemLarge {
            list
        } else {
            strip
        }
    }

    /// Medio: sette colonne, una tacca colorata per impegno (al massimo 4), pallino arancione se ci sono to-do.
    private var strip: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(entry.days, id: \.self) { d in
                let today = Logic.calendar.isDate(d.day, inSameDayAs: entry.date)
                Link(destination: dayURL(d.day) ?? URL(string: "organyyyzer://")!) {
                    VStack(spacing: 4) {
                        Text(d.day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.semibold))
                            .foregroundStyle(today ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        Text(d.day.formatted(.dateTime.day())).font(.subheadline.weight(today ? .bold : .medium))
                            .foregroundStyle(today ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: 26, height: 26)
                            .background { if today { Circle().fill(.tint) } }
                        VStack(spacing: 3) {
                            ForEach(Array(d.items.prefix(4).enumerated()), id: \.offset) { _, i in
                                Capsule().fill(i.color).frame(height: 5)
                            }
                            if d.items.count > 4 {
                                Text("+\(d.items.count - 4)").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Circle().fill(d.todos > 0 ? Color.orange : .clear).frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 2)
                    .background { if today { RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.12)) } } // oggi si vede subito
                    .opacity(d.day < Logic.calendar.startOfDay(for: entry.date) ? 0.5 : 1)
                }
            }
        }
    }

    /// Grande: un giorno per riga, i primi due impegni e quanti to-do.
    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entry.days, id: \.self) { d in
                let today = Logic.calendar.isDate(d.day, inSameDayAs: entry.date)
                Link(destination: dayURL(d.day) ?? URL(string: "organyyyzer://")!) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(spacing: 0) {
                            Text(d.day.formatted(.dateTime.weekday(.abbreviated))).font(.caption2.weight(.semibold))
                                .foregroundStyle(today ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            Text(d.day.formatted(.dateTime.day())).font(.subheadline.weight(.bold))
                                .foregroundStyle(today ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        }
                        .frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            if d.items.isEmpty {
                                Text(d.todos > 0 ? "" : "libero").font(.caption).foregroundStyle(.tertiary)
                            }
                            ForEach(Array(d.items.prefix(2).enumerated()), id: \.offset) { _, i in
                                HStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 1.5).fill(i.color).frame(width: 3, height: 11)
                                    Text(i.allDay ? i.title : "\(i.start.formatted(date: .omitted, time: .shortened)) \(i.title)")
                                        .font(.caption).lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            if d.items.count > 2 { Text("+\(d.items.count - 2)").font(.caption2).foregroundStyle(.secondary) }
                            if d.todos > 0 {
                                Label("\(d.todos)", systemImage: "circle").font(.caption2).foregroundStyle(.orange)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .background { if today { RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.12)).padding(.horizontal, -6) } }
                    .opacity(d.day < Logic.calendar.startOfDay(for: entry.date) ? 0.5 : 1)
                }
                if d.day != entry.days.last?.day { Spacer(minLength: 2) }
            }
        }
    }
}
