import ActivityKit
import EventKit
import EventKitUI
import SwiftData
import SwiftUI
import WidgetKit

/// Il Calendario Apple: eventi, ripetizioni, promemoria e categorie (= calendari) stanno lì, sincronizzati da iOS.
@MainActor @Observable final class Agenda {
    static let shared = Agenda()

    let store = EKEventStore()
    private(set) var access = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var asked = EKEventStore.authorizationStatus(for: .event) != .notDetermined
    /// Sale a ogni modifica del calendario, anche da altre app: chi legge gli eventi si ricalcola.
    private(set) var revision = 0
    /// Eventi da due mesi fa a due settimane avanti, per i suggerimenti della barra: riletti solo se il calendario cambia.
    @ObservationIgnored private var recentCache: (key: String, events: [EKEvent])?

    /// Nel contenitore condiviso: anche il widget salta i calendari nascosti.
    var hidden = Set(Store.defaults.stringArray(forKey: "hiddenCalendars")
                     ?? UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? []) {
        didSet {
            Store.defaults.set(Array(hidden), forKey: "hiddenCalendars")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    var defaultID = UserDefaults.standard.string(forKey: "defaultCalendar") {
        didSet { UserDefaults.standard.set(defaultID, forKey: "defaultCalendar") }
    }
    /// Calendario dei blocchi creati dai to-do; nil = quello dei nuovi eventi.
    var todoCalendarID = UserDefaults.standard.string(forKey: "todoCalendar") {
        didSet { UserDefaults.standard.set(todoCalendarID, forKey: "todoCalendar") }
    }
    /// Minuti di preavviso sui nuovi eventi; -1 = nessun promemoria.
    var alarmMinutes = UserDefaults.standard.object(forKey: "alarmMinutes") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(alarmMinutes, forKey: "alarmMinutes") }
    }
    var autoLive = UserDefaults.standard.object(forKey: "autoLive") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoLive, forKey: "autoLive") }
    }
    /// Ore a settimana che si vogliono dare a una categoria (id calendario → minuti), confrontate in Review.
    var targets = UserDefaults.standard.dictionary(forKey: "targets") as? [String: Int] ?? [:] {
        didSet { UserDefaults.standard.set(targets, forKey: "targets") }
    }
    /// Ore in cui si cercano i buchi liberi (primo spazio libero, pianifica tutti, riepilogo della giornata).
    var dayStart = UserDefaults.standard.object(forKey: "dayStart") as? Int ?? 8 {
        didSet { UserDefaults.standard.set(dayStart, forKey: "dayStart") }
    }
    var dayEnd = UserDefaults.standard.object(forKey: "dayEnd") as? Int ?? 22 {
        didSet { UserDefaults.standard.set(dayEnd, forKey: "dayEnd") }
    }
    /// «tra le 8 e le 22», per i messaggi.
    var windowText: String { "tra le \(dayStart) e le \(dayEnd)" }

    private init() {
        Store.defaults.set(Array(hidden), forKey: "hiddenCalendars") // copia per il widget, anche dalla prima versione
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            Task { @MainActor in
                Agenda.shared.revision += 1
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    func requestAccess() async {
        access = (try? await store.requestFullAccessToEvents()) ?? false
        asked = true
        revision += 1
    }

    var calendars: [EKCalendar] {
        _ = revision
        guard access else { return [] }
        return store.calendars(for: .event).sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    var visible: [EKCalendar] { calendars.filter { !hidden.contains($0.calendarIdentifier) } }
    var writable: [EKCalendar] { calendars.filter(\.allowsContentModifications) }

    var defaultCalendar: EKCalendar? {
        if let defaultID, let c = store.calendar(withIdentifier: defaultID), c.allowsContentModifications { return c }
        return store.defaultCalendarForNewEvents
    }

    /// Eventi dei calendari visibili: prima quelli di tutto il giorno, poi per ora.
    func events(in range: DateInterval) -> [EKEvent] {
        let cals = visible
        guard !cals.isEmpty else { return [] }
        let p = store.predicateForEvents(withStart: range.start, end: range.end, calendars: cals)
        return store.events(matching: p).sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
    }

    /// Evento nuovo, non salvato, col calendario e il promemoria di default.
    func newEvent(title: String = "", start: Date, end: Date? = nil, calendar: EKCalendar? = nil) -> EKEvent {
        let e = EKEvent(eventStore: store)
        e.title = title
        e.startDate = start
        e.endDate = end ?? start.addingTimeInterval(3600)
        e.calendar = calendar ?? defaultCalendar
        if alarmMinutes >= 0 { e.addAlarm(EKAlarm(relativeOffset: -Double(alarmMinutes * 60))) }
        return e
    }

    /// «#lav» → il primo calendario scrivibile il cui nome comincia così (maiuscole e accenti non contano).
    func calendar(matching tag: String) -> EKCalendar? {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        return writable.first { fold($0.title).hasPrefix(fold(tag)) }
    }

    /// Evento dall'inserimento rapido: con ora o di tutto il giorno, eventualmente ripetuto, nel calendario di «#tag».
    func newEvent(_ q: QuickAdd) -> EKEvent {
        let e: EKEvent
        let q = resolved(q)
        let cal = q.category.flatMap(calendar(matching:)) ?? usualCalendar(for: q.title)
        if let s = q.start, let end = q.end {
            e = newEvent(title: q.title, start: s, end: end, calendar: cal)
        } else {
            // tutto il giorno: un giorno solo, o fino a `until` compreso
            e = newEvent(title: q.title, start: q.day, end: q.until ?? q.day, calendar: cal)
            e.isAllDay = true
            e.alarms = nil // il preavviso in minuti su un evento di tutto il giorno suonerebbe la sera prima
        }
        if q.monthly {
            e.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)) // stesso giorno del mese
        } else if let days = q.repeats {
            e.addRecurrenceRule(days.isEmpty
                ? EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
                : EKRecurrenceRule(recurrenceWith: .weekly, interval: 1,
                                   daysOfTheWeek: days.compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } },
                                   daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                                   setPositions: nil, end: nil))
        }
        return e
    }

    /// Calendario dell'ultimo evento con lo stesso titolo (due mesi indietro, due settimane avanti):
    /// «palestra lun 18» torna nel calendario della palestra anche senza #categoria.
    func usualCalendar(for title: String) -> EKCalendar? { usual(title)?.calendar }

    /// Due mesi indietro e due settimane avanti. Letti una volta per modifica del calendario: la barra li usa a ogni lettera.
    var recent: [EKEvent] {
        let key = "\(revision)-\(hidden.sorted())-\(Logic.calendar.startOfDay(for: .now).timeIntervalSince1970)"
        if let c = recentCache, c.key == key { return c.events }
        let events = events(in: DateInterval(start: .now.addingTimeInterval(-60 * 86400), end: .now.addingTimeInterval(14 * 86400)))
        recentCache = (key, events)
        return events
    }

    /// Durata non detta: quella dell'ultimo evento con lo stesso titolo (anteprima, evento e Siri dicono la stessa).
    func resolved(_ q: QuickAdd) -> QuickAdd {
        guard q.defaultLength, let s = q.start, let last = usual(q.title), !last.isAllDay else { return q }
        var r = q
        r.end = s.addingTimeInterval(last.endDate.timeIntervalSince(last.startDate))
        return r
    }

    /// Ultimo evento con lo stesso titolo, in un calendario scrivibile.
    func usual(_ title: String) -> EKEvent? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return recent.last {
            $0.calendar.allowsContentModifications
                && $0.title?.compare(t, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    /// Salva e restituisce l'identificativo (per legarlo a un to-do). Se non riesce, l'evento torna com'era.
    @discardableResult func save(_ e: EKEvent) throws -> String? {
        recentCache = nil // anche prima che arrivi l'avviso di modifica
        do {
            try store.save(e, span: .thisEvent, commit: true)
        } catch {
            e.rollback()
            throw error
        }
        return e.eventIdentifier
    }

    func event(_ id: String) -> EKEvent? { store.event(withIdentifier: id) }

    /// Copia alla stessa ora, `days` giorni dopo (senza ripetizione: è una volta sola).
    func duplicate(_ e: EKEvent, days: Int) throws {
        let cal = Logic.calendar
        guard let s = cal.date(byAdding: .day, value: days, to: e.startDate),
              let end = cal.date(byAdding: .day, value: days, to: e.endDate) else { return }
        let copy = newEvent(title: e.title ?? "", start: s, end: end, calendar: e.calendar.allowsContentModifications ? e.calendar : nil)
        copy.isAllDay = e.isAllDay
        if e.isAllDay { copy.alarms = nil } // il preavviso in minuti suonerebbe la sera prima
        copy.location = e.location
        copy.notes = e.notes
        try save(copy)
    }

    /// Nuova categoria = nuovo calendario, nello stesso account di quello di default.
    func addCategory(_ name: String) throws {
        let c = EKCalendar(for: .event, eventStore: store)
        c.title = name
        c.source = defaultCalendar?.source
        c.cgColor = [UIColor.systemTeal, .systemOrange, .systemPink, .systemPurple, .systemGreen, .systemYellow, .systemBlue]
            .randomElement()!.cgColor
        try store.saveCalendar(c, commit: true)
    }
}

extension Store {
    /// Da `DoneTodoIntent` (widget, Live Activity): fatto, salva, aggiorna il widget, chiude la Live Activity del blocco.
    @MainActor static func markDone(_ id: String) {
        guard let uuid = UUID(uuidString: id) else { return }
        let context = container.mainContext
        if let t = try? context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.id == uuid })).first, !t.done {
            t.toggle()
            try? context.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
        for a in Activity<BlockAttributes>.activities where a.attributes.todo == id {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

// MARK: to-do legati a un blocco

extension Agenda {
    /// Il blocco creato dal to-do, se c'è ancora nel calendario.
    func block(of t: Todo) -> EKEvent? { t.eventID.flatMap(event) }

    /// Mette il to-do in calendario a quell'ora (o sposta il blocco che ha già).
    func schedule(_ t: Todo, at start: Date, minutes: Int? = nil) throws {
        if let e = block(of: t) {
            let length = minutes.map { Double($0) * 60 } ?? e.endDate.timeIntervalSince(e.startDate)
            e.startDate = start
            e.endDate = start.addingTimeInterval(length)
            try save(e)
        } else {
            let cal = todoCalendarID.flatMap { store.calendar(withIdentifier: $0) }.flatMap { $0.allowsContentModifications ? $0 : nil }
            t.eventID = try save(newEvent(title: t.title, start: start, end: start.addingTimeInterval(Double(minutes ?? t.minutes ?? 60) * 60), calendar: cal))
        }
        t.day = Logic.calendar.startOfDay(for: start)
    }

    /// Cambia giorno: un blocco futuro si sposta con lui alla stessa ora, uno passato resta come storico.
    func move(_ t: Todo, to day: Date) {
        let cal = Logic.calendar
        let newDay = cal.startOfDay(for: day)
        if let e = block(of: t) {
            if e.endDate > .now, let old = t.day, let delta = cal.dateComponents([.day], from: old, to: newDay).day,
               let s = cal.date(byAdding: .day, value: delta, to: e.startDate),
               let end = cal.date(byAdding: .day, value: delta, to: e.endDate) {
                e.startDate = s
                e.endDate = end
                if (try? save(e)) == nil { t.eventID = nil }
            } else {
                t.eventID = nil
            }
        }
        t.day = newDay
    }

    /// Toglie il blocco dal calendario (solo se è ancora da venire) e scollega il to-do.
    func unschedule(_ t: Todo) {
        if let e = block(of: t), e.startDate > .now { try? store.remove(e, span: .thisEvent, commit: true) }
        t.eventID = nil
    }

    /// «Prima o poi»: niente giorno e niente blocco.
    func undate(_ t: Todo) {
        unschedule(t)
        t.day = nil
    }

    /// Fascia della giornata in cui si pianifica (impostazione, di default 8–22).
    func window(_ day: Date) -> DateInterval? {
        let cal = Logic.calendar
        guard let open = cal.date(bySettingHour: dayStart, minute: 0, second: 0, of: day),
              let close = dayEnd >= 24 ? cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day))
                                       : cal.date(bySettingHour: dayEnd, minute: 0, second: 0, of: day),
              close > open else { return nil }
        return DateInterval(start: open, end: close)
    }

    /// Primo spazio libero nel giorno, nella fascia scelta (da adesso, se è oggi). Gli eventi «libero» non contano.
    func firstFree(on day: Date, minutes: Int = 60) -> Date? {
        guard let w = window(day) else { return nil }
        let (open, close) = (w.start, w.end)
        let busy = events(in: Logic.day(day)).filter { !$0.isAllDay && $0.availability != .free }
            .map { (start: $0.startDate!, end: $0.endDate!) }
        return Logic.freeSlot(busy: busy, from: max(open, .now), until: close, minutes: minutes)
    }

    /// Blocchi cambiati fuori dall'app (scheda evento, Calendario): il to-do segue giorno e titolo del suo blocco,
    /// e si scollega se il blocco è stato cancellato.
    func syncTodos(_ context: ModelContext) {
        guard access else { return }
        let d = FetchDescriptor<Todo>(predicate: #Predicate { !$0.done && $0.eventID != nil })
        for t in (try? context.fetch(d)) ?? [] {
            guard let e = block(of: t) else {
                t.eventID = nil
                continue
            }
            let day = Logic.calendar.startOfDay(for: e.startDate)
            if t.day != day { t.day = day }
            if let title = e.title, !title.isEmpty, title != t.title { t.title = title }
        }
    }

    func rename(_ t: Todo, _ title: String) {
        t.title = title
        if let e = block(of: t) {
            e.title = title
            _ = try? save(e)
        }
    }

    func delete(_ t: Todo, in context: ModelContext) {
        unschedule(t)
        context.delete(t)
    }
}

extension EKCalendar {
    var color: Color { Color(cgColor: cgColor ?? UIColor.systemGray.cgColor) }
    var rgb: [Double] {
        let c = UIColor(cgColor: cgColor ?? UIColor.systemGray.cgColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b].map(Double.init)
    }
}

extension EKEvent {
    /// «15:30–16:30», o «Tutto il giorno».
    var timeText: String {
        isAllDay ? "Tutto il giorno"
            : "\(startDate.formatted(date: .omitted, time: .shortened))–\(endDate.formatted(date: .omitted, time: .shortened))"
    }
}

struct EditTarget: Identifiable {
    let id = UUID()
    let event: EKEvent
    /// Nuovo = editor subito; esistente = scheda dettagli, con «Modifica» solo se il calendario lo permette.
    let new: Bool
    init(_ event: EKEvent, new: Bool = false) {
        self.event = event
        self.new = new
    }
}

struct EventSheet: View {
    let target: EditTarget

    var body: some View {
        if target.new {
            EventEditor(event: target.event).ignoresSafeArea()
        } else {
            EventViewer(event: target.event).ignoresSafeArea()
        }
    }
}

/// Scheda dettagli di sistema: modifica (con la scelta «solo questo / tutti i futuri» sulle routine) ed elimina.
struct EventViewer: UIViewControllerRepresentable {
    let event: EKEvent
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = EKEventViewController()
        vc.event = event
        vc.allowsEditing = true
        vc.delegate = context.coordinator
        // fuori da un popover la scheda non ha un tasto per chiudere
        let dismiss = context.coordinator.dismiss
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in dismiss() })
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ nav: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, EKEventViewDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }

        func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction) {
            dismiss()
        }
    }
}

/// Editor di sistema: ripetizioni (le routine), promemoria, calendario, elimina. Tutto già fatto da Apple.
struct EventEditor: UIViewControllerRepresentable {
    let event: EKEvent
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let vc = EKEventEditViewController()
        vc.eventStore = Agenda.shared.store
        vc.event = event
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            dismiss()
        }
    }
}

/// Live Activity dei blocchi: da iOS 26 si programmano, iOS le accende da solo all'inizio del blocco.
@MainActor enum LiveBlock {
    static func key(_ e: EKEvent) -> String { "\(e.eventIdentifier ?? "")@\(Int(e.startDate.timeIntervalSince1970))" }

    /// In primo piano (iOS accetta le richieste solo lì): via quelle finite o di eventi spariti, programma le prossime.
    static func sync(_ agenda: Agenda) {
        guard agenda.access else { return }
        let now = Date.now
        let around = agenda.events(in: DateInterval(start: now.addingTimeInterval(-86400), end: now.addingTimeInterval(86400)))
        let alive = Set(around.map(key))
        // anche quelle di un to-do segnato fatto nell'app
        let done = Set(((try? Store.container.mainContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.done && $0.eventID != nil }))) ?? [])
            .map(\.id.uuidString))
        for a in Activity<BlockAttributes>.activities
        where a.content.state.end <= now || !alive.contains(a.attributes.key) || a.attributes.todo.map(done.contains) == true {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        guard agenda.autoLive else { return }
        // già chieste una volta: se l'hai tolta a mano non torna alla prossima apertura
        let skip = Set(Activity<BlockAttributes>.activities.map(\.attributes.key)).union(requested)
        // shortcut: solo i prossimi 3 entro 12 ore, il resto si programma alla prossima apertura dell'app
        // gli eventi segnati «libero» (promemoria, cose di altri) non meritano la Dynamic Island
        let next = around.filter { !$0.isAllDay && $0.availability != .free && $0.endDate > now
            && $0.startDate < now.addingTimeInterval(12 * 3600) }.prefix(3)
        for e in next where !skip.contains(key(e)) { start(e) }
    }

    private static var requested: [String] {
        get { UserDefaults.standard.stringArray(forKey: "liveRequested") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(50)), forKey: "liveRequested") }
    }

    static func start(_ e: EKEvent) {
        requested.append(key(e))
        let end: Date = e.endDate
        let endOfDay: Date = Logic.calendar.dateInterval(of: .day, for: e.startDate)?.end ?? end
        let next = endOfDay > end ? Agenda.shared.events(in: DateInterval(start: end, end: endOfDay))
            .first { !$0.isAllDay && $0.startDate >= end } : nil
        let id = e.eventIdentifier ?? ""
        let todo = try? Store.container.mainContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.eventID == id && !$0.done })).first
        let attrs = BlockAttributes(key: key(e), title: e.title ?? "", category: e.calendar?.title ?? "", rgb: e.calendar?.rgb ?? [0.5, 0.5, 0.5],
                                    next: next.map { "Poi: \($0.title ?? "") alle \($0.startDate.formatted(date: .omitted, time: .shortened))" },
                                    todo: todo?.id.uuidString)
        let content = ActivityContent(state: BlockAttributes.ContentState(start: e.startDate, end: max(e.endDate, e.startDate)),
                                      staleDate: e.endDate)
        // se le Live Activity sono spente nelle Impostazioni non succede niente, va bene così
        if e.startDate > .now.addingTimeInterval(60) {
            let alert = AlertConfiguration(title: "\(attrs.title)", body: "Inizia ora", sound: .default)
            _ = try? Activity.request(attributes: attrs, content: content, pushType: nil, style: .standard,
                                      alertConfiguration: alert, start: e.startDate)
        } else {
            _ = try? Activity.request(attributes: attrs, content: content)
        }
    }
}
