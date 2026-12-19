import AppIntents
import EventKit
import SwiftData
import SwiftUI
import WidgetKit

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @State private var agenda = Agenda.shared
    @State private var backup = Backup.shared
    @State private var reminders = Reminders.shared
    @State private var adding = false
    @State private var newCategory = ""
    @State private var error: String?
    @State private var importing = false
    @State private var imported: Snapshot?
    @State private var editingCategory: EditCategory?
    @Query(sort: \WeekTemplate.createdAt) private var templates: [WeekTemplate]
    @AppStorage(Theme.key, store: Store.defaults) private var tint = "teal"

    var body: some View {
        NavigationStack {
            Form {
                if !agenda.access {
                    Section {
                        if agenda.asked {
                            AccessBanner()
                        } else {
                            Button("Consenti accesso al Calendario") { Task { await agenda.requestAccess() } }
                        }
                    }
                }
                if agenda.access {
                    Section {
                        ForEach(agenda.calendars, id: \.calendarIdentifier) { c in
                            Toggle(isOn: visible(c)) {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(c.title)
                                        Text(c.source.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Circle().fill(c.color).frame(width: 12, height: 12)
                                }
                            }
                            .contextMenu {
                                if !c.isImmutable {
                                    Button("Nome e colore", systemImage: "paintpalette") { editingCategory = EditCategory(calendar: c) }
                                }
                            }
                        }
                        Button("Nuova categoria", systemImage: "plus") {
                            newCategory = ""
                            adding = true
                        }
                    } header: {
                        Text("Categorie")
                    } footer: {
                        Text("Ogni calendario è una categoria: il colore e le ore in Review vengono da lì. Quelli spenti non compaiono né nell'app né nel widget. Tieni premuto per cambiare nome e colore.")
                    }
                    Section("Nuovi eventi") {
                        Picker("Calendario", selection: $agenda.defaultID) {
                            ForEach(agenda.writable, id: \.calendarIdentifier) { c in
                                Text(c.title).tag(Optional(c.calendarIdentifier))
                            }
                        }
                        Picker("Blocchi dei to-do", selection: $agenda.todoCalendarID) {
                            Text("Come i nuovi eventi").tag(String?.none)
                            ForEach(agenda.writable, id: \.calendarIdentifier) { c in
                                Text(c.title).tag(Optional(c.calendarIdentifier))
                            }
                        }
                        Picker("Promemoria", selection: $agenda.alarmMinutes) {
                            Text("Nessuno").tag(-1)
                            Text("All'ora dell'evento").tag(0)
                            ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) min prima").tag($0) }
                        }
                        Toggle("Live Activity automatiche", isOn: $agenda.autoLive)
                    }
                    Section {
                        Picker("Dalle", selection: $agenda.dayStart) {
                            ForEach(0..<agenda.dayEnd, id: \.self) { Text("\($0):00").tag($0) }
                        }
                        Picker("Alle", selection: $agenda.dayEnd) {
                            ForEach((agenda.dayStart + 1)...24, id: \.self) { Text("\($0):00").tag($0) }
                        }
                    } header: {
                        Text("Giornata")
                    } footer: {
                        Text("Dove cercano posto «Primo spazio libero» e «Pianifica tutti», e le ore libere in cima alla giornata.")
                    }
                }
                Section {
                    Toggle("Review la domenica", isOn: $reminders.reviewOn)
                    if reminders.reviewOn {
                        DatePicker("Ora", selection: time($reminders.reviewMinutes), displayedComponents: .hourAndMinute)
                    }
                    Toggle("Pianifica domani, ogni sera", isOn: $reminders.planOn)
                    if reminders.planOn {
                        DatePicker("Ora", selection: time($reminders.planMinutes), displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Promemoria")
                } footer: {
                    if reminders.denied { Text("Notifiche negate: si riattivano da Impostazioni → organyyyzer → Notifiche.") }
                }
                Section {
                    if templates.isEmpty {
                        Text("Nessuna. Dalla Settimana: menu in alto a destra → Salva come settimana tipo. Oppure creane una vuota e aggiungi i blocchi a mano.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(templates) { t in
                        NavigationLink { TemplateDetail(template: t) } label: {
                            LabeledContent {
                                Text("\(t.blocks.count) blocchi")
                            } label: {
                                Text(t.name)
                                if let r = t.repeatText() { Text(r).foregroundStyle(.tint) } // in uso
                            }
                        }
                    }
                    .onDelete { idx in idx.map { templates[$0] }.forEach(context.delete) }
                    Button("Nuova settimana tipo vuota", systemImage: "plus") {
                        context.insert(WeekTemplate(name: "Settimana tipo \(templates.count + 1)", blocks: []))
                    }
                } header: {
                    Text("Settimane tipo")
                }
                Section {
                    NavigationLink("Cosa capisce la barra") { QuickAddHelp() }
                    SiriTipView(intent: AddIntent())
                    ShortcutsLink()
                } header: {
                    Text("Siri e Comandi rapidi")
                } footer: {
                    Text("«Aggiungi» accetta le stesse frasi della barra. Si può mettere anche sul tasto Azione: Impostazioni → Tasto Azione → Comando rapido.")
                }
                Section {
                    HStack {
                        ForEach(Theme.colors, id: \.name) { c in
                            Button {
                                tint = c.name
                                WidgetCenter.shared.reloadAllTimelines()
                            } label: {
                                Circle().fill(c.color).frame(width: 30, height: 30)
                                    .overlay { if tint == c.name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c.label)
                            .accessibilityAddTraits(tint == c.name ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Aspetto")
                } footer: {
                    Text("Colore di pulsanti e oggi, anche nei widget. I colori degli eventi sono quelli dei calendari.")
                }
                Section {
                    NavigationLink { HowTo() } label: { Label("Come si usa", systemImage: "questionmark.circle") }
                }
                Section {
                    LabeledContent("Sul server", value: backup.statusText)
                    Button("Fai ora") { Task { await backup.upload() } }
                        .disabled(!backup.configured)
                    ShareLink(item: BackupFile(data: (try? Snapshot.encoder.encode(Snapshot(context))) ?? Data()),
                              preview: SharePreview("Backup organyyyzer")) {
                        Label("Esporta in un file", systemImage: "square.and.arrow.up")
                    }
                    Button("Importa da un file", systemImage: "square.and.arrow.down") { importing = true }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("To-do, obiettivi, note e settimane tipo. Gli eventi stanno già nel Calendario.")
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Impostazioni")
            .onAppear {
                // nessuno scelto, o quello scelto non c'è più: si mostra quello che iOS usa davvero
                if !agenda.writable.contains(where: { $0.calendarIdentifier == agenda.defaultID }) {
                    agenda.defaultID = agenda.defaultCalendar?.calendarIdentifier
                }
            }
            .alert("Nuova categoria", isPresented: $adding) {
                TextField("Nome, es. Studio", text: $newCategory)
                Button("Crea") {
                    let name = newCategory.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    do { try agenda.addCategory(name) } catch { self.error = "Categoria non creata: \(error.localizedDescription)" }
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Diventa un calendario nuovo nell'account di quello di default.")
            }
            .sheet(item: $editingCategory) { CategoryEditor(calendar: $0.calendar).presentationDetents([.medium]) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    let snap = try Snapshot.decoder.decode(Snapshot.self, from: Data(contentsOf: url))
                    // un backup vuoto cancellerebbe tutto senza rimettere niente
                    if snap.isEmpty { self.error = "Il file non contiene niente da importare." } else { imported = snap }
                } catch {
                    self.error = "File non valido: non è un backup di organyyyzer."
                }
            }
            .alert("Importa backup", isPresented: Binding(present: $imported), presenting: imported) { snap in
                Button("Sostituisci", role: .destructive) {
                    imported = nil
                    backup.restore(snap)
                }
                Button("Annulla", role: .cancel) { imported = nil }
            } message: { snap in
                Text("Backup del \(snap.exportedAt.formatted(date: .long, time: .shortened)): \(snap.todos.count) to-do, \(snap.weeks.count) settimane, \(snap.templates.count) settimane tipo. Sostituisce tutto quello che c'è sul telefono.")
            }
            .alert("Errore", isPresented: Binding(present: $error)) {
                Button("Ok") { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
    }

    /// Minuti dalla mezzanotte ↔ data per il DatePicker dell'ora.
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Logic.calendar.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
        } set: {
            let c = Logic.calendar.dateComponents([.hour, .minute], from: $0)
            minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    private func visible(_ c: EKCalendar) -> Binding<Bool> {
        Binding {
            !agenda.hidden.contains(c.calendarIdentifier)
        } set: { on in
            if on { agenda.hidden.remove(c.calendarIdentifier) } else { agenda.hidden.insert(c.calendarIdentifier) }
        }
    }
}

/// Blocchi di una settimana tipo: nome, elenco per giorno, scorri per toglierne uno.
private struct TemplateDetail: View {
    @Bindable var template: WeekTemplate
    @State private var adding = false

    var body: some View {
        let blocks = template.blocks.enumerated().sorted { ($0.element.weekday, $0.element.startMinutes) < ($1.element.weekday, $1.element.startMinutes) }
        Form {
            TextField("Nome", text: $template.name)
            if let r = template.repeatText() {
                Section {
                    Label(r, systemImage: "repeat")
                    Button("Smetti di ripeterla da oggi", systemImage: "stop.circle", role: .destructive) {
                        Agenda.shared.stopRepeating(template, from: .now)
                    }
                } footer: {
                    Text("Cambi ai blocchi qui non toccano gli eventi già in calendario: per usarli, «Ripeti ogni settimana» di nuovo dal menu della settimana.")
                }
            }
            ForEach(1...7, id: \.self) { wd in
                let day = blocks.filter { $0.element.weekday == wd }
                if !day.isEmpty {
                    Section(Logic.calendar.weekdaySymbols[wd % 7].sentence) {
                        ForEach(day, id: \.offset) { item in row(item.element) }
                            .onDelete { idx in
                                let remove = Set(idx.map { day[$0].offset })
                                template.blocks = template.blocks.enumerated().filter { !remove.contains($0.offset) }.map(\.element)
                            }
                    }
                }
            }
        }
        .navigationTitle(template.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Aggiungi blocco", systemImage: "plus") { adding = true }
        }
        .sheet(isPresented: $adding) {
            NewBlock { template.blocks.append($0) }.presentationDetents([.medium, .large])
        }
    }

    private func row(_ b: Block) -> some View {
        let start = String(format: "%d:%02d", b.startMinutes / 60, b.startMinutes % 60)
        let e = b.startMinutes + b.minutes
        let end = String(format: "%d:%02d", (e / 60) % 24, e % 60)
        let cal = Agenda.shared.store.calendar(withIdentifier: b.calendarID)
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(cal?.color ?? .gray).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title)
                Text("\(start)–\(end) · \(cal?.title ?? "calendario non trovato: va in quello di default")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Il backup come file JSON per il foglio di condivisione.
private struct BackupFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }
            .suggestedFileName("organyyyzer-\(Date.now.formatted(.iso8601.year().month().day())).json")
    }
}

/// Le cose che non si vedono a colpo d'occhio.
private struct HowTo: View {
    var body: some View {
        List {
            Label("In alto a sinistra passi da Giorno a Settimana. Nella striscia dei giorni tocca un giorno; scorri di lato per cambiare settimana.",
                  systemImage: "calendar.day.timeline.left")
            Label("Tocca le date in alto per saltare a un'altra settimana; la lente cerca eventi, to-do e note.", systemImage: "magnifyingglass")
            Label("Il + in basso: scrivi cosa e quando, «dentista giovedì 15:30», «palestra lun mer ven 18», «latte domani». Tutte le frasi: Impostazioni → Cosa capisce la barra.",
                  systemImage: "plus.circle")
            Label("Tieni premuto un to-do: sposta, durata, primo spazio libero, pianifica a un orario.", systemImage: "hand.tap")
            Label("Trascina to-do e blocchi sugli orari; allarga o stringi le ore con due dita. Tieni premuto un evento per duplicarlo o eliminarlo.",
                  systemImage: "hand.draw")
            Label("Settimana tipo (menu in alto a destra): salvala, poi «Ripeti ogni settimana» fino al giorno che scegli.", systemImage: "square.stack.3d.up")
            Label("Gli obiettivi della settimana sono in Review.", systemImage: "target")
            Label("Nel widget medio o grande tocca un to-do per segnarlo fatto, senza aprire l'app.", systemImage: "widget.small")
            Label("Centro di Controllo → «Aggiungi» di organyyyzer: apre l'app pronta a scrivere.", systemImage: "switch.2")
        }
        .font(.subheadline)
        .navigationTitle("Come si usa")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Esempi per la barra in basso (e per «Aggiungi» di Siri, che usa le stesse frasi).
private struct QuickAddHelp: View {
    private let groups: [(String, [(String, String)])] = [
        ("Eventi", [
            ("dentista giovedì 15:30", "un'ora, giovedì (o quanto è durato l'ultimo «dentista»)"),
            ("corsa domani alle 7 e mezza", "anche «e un quarto», «e 20», «meno un quarto»"),
            ("riunione domani dalle 9 alle 11", "dalle… alle…, oppure 9-11"),
            ("call lunedì 10 per 30 minuti", "durata: 1h, 30m, 1h30, «per 2 ore», «mezz'ora»"),
            ("aperitivo venerdì sera", "mattina 9, pomeriggio 15, sera 20, mezzogiorno; anche «stasera», «stamattina»"),
            ("tennis domani pomeriggio alle 3", "«pomeriggio», «sera»: le 3 sono le 15"),
            ("cena il 20 alle 21", "«il 20», 20/12, 20/12/27"),
            ("corsa domani 7 #sport", "#nome = calendario che comincia così; senza #, un nome già usato torna nel calendario dell'ultima volta"),
            ("esame 15 gennaio alle 9", "mese a parole: «15 gennaio», «il 3 mar»"),
            ("ferie dal 20 al 27 dicembre", "più giorni, tutto il giorno; anche «dal 23/12 al 2/1»"),
        ]),
        ("Routine", [
            ("palestra ogni lun e gio 18", "ogni settimana in quei giorni; basta anche «lun mer ven 18»"),
            ("lavoro da lunedì a venerdì alle 9", "tutti i giorni da… a…; anche «ogni giorno feriale», «ogni weekend»"),
            ("affitto ogni mese il 5", "ogni mese lo stesso giorno"),
            ("vitamine tutti i giorni 8", "ogni giorno, anche «ogni giorno»"),
            ("pulizie ogni settimana sabato 10", "ogni settimana, lo stesso giorno"),
        ]),
        ("To-do (senza orario)", [
            ("latte domani", "to-do di domani"),
            ("studiare domani 2h", "quanto dura: il suo blocco, quando lo metti in calendario, sarà lungo così"),
            ("chiamare banca tra 3 giorni", "tra/fra N giorni o settimane"),
            ("report la prossima settimana", "lunedì della settimana dopo"),
            ("leggere Dune prima o poi", "senza giorno: in «Prima o poi»"),
        ]),
        ("Note e obiettivi", [
            ("nota domani portare la tessera", "riga nella nota di quel giorno"),
            ("obiettivo correre 3 volte", "obiettivo della settimana"),
        ]),
    ]

    var body: some View {
        List {
            ForEach(groups, id: \.0) { title, rows in
                Section(title) {
                    ForEach(rows, id: \.0) { example, meaning in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("«\(example)»").font(.body.monospaced())
                            Text(meaning).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Cosa capisce la barra")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Blocco nuovo per una settimana tipo: giorno, ora, durata, titolo, calendario.
private struct NewBlock: View {
    let add: (Block) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var weekday = 1
    @State private var start = Logic.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now
    @State private var minutes = 60
    @State private var title = ""
    @State private var calendarID = Agenda.shared.defaultCalendar?.calendarIdentifier ?? ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Titolo, es. Palestra", text: $title)
                Picker("Giorno", selection: $weekday) {
                    // weekdaySymbols parte da domenica; qui 1 = lunedì
                    ForEach(1...7, id: \.self) { Text(Logic.calendar.weekdaySymbols[$0 % 7].sentence).tag($0) }
                }
                DatePicker("Inizio", selection: $start, displayedComponents: .hourAndMinute)
                Picker("Durata", selection: $minutes) {
                    ForEach([15, 30, 45, 60, 90, 120, 180, 240, 480], id: \.self) { Text(WeekView.hours($0)).tag($0) }
                }
                Picker("Calendario", selection: $calendarID) {
                    ForEach(Agenda.shared.writable, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                }
            }
            .navigationTitle("Nuovo blocco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aggiungi") {
                        let c = Logic.calendar.dateComponents([.hour, .minute], from: start)
                        add(Block(weekday: weekday, startMinutes: (c.hour ?? 9) * 60 + (c.minute ?? 0), minutes: minutes,
                                  title: title.trimmingCharacters(in: .whitespaces), calendarID: calendarID))
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private struct EditCategory: Identifiable {
    let calendar: EKCalendar
    var id: String { calendar.calendarIdentifier }
}

/// Nome e colore di un calendario: cambiano anche nell'app Calendario.
private struct CategoryEditor: View {
    let calendar: EKCalendar
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = Color.teal
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nome", text: $name)
                ColorPicker("Colore", selection: $color, supportsOpacity: false)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Categoria")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                name = calendar.title
                color = calendar.color
            }
        }
    }

    private func save() {
        let old = (calendar.title, calendar.cgColor)
        calendar.title = name.trimmingCharacters(in: .whitespaces)
        calendar.cgColor = UIColor(color).cgColor
        do {
            try Agenda.shared.store.saveCalendar(calendar, commit: true)
            dismiss()
        } catch {
            (calendar.title, calendar.cgColor) = old // com'era, se iOS non lo accetta
            self.error = "Non salvato: \(error.localizedDescription)"
        }
    }
}
