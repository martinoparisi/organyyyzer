import Foundation
import SwiftData

/// Tutto quello che non sta nel Calendario Apple, in un JSON solo. Gli eventi no: li sincronizza già iOS.
struct Snapshot: Codable, Equatable {
    struct T: Codable, Equatable {
        var id: UUID, title: String, day: Date?, done: Bool, doneAt: Date?, carried: Int, eventID: String?, createdAt: Date
        var minutes: Int? = nil // dopo: i backup vecchi non ce l'hanno
    }
    struct W: Codable, Equatable {
        var weekStart: Date, goals: [Goal], review: String, rating: Int?
    }
    struct D: Codable, Equatable {
        var day: Date, text: String
    }
    struct P: Codable, Equatable {
        var id: UUID, name: String, blocks: [Block], createdAt: Date
        // dopo: i backup vecchi non li hanno
        var series: [String]? = nil, repeatFrom: Date? = nil, repeatUntil: Date? = nil
    }

    var version = 1
    var exportedAt = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded())
    var todos: [T]
    var weeks: [W]
    var days: [D]
    var templates: [P]

    /// Niente scritto: non deve mai sovrascrivere un backup buono.
    var isEmpty: Bool { todos.isEmpty && weeks.isEmpty && days.isEmpty && templates.isEmpty }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // date come le tiene Foundation (secondi dal 2001): andata e ritorno senza perdere precisione
        e.outputFormatting = .sortedKeys
        return e
    }()
    static let decoder = JSONDecoder()
}

@MainActor extension Snapshot {
    /// Ordinato: due export degli stessi dati sono identici.
    init(_ c: ModelContext) throws {
        todos = try c.fetch(FetchDescriptor<Todo>()).sorted { $0.id.uuidString < $1.id.uuidString }.map {
            T(id: $0.id, title: $0.title, day: $0.day, done: $0.done, doneAt: $0.doneAt, carried: $0.carried,
              eventID: $0.eventID, createdAt: $0.createdAt, minutes: $0.minutes)
        }
        weeks = try c.fetch(FetchDescriptor<WeekNote>()).sorted { $0.weekStart < $1.weekStart }.map {
            W(weekStart: $0.weekStart, goals: $0.goals, review: $0.review, rating: $0.rating)
        }
        days = try c.fetch(FetchDescriptor<DayNote>()).sorted { $0.day < $1.day }.map { D(day: $0.day, text: $0.text) }
        templates = try c.fetch(FetchDescriptor<WeekTemplate>()).sorted { $0.id.uuidString < $1.id.uuidString }.map {
            P(id: $0.id, name: $0.name, blocks: $0.blocks, createdAt: $0.createdAt,
              series: $0.series, repeatFrom: $0.repeatFrom, repeatUntil: $0.repeatUntil)
        }
    }

    /// Sostituisce tutto quello che c'è nel database.
    func restore(into c: ModelContext) throws {
        try c.delete(model: Todo.self)
        try c.delete(model: WeekNote.self)
        try c.delete(model: DayNote.self)
        try c.delete(model: WeekTemplate.self)
        for t in todos {
            let m = Todo(title: t.title, day: t.day)
            m.id = t.id
            m.done = t.done
            m.doneAt = t.doneAt
            m.carried = t.carried
            m.eventID = t.eventID
            m.createdAt = t.createdAt
            m.minutes = t.minutes
            c.insert(m)
        }
        for w in weeks {
            let m = WeekNote(weekStart: w.weekStart)
            m.goals = w.goals
            m.review = w.review
            m.rating = w.rating
            c.insert(m)
        }
        for d in days {
            let m = DayNote(day: d.day)
            m.text = d.text
            c.insert(m)
        }
        for p in templates {
            let m = WeekTemplate(name: p.name, blocks: p.blocks)
            m.id = p.id
            m.createdAt = p.createdAt
            m.series = p.series ?? []
            m.repeatFrom = p.repeatFrom
            m.repeatUntil = p.repeatUntil
            c.insert(m)
        }
        try c.save()
    }
}
