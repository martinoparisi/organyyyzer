import Foundation
import SwiftData

/// Gli eventi stanno nel Calendario Apple: qui solo quello che il calendario non sa tenere.
@Model final class Todo {
    var id = UUID()
    var title = ""
    /// Inizio del giorno; `nil` = senza giorno.
    var day: Date?
    var done = false
    var doneAt: Date?
    /// Quante volte è passato da solo al giorno dopo.
    var carried = 0
    /// `EKEvent.eventIdentifier` del blocco creato trascinandolo nella timeline.
    var eventID: String?
    var createdAt = Date.now
    /// Quanto ci vuole, se detto («studiare domani 2h»): lunghezza del blocco quando lo si mette in calendario.
    var minutes: Int?

    init(title: String, day: Date?) {
        self.title = title
        self.day = day.map { Logic.calendar.startOfDay(for: $0) }
    }

    func toggle() {
        done.toggle()
        doneAt = done ? .now : nil
    }
}

struct Goal: Codable, Hashable, Identifiable {
    var id = UUID()
    var text = ""
    var done = false
}

@Model final class WeekNote {
    var weekStart: Date
    /// Obiettivi in JSON: gli array di struct in SwiftData danno problemi, come in employyyer.
    var goalsData = Data()
    var review = ""
    var rating: Int?

    init(weekStart: Date) { self.weekStart = weekStart }

    var goals: [Goal] {
        get { (try? JSONDecoder().decode([Goal].self, from: goalsData)) ?? [] }
        set { goalsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

@Model final class DayNote {
    var day: Date
    var text = ""

    init(day: Date) { self.day = day }
}

struct Block: Codable, Hashable {
    /// 1 = lunedì … 7 = domenica.
    var weekday: Int
    var startMinutes: Int
    var minutes: Int
    var title: String
    var calendarID: String
}

@Model final class WeekTemplate {
    var id = UUID()
    var name = ""
    var blocksData = Data()
    var createdAt = Date.now
    /// «Ripeti ogni settimana»: id EventKit degli eventi che si ripetono (uno per blocco), da quando e fino a quando (nil = senza fine).
    var seriesData: Data?
    var repeatFrom: Date?
    var repeatUntil: Date?

    init(name: String, blocks: [Block]) {
        self.name = name
        self.blocks = blocks
    }

    var blocks: [Block] {
        get { (try? JSONDecoder().decode([Block].self, from: blocksData)) ?? [] }
        set { blocksData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var series: [String] {
        get { seriesData.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }
        set { seriesData = try? JSONEncoder().encode(newValue) }
    }

    /// Si ripete in qualche giorno tra `from` e `until` (nil = senza fine).
    func overlaps(from: Date, until: Date?) -> Bool {
        guard let start = repeatFrom, !series.isEmpty else { return false }
        return (repeatUntil.map { $0 >= Logic.calendar.startOfDay(for: from) } ?? true) && (until.map { start <= $0 } ?? true)
    }

    /// «Ogni settimana dal 14 dic al 31 gen»; nil se non si ripete o è già finita.
    func repeatText(now: Date = .now) -> String? {
        guard let from = repeatFrom, !series.isEmpty else { return nil }
        if let u = repeatUntil, u < Logic.calendar.startOfDay(for: now) { return nil }
        let f = Date.FormatStyle(locale: Locale(identifier: "it_IT")).day().month(.abbreviated)
        return "Ogni settimana dal \(from.formatted(f))" + (repeatUntil.map { " al \($0.formatted(f))" } ?? ", senza fine")
    }
}

let allModels: [any PersistentModel.Type] = [Todo.self, WeekNote.self, DayNote.self, WeekTemplate.self]

extension ModelContext {
    /// Nota della settimana o del giorno: si crea solo quando serve scriverci.
    func weekNote(_ weekStart: Date) -> WeekNote {
        let d = FetchDescriptor<WeekNote>(predicate: #Predicate { $0.weekStart == weekStart })
        if let n = try? fetch(d).first { return n }
        let n = WeekNote(weekStart: weekStart)
        insert(n)
        return n
    }

    /// Aggiunge una riga alla nota del giorno.
    func appendNote(_ text: String, to day: Date) {
        let n = dayNote(day)
        n.text = n.text.isEmpty ? text : n.text + "\n" + text
    }

    func dayNote(_ day: Date) -> DayNote {
        let d = FetchDescriptor<DayNote>(predicate: #Predicate { $0.day == day })
        if let n = try? fetch(d).first { return n }
        let n = DayNote(day: day)
        insert(n)
        return n
    }

    /// To-do non fatti dei giorni passati → oggi. Il blocco di ieri resta nel calendario come storico.
    func carryOver(now: Date = .now) {
        let today = Logic.calendar.startOfDay(for: now)
        let d = FetchDescriptor<Todo>(predicate: #Predicate { !$0.done && $0.day != nil })
        for t in (try? fetch(d)) ?? [] where Logic.needsCarry(day: t.day, done: t.done, today: today) {
            t.day = today
            t.carried += 1
            t.eventID = nil
        }
        try? save()
    }
}
