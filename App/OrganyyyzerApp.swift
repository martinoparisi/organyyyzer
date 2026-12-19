import EventKit
import SwiftData
import SwiftUI
import UserNotifications
import WidgetKit

extension Store {
    /// Un database solo, condiviso con Siri e Comandi rapidi (stesso processo) e letto dal widget.
    @MainActor static let container: ModelContainer = {
        migrate()
        if let c = try? ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(url: url)) { return c }
        // shortcut: contenitore condiviso illeggibile → database della prima versione (il widget non vede i to-do), da capire se succede
        return try! ModelContainer(for: Schema(allModels), configurations: ModelConfiguration())
    }()

    /// Prima versione: il database stava nella cartella dell'app. Si copia una volta nel contenitore condiviso
    /// (il vecchio resta dov'è, non si cancella niente).
    private static func migrate() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        copyOnce(from: URL.applicationSupportDirectory.appending(path: "default.store").path(percentEncoded: false),
                 to: url.path(percentEncoded: false))
    }
}

@main struct OrganyyyzerApp: App {
    let container = Store.container
    @AppStorage(Theme.key, store: Store.defaults) private var tint = "teal"

    init() {
        Backup.shared.context = container.mainContext
        UNUserNotificationCenter.current().delegate = Reminders.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modelContainer(container)
                .tint(Theme.color(tint))
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context
    @State private var agenda = Agenda.shared
    @State private var backup = Backup.shared
    @State private var nav = Nav.shared
    @Query(filter: #Predicate<Todo> { !$0.done && $0.day != nil }) private var open: [Todo]

    var body: some View {
        // badge: to-do da fare oggi (quelli rimasti indietro passano a oggi da soli)
        let today = Logic.calendar.startOfDay(for: .now)
        TabView(selection: $nav.tab) {
            Tab("Settimana", systemImage: "calendar", value: .week) { WeekView() }
                .badge(open.filter { ($0.day ?? .distantFuture) <= today }.count)
            Tab("Review", systemImage: "chart.bar.xaxis", value: .review) { ReviewView() }
            Tab("Impostazioni", systemImage: "gearshape", value: .settings) { SettingsView() }
        }
        .onOpenURL { nav.open($0) }
        .onChange(of: phase) { _, new in
            if new == .active {
                // riaperta un altro giorno: si torna alla settimana di oggi
                if !Logic.calendar.isDate(nav.lastActive, inSameDayAs: .now) {
                    nav.day = Logic.calendar.startOfDay(for: .now)
                    nav.weekStart = Logic.weekStart(.now)
                    nav.reviewWeek = nav.weekStart
                }
                nav.lastActive = .now
                context.carryOver()
                agenda.syncTodos(context)
                LiveBlock.sync(agenda)
                backup.retryIfFailed()
            }
            if new == .background {
                try? context.save() // prima che il widget rilegga il database
                backup.uploadInBackground()
                WidgetCenter.shared.reloadAllTimelines() // to-do cambiati: il widget li rilegge
            }
        }
        .onChange(of: agenda.revision) {
            agenda.syncTodos(context)
            if phase == .active { LiveBlock.sync(agenda) }
        }
        .task {
            context.carryOver()
            if !agenda.asked { await agenda.requestAccess() }
            agenda.syncTodos(context)
            LiveBlock.sync(agenda)
            await backup.checkRestore()
        }
        .alert("Backup trovato", isPresented: Binding(present: $backup.restorable), presenting: backup.restorable) { snap in
            Button("Ripristina") { backup.restore(snap) }
            Button("No, parto da zero", role: .cancel) { backup.restorable = nil }
        } message: { snap in
            Text("Sul server c'è un backup del \(snap.exportedAt.formatted(date: .long, time: .shortened)) con \(snap.todos.count) to-do e \(snap.weeks.count) settimane. Vuoi ripristinarlo? Sostituisce quello che c'è sul telefono.")
        }
    }
}

/// Dove si trova l'app: tab, giornata aperta, settimana mostrata. Condiviso per i link da widget e notifiche.
@MainActor @Observable final class Nav {
    static let shared = Nav()

    enum TabID: Hashable { case week, review, settings }

    var tab = TabID.week
    var weekStart = Logic.weekStart(.now) {
        didSet {
            // il giorno mostrato segue la settimana: oggi se c'è, se no lo stesso giorno della settimana
            guard !Logic.week(weekStart).contains(day) else { return }
            let cal = Logic.calendar
            if Logic.week(weekStart).contains(.now) { day = cal.startOfDay(for: .now); return }
            let offset = min(max(cal.dateComponents([.day], from: oldValue, to: day).day ?? 0, 0), 6)
            day = cal.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart
        }
    }
    /// Giorno mostrato nella vista Giorno.
    var day = Logic.calendar.startOfDay(for: .now)
    /// Settimana mostrata in Review, per conto suo.
    var reviewWeek = Logic.weekStart(.now)
    /// Il controllo «Aggiungi» ha aperto l'app: la prima barra che c'è prende la tastiera (anche ad app appena avviata).
    var wantsAdd = false
    /// Ultima volta in primo piano. Un link (widget, notifica) la aggiorna: il controllo «nuovo giorno» non deve
    /// chiudere la giornata appena aperta, chiunque arrivi prima.
    var lastActive = Date.now

    /// Quel giorno nella vista Giorno (link, ricerca, tocco su un giorno della griglia).
    func show(_ d: Date) {
        day = Logic.calendar.startOfDay(for: d) // prima del giorno: la settimana nuova lo trova già lì
        weekStart = Logic.weekStart(d)
        tab = .week
        UserDefaults.standard.set(false, forKey: "weekGrid") // @AppStorage della settimana lo vede
    }

    /// `organyyyzer://day/<secondi dal 1970>` apre quella giornata, `organyyyzer://review` la review.
    func open(_ url: URL) {
        guard url.scheme == "organyyyzer" else { return }
        lastActive = .now
        switch url.host() {
        case "day":
            guard let ts = Double(url.lastPathComponent) else { return }
            show(Date(timeIntervalSince1970: ts))
        case "tomorrow":
            show(Logic.calendar.date(byAdding: .day, value: 1, to: Logic.calendar.startOfDay(for: .now)) ?? .now)
        case "review":
            reviewWeek = Logic.weekStart(.now) // dalla notifica della domenica: la settimana che finisce
            tab = .review
        default:
            tab = .week
        }
    }
}

// MARK: pezzi comuni

extension Binding where Value == Bool {
    /// Vero finché l'opzionale ha un valore; chiudere l'avviso lo azzera.
    init<T>(present: Binding<T?>) {
        self.init(get: { present.wrappedValue != nil }, set: { if !$0 { present.wrappedValue = nil } })
    }
}

/// «‹ 7 – 13 dic ›»: tocco sul titolo = questa settimana.
struct WeekPicker: View {
    @Binding var weekStart: Date
    @State private var picking = false

    var body: some View {
        HStack(spacing: 12) {
            Button("Settimana prima", systemImage: "chevron.left") { shift(-1) }
            let current = Logic.week(weekStart).contains(.now)
            // tocco = calendario per saltare a qualsiasi settimana; colorato = non è questa settimana
            Button(title) { picking = true }
                .font(.headline)
                .foregroundStyle(current ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                .accessibilityHint("Scegli la settimana")
                .popover(isPresented: $picking) { jump }
            Button("Settimana dopo", systemImage: "chevron.right") { shift(1) }
        }
        .labelStyle(.iconOnly)
    }

    private var jump: some View {
        VStack(spacing: 8) {
            Text("Settimana \(Logic.calendar.component(.weekOfYear, from: weekStart)) · \(title)")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            DatePicker("Settimana", selection: Binding(get: { weekStart }, set: {
                weekStart = Logic.weekStart($0)
                picking = false
            }), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .environment(\.calendar, Logic.calendar) // lunedì primo giorno
            Button("Questa settimana") {
                weekStart = Logic.weekStart(.now)
                picking = false
            }
            .buttonStyle(.bordered)
            .disabled(Logic.week(weekStart).contains(.now))
        }
        .padding()
        .frame(width: 340)
        .presentationCompactAdaptation(.popover)
    }

    private var title: String { Self.title(weekStart) }

    private func shift(_ n: Int) {
        weekStart = Logic.calendar.date(byAdding: .weekOfYear, value: n, to: weekStart) ?? weekStart
    }
}

/// Obiettivi della settimana: spunta, testo, scorri per eliminare.
struct GoalsSection: View {
    let weekStart: Date
    @Environment(\.modelContext) private var context
    @Query private var notes: [WeekNote]
    @Query private var previous: [WeekNote]
    @FocusState private var focused: UUID?

    init(weekStart: Date) {
        self.weekStart = weekStart
        let ws = weekStart
        let prev = Logic.calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart) ?? weekStart
        _notes = Query(filter: #Predicate<WeekNote> { $0.weekStart == ws })
        _previous = Query(filter: #Predicate<WeekNote> { $0.weekStart == prev })
    }

    var body: some View {
        let goals = notes.first?.goals ?? []
        Section {
            ForEach(goals) { g in
                HStack {
                    Button(g.done ? "Fatto" : "Da fare", systemImage: g.done ? "checkmark.circle.fill" : "circle") {
                        withAnimation { edit(g.id) { $0.done.toggle() } }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .sensoryFeedback(trigger: g.done) { _, done in done ? .success : nil }
                    TextField("Obiettivo", text: text(g.id), axis: .vertical)
                        .focused($focused, equals: g.id)
                        .strikethrough(g.done)
                        .foregroundStyle(g.done ? .secondary : .primary)
                }
            }
            .onDelete { idx in notes.first?.goals.remove(atOffsets: idx) }
            let left = (previous.first?.goals ?? []).filter { !$0.done && !$0.text.isEmpty }
            if goals.isEmpty && !left.isEmpty {
                Button("Riprendi \(left.count == 1 ? "l'obiettivo non raggiunto" : "i \(left.count) obiettivi non raggiunti")",
                       systemImage: "arrow.uturn.forward") {
                    context.weekNote(weekStart).goals = left.map { Goal(text: $0.text) }
                }
            }
            Button("Aggiungi obiettivo", systemImage: "plus") {
                let g = Goal()
                context.weekNote(weekStart).goals.append(g)
                focused = g.id
            }
        } header: {
            HStack {
                Text("Obiettivi")
                Spacer()
                let real = goals.filter { !$0.text.isEmpty }
                if !real.isEmpty { Text("\(real.filter(\.done).count) su \(real.count)").monospacedDigit() }
            }
        }
        .onChange(of: focused) { old, _ in
            // lasciato vuoto: via, niente righe bianche
            if let old, let n = notes.first { n.goals.removeAll { $0.id == old && $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
        }
    }

    private func edit(_ id: UUID, _ change: (inout Goal) -> Void) {
        guard let n = notes.first, let i = n.goals.firstIndex(where: { $0.id == id }) else { return }
        change(&n.goals[i])
    }

    private func text(_ id: UUID) -> Binding<String> {
        Binding {
            notes.first?.goals.first { $0.id == id }?.text ?? ""
        } set: { v in
            edit(id) { $0.text = v }
        }
    }
}

/// Riga d'agenda: orari in colonna a sinistra (inizio sopra, fine sotto), colore della categoria, titolo.
struct EventRow: View {
    let event: EKEvent
    /// Giorno in cui la riga si vede: per «2 di 8» negli eventi di più giorni.
    var day: Date?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if event.isAllDay {
                    let part = day.flatMap { Logic.dayOf(start: event.startDate, end: event.endDate, day: $0) }
                    Text(part.map { "giorno\n\($0.n) di \($0.of)" } ?? "tutto il\ngiorno")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(event.startDate.formatted(date: .omitted, time: .shortened)).font(.footnote.weight(.semibold))
                        Text(event.endDate.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(width: 44, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2).fill(event.calendar.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "").foregroundStyle(.primary).lineLimit(2)
                if let place = event.location?.split(separator: "\n").first, !place.isEmpty {
                    Label(String(place), systemImage: "mappin").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if event.hasRecurrenceRules {
                Image(systemName: "arrow.clockwise").font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(event.endDate < .now ? 0.5 : 1) // già finito: più leggero, come nella griglia
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(event.title ?? ""), \(event.timeText)" + (event.location.map { $0.isEmpty ? "" : ", \($0)" } ?? "")
                            + (event.hasRecurrenceRules ? ", si ripete" : ""))
    }
}

struct TodoRow: View {
    let todo: Todo
    /// Orario del suo blocco, se lo si conosce già («15:00–16:00»).
    var time: String?

    var body: some View {
        HStack(spacing: 10) {
            Button(todo.done ? "Fatto" : "Da fare", systemImage: todo.done ? "checkmark.circle.fill" : "circle") {
                withAnimation { todo.toggle() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title3)
            .sensoryFeedback(trigger: todo.done) { _, done in done ? .success : nil }
            Text(todo.title)
                .strikethrough(todo.done)
                .foregroundStyle(todo.done ? .secondary : .primary)
            Spacer()
            if let time {
                Text(time).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else if todo.eventID != nil {
                Image(systemName: "clock").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Nel calendario")
            } else if let m = todo.minutes, !todo.done {
                Text(WeekView.hours(m)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if todo.carried > 0 {
                Label("\(todo.carried)", systemImage: "arrow.uturn.forward")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        // VoiceOver: una riga sola, doppio tocco = fatto / da fare
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([todo.title, todo.done ? "fatto" : "da fare",
                             time ?? (todo.eventID != nil ? "nel calendario" : todo.minutes.map { "dura \(WeekView.hours($0))" }),
                             todo.carried > 0 ? "riportato \(todo.carried) volte" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { withAnimation { todo.toggle() } }
    }
}

/// Calendario negato: senza, l'app tiene solo to-do e note.
struct AccessBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Calendario non autorizzato", systemImage: "calendar.badge.exclamationmark").font(.headline)
            Text("Gli eventi stanno nel Calendario di iOS. Consenti l'accesso completo per vederli e crearli.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Apri Impostazioni") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }
}
