import AppIntents
import SwiftData
import WidgetKit

/// «Ehi Siri, aggiungi a organyyyzer» → stessa frase dell'inserimento rapido.
struct AddIntent: AppIntent {
    static let title: LocalizedStringResource = "Aggiungi"
    static let description = IntentDescription("Aggiunge un evento o un to-do scritto come nell'inserimento rapido: «dentista giovedì 15:30», «latte domani».")

    @Parameter(title: "Cosa", requestValueDialog: "Cosa aggiungo?")
    var text: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let q = QuickAdd.parse(text, base: .now) else {
            return .result(dialog: "Non ho capito cosa aggiungere: dimmi anche cosa, non solo quando.")
        }
        if q.goal {
            let context = Store.container.mainContext
            context.weekNote(Logic.weekStart(q.day)).goals.append(Goal(text: q.title))
            try context.save()
            return .result(dialog: "Obiettivo aggiunto: \(q.title).")
        }
        if q.note {
            let context = Store.container.mainContext
            context.appendNote(q.title, to: q.day)
            try context.save()
            return .result(dialog: "Nota aggiunta a \(QuickAddBar.day(q.day)).")
        }
        if q.isEvent {
            let agenda = Agenda.shared
            guard agenda.access else { return .result(dialog: "Apri organyyyzer e consenti l'accesso al Calendario.") }
            try agenda.save(agenda.newEvent(q))
            return .result(dialog: "Fatto: \(q.title), \(QuickAddBar.when(agenda.resolved(q))).")
        }
        let context = Store.container.mainContext
        let t = Todo(title: q.title, day: q.someday ? nil : q.day)
        t.minutes = q.minutes
        context.insert(t)
        try context.save()
        WidgetCenter.shared.reloadAllTimelines() // il widget mostra i to-do di oggi
        return .result(dialog: q.someday ? "Fatto: \(q.title), senza giorno."
                                         : "Fatto: \(q.title), \(QuickAddBar.day(q.day)).")
    }
}

/// «Cosa ho oggi in organyyyzer»: prossimi impegni e to-do aperti.
struct TodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Cosa ho oggi"
    static let description = IntentDescription("Dice i prossimi impegni di oggi e quanti to-do restano.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date.now
        let today = Logic.calendar.startOfDay(for: now)
        let events = Agenda.shared.events(in: Logic.day(now)).filter { !$0.isAllDay && $0.endDate > now }
        let todos = (try? Store.container.mainContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.day == today && !$0.done }))) ?? []
        let list = events.prefix(4).map { "\($0.startDate.formatted(date: .omitted, time: .shortened)) \($0.title ?? "")" }
        var parts = [list.isEmpty ? "Oggi non hai altri impegni." : "Prossimi: \(list.formatted(.list(type: .and)))."]
        if events.count > 4 { parts.append("E altri \(events.count - 4).") }
        parts.append(todos.isEmpty ? "Nessun to-do aperto." : todos.count == 1 ? "Un to-do: \(todos[0].title)." : "\(todos.count) to-do aperti.")
        return .result(dialog: "\(parts.joined(separator: " "))")
    }
}

struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddIntent(),
                    phrases: ["Aggiungi a \(.applicationName)", "Aggiungi in \(.applicationName)", "Nuovo in \(.applicationName)"],
                    shortTitle: "Aggiungi", systemImageName: "plus.circle")
        AppShortcut(intent: TodayIntent(),
                    phrases: ["Cosa ho oggi in \(.applicationName)", "Com'è la giornata in \(.applicationName)"],
                    shortTitle: "Oggi", systemImageName: "calendar")
    }
}
