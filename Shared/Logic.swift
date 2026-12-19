import Foundation

/// Calcoli puri, senza SwiftData né EventKit: si testano da soli (`Tests/LogicTests.swift`).
extension String {
    /// «Sabato 12 dicembre»: maiuscola solo all'inizio (`capitalized` farebbe «Dicembre»).
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}

enum Logic {
    /// Settimana italiana: parte di lunedì.
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "it_IT")
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        c.timeZone = .autoupdatingCurrent // in viaggio segue il fuso del telefono
        return c
    }()

    // MARK: settimana

    /// Lunedì alle 00:00 della settimana che contiene `d`.
    static func weekStart(_ d: Date, cal: Calendar = calendar) -> Date {
        cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    /// Da lunedì 00:00 al lunedì dopo: col cambio d'ora dura 167 o 169 ore.
    static func week(_ d: Date, cal: Calendar = calendar) -> DateInterval {
        cal.dateInterval(of: .weekOfYear, for: d) ?? DateInterval(start: cal.startOfDay(for: d), duration: 7 * 86400)
    }

    static func days(of weekStart: Date, cal: Calendar = calendar) -> [Date] {
        (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
    }

    static func day(_ d: Date, cal: Calendar = calendar) -> DateInterval {
        cal.dateInterval(of: .day, for: d) ?? DateInterval(start: cal.startOfDay(for: d), duration: 86400)
    }

    // MARK: to-do

    /// Il to-do va riportato a oggi: non fatto e con un giorno già passato.
    static func needsCarry(day: Date?, done: Bool, today: Date, cal: Calendar = calendar) -> Bool {
        guard let day, !done else { return false }
        return cal.startOfDay(for: day) < cal.startOfDay(for: today)
    }

    // MARK: ore per categoria

    struct Span: Equatable {
        var key: String
        var start: Date
        var end: Date
    }

    /// Minuti per categoria dentro `range`: gli eventi a cavallo contano solo per la parte dentro.
    static func minutesByCategory(_ spans: [Span], in range: DateInterval) -> [String: Int] {
        var out: [String: Int] = [:]
        for s in spans {
            let secs = min(s.end, range.end).timeIntervalSince(max(s.start, range.start))
            if secs > 0 { out[s.key, default: 0] += Int(secs / 60) }
        }
        return out
    }

    /// Minuti occupati nell'intervallo, contando una volta sola i pezzi dove gli eventi si sovrappongono.
    static func busyMinutes(_ spans: [(start: Date, end: Date)], in range: DateInterval) -> Int {
        var total = 0.0, reach = range.start
        for s in spans.sorted(by: { $0.start < $1.start }) {
            let a = max(s.start, reach), b = min(s.end, range.end)
            if b > a { total += b.timeIntervalSince(a) }
            reach = max(reach, min(s.end, range.end))
        }
        return Int(total / 60)
    }

    // MARK: timeline del giorno

    /// Minuto del giorno sull'orologio (giusto anche nei giorni del cambio d'ora), tagliato a quella giornata.
    static func minute(_ d: Date, of day: Date, isEnd: Bool = false, cal: Calendar = calendar) -> Int {
        let r = cal.dateInterval(of: .day, for: day) ?? DateInterval(start: day, duration: 86400)
        if d <= r.start { return 0 }
        if d >= r.end { return isEnd ? 24 * 60 : 24 * 60 - 1 }
        let c = cal.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Ore da mostrare in una timeline: dalla prima cosa (o dall'inizio della giornata) all'ultima (o alla fine),
    /// con un'ora di margine per parte. Niente notte vuota da scorrere. `spans` e `now` in minuti del giorno.
    static func hourRange(_ spans: [(start: Int, end: Int)], dayStart: Int, dayEnd: Int, now: Int? = nil) -> Range<Int> {
        let first = ([dayStart * 60] + spans.map(\.start) + (now.map { [$0] } ?? [])).min()! / 60
        let last = ([dayEnd * 60] + spans.map(\.end) + (now.map { [$0 + 1] } ?? [])).max()!
        let lower = max(first - 1, 0)
        return lower..<min(max((last + 59) / 60 + 1, lower + 1), 24)
    }

    /// Buchi liberi di almeno `minimum` minuti tra `from` e `to` (minuti del giorno), con gli impegni che si sovrappongono uniti.
    static func gaps(_ spans: [(start: Int, end: Int)], from: Int, to: Int, minimum: Int) -> [(start: Int, end: Int)] {
        var out: [(start: Int, end: Int)] = []
        var t = from
        for s in spans.sorted(by: { $0.start < $1.start }) where s.end > t {
            if s.start >= to { break }
            if s.start - t >= minimum { out.append((t, s.start)) }
            t = max(t, s.end)
        }
        if to - t >= minimum { out.append((t, to)) }
        return out
    }

    /// Evento di più giorni: che giorno è `day` e quanti sono in tutto («2 di 8»); nil se dura un giorno solo.
    static func dayOf(start: Date, end: Date, day: Date, cal: Calendar = calendar) -> (n: Int, of: Int)? {
        let first = cal.startOfDay(for: start)
        // la fine è esclusa: un evento che finisce a mezzanotte non occupa il giorno dopo
        let last = cal.startOfDay(for: end.addingTimeInterval(-1))
        guard let total = cal.dateComponents([.day], from: first, to: last).day, total > 0,
              let n = cal.dateComponents([.day], from: first, to: cal.startOfDay(for: day)).day, (0...total).contains(n)
        else { return nil }
        return (n + 1, total + 1)
    }

    /// Minuto del giorno toccato nella timeline, a scatti di 15.
    static func slot(y: Double, hourHeight: Double) -> Int {
        let m = Int((y / hourHeight * 60 / 15).rounded(.down)) * 15
        return min(max(m, 0), 24 * 60 - 15)
    }

    /// Colonne per gli eventi che si sovrappongono: `(colonna, colonne del gruppo)`, nell'ordine ricevuto.
    static func columns(_ spans: [(start: Int, end: Int)]) -> [(col: Int, of: Int)] {
        let order = spans.indices.sorted { (spans[$0].start, spans[$0].end) < (spans[$1].start, spans[$1].end) }
        var out = Array(repeating: (col: 0, of: 1), count: spans.count)
        var group: [Int] = [], colEnds: [Int] = [], groupEnd = Int.min
        func close() {
            for i in group { out[i].of = colEnds.count }
            group = []
            colEnds = []
        }
        for i in order {
            let s = spans[i]
            if s.start >= groupEnd { close() }
            // durata zero: occupa comunque un minuto, se no due eventi alla stessa ora si sovrappongono
            let end = max(s.end, s.start + 1)
            if let c = colEnds.firstIndex(where: { $0 <= s.start }) {
                colEnds[c] = end
                out[i].col = c
            } else {
                colEnds.append(end)
                out[i].col = colEnds.count - 1
            }
            group.append(i)
            groupEnd = max(groupEnd, end)
        }
        close()
        return out
    }

    /// Primo spazio libero di `minutes` minuti tra `from` e `until`, a scatti di 15 minuti, evitando gli intervalli occupati.
    static func freeSlot(busy: [(start: Date, end: Date)], from: Date, until: Date, minutes: Int) -> Date? {
        // i fusi orari sono tutti multipli di 15 minuti: arrotondare sul 1970 va bene anche sull'orologio di casa
        func up(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 900).rounded(.up) * 900) }
        let length = Double(minutes) * 60
        var t = up(from)
        for b in busy.sorted(by: { $0.start < $1.start }) where b.end > t {
            if b.start.timeIntervalSince(t) >= length { break }
            t = max(t, up(b.end))
        }
        return t.addingTimeInterval(length) <= until ? t : nil
    }

    // MARK: settimana tipo

    /// Blocco di settimana tipo → date vere. `weekday` 1 = lunedì. Ora impostata sul giorno: giusta anche col cambio d'ora.
    static func blockDates(weekStart: Date, weekday: Int, startMinutes: Int, minutes: Int,
                           cal: Calendar = calendar) -> (start: Date, end: Date)? {
        guard let day = cal.date(byAdding: .day, value: weekday - 1, to: weekStart),
              let start = cal.date(bySettingHour: startMinutes / 60, minute: startMinutes % 60, second: 0, of: day)
        else { return nil }
        return (start, start.addingTimeInterval(Double(minutes) * 60))
    }

    /// L'inverso: un evento della settimana → giorno 1…7, minuto di inizio, durata.
    static func block(start: Date, end: Date, weekStart: Date,
                      cal: Calendar = calendar) -> (weekday: Int, startMinutes: Int, minutes: Int)? {
        guard let d = cal.dateComponents([.day], from: weekStart, to: cal.startOfDay(for: start)).day, (0..<7).contains(d)
        else { return nil }
        let hm = cal.dateComponents([.hour, .minute], from: start)
        return (d + 1, (hm.hour ?? 0) * 60 + (hm.minute ?? 0), max(Int(end.timeIntervalSince(start) / 60), 15))
    }
}

/// Inserimento rapido in italiano: «dentista giovedì 15:30», «riunione domani dalle 9 alle 11», «latte domani».
/// Con un orario → evento; senza → to-do di quel giorno; senza data → to-do del giorno base.
/// «ogni lunedì 18», «ogni mar e gio alle 7», «tutti i giorni alle 8» → evento che si ripete (senza ora: di tutto il giorno).
struct QuickAdd: Equatable {
    var title: String
    var day: Date
    var start: Date?
    var end: Date?
    /// `nil` = una volta; `[]` = ogni giorno; altrimenti ogni settimana in quei giorni (`Calendar.weekday`, 1 = domenica).
    var repeats: [Int]?
    /// «prima o poi», «senza data»: to-do senza giorno.
    var someday = false
    /// «#lavoro»: inizio del nome del calendario in cui va l'evento.
    var category: String?
    /// «nota domani portare i documenti»: testo per la nota di quel giorno (solo il giorno si toglie).
    var note = false
    /// «obiettivo correre 3 volte»: obiettivo della settimana di quel giorno.
    var goal = false
    /// «ferie dal 20 al 27»: ultimo giorno di un evento di più giorni, tutto il giorno.
    var until: Date?
    /// «affitto ogni mese il 5»: si ripete ogni mese lo stesso giorno.
    var monthly = false
    /// Orario senza fine né durata: l'ora di default si può sostituire con la durata solita di quell'evento.
    var defaultLength = false
    /// Durata detta senza orario («studiare domani 2h»): per un to-do, quanto sarà lungo il suo blocco.
    var minutes: Int?

    var isEvent: Bool { start != nil || repeats != nil || until != nil || monthly }

    private static let weekdays: [String: Int] = [ // valore = `Calendar.weekday` (1 = domenica)
        "domenica": 1, "dom": 1, "lunedì": 2, "lunedi": 2, "lun": 2, "martedì": 3, "martedi": 3, "mar": 3,
        "mercoledì": 4, "mercoledi": 4, "mer": 4, "giovedì": 5, "giovedi": 5, "gio": 5,
        "venerdì": 6, "venerdi": 6, "ven": 6, "sabato": 7, "sab": 7,
        "domeniche": 1, "sabati": 7, // «tutte le domeniche», «tutti i sabati»
    ]

    private static let months: [String: Int] = [
        "gennaio": 1, "gen": 1, "febbraio": 2, "feb": 2, "marzo": 3, "mar": 3, "aprile": 4, "apr": 4, "maggio": 5, "mag": 5,
        "giugno": 6, "giu": 6, "luglio": 7, "lug": 7, "agosto": 8, "ago": 8, "settembre": 9, "set": 9,
        "ottobre": 10, "ott": 10, "novembre": 11, "nov": 11, "dicembre": 12, "dic": 12,
    ]

    /// `base` = giorno usato quando la frase non ne dice uno; `now` per «oggi», «domani» e i giorni della settimana.
    static func parse(_ text: String, base: Date, now: Date = .now, cal: Calendar = Logic.calendar) -> QuickAdd? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let today = cal.startOfDay(for: now)
        var day: Date?
        var start: Int?, end: Int?, duration: Int?
        var used = Set<Int>()
        var hourAllowed = Set<Int>() // posizioni dove un numero nudo vale come ora (subito dopo una data)
        var weekdayFound = false
        var weekdaysSeen: [(wd: Int, at: Int)] = [] // «lun mer ven 18»: più giorni = routine
        var repeats: [Int]?
        var weeklySameDay = false
        var someday = false
        var partStart: Int? // «mattina», «sera»…: vale solo se non c'è un orario vero
        var category: String?
        var dayUsed = Set<Int>() // parole del giorno: le uniche tolte dal testo di una nota
        let note = words.first.map { ["nota", "nota:"].contains($0.lowercased()) } ?? false
        let goal = words.first.map { ["obiettivo", "obiettivo:"].contains($0.lowercased()) } ?? false

        func lower(_ i: Int) -> String {
            // la tastiera di iOS mette l'apostrofo tipografico: «un’ora»
            words[i].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",;")).replacingOccurrences(of: "’", with: "'")
        }

        /// «15 gennaio», «il 3 mar», «20 dicembre 2027» → data e ultima parola usata.
        func dayWithMonth(_ i: Int) -> (date: Date, last: Int)? {
            let k = lower(i) == "il" ? i + 1 : i
            guard k + 1 < words.count, let n = Int(lower(k)), let m = months[lower(k + 1)] else { return nil }
            var s = "\(n)/\(m)", last = k + 1
            if last + 1 < words.count, let y = Int(lower(last + 1)), (2000...2100).contains(y) {
                s += "/\(y)"
                last += 1
            }
            return date(s, today: today, cal: cal).map { ($0, last) }
        }

        /// «dal 20 al 27», «dal 20 dicembre al 3 gennaio», «dal 23/12 al 2/1» → primo e ultimo giorno.
        func dayRange(_ i: Int) -> (from: Date, to: Date, last: Int)? {
            guard lower(i) == "dal" else { return nil }
            /// Un estremo: «20», «20 dicembre», «20/12»; testo per `date`, mese se c'è, ultima parola.
            func end(_ j: Int) -> (text: String, month: Int?, last: Int)? {
                guard j < words.count else { return nil }
                if j + 1 < words.count, let n = Int(lower(j)), let m = months[lower(j + 1)] { return ("\(n)/\(m)", m, j + 1) }
                if lower(j).contains("/") { return (lower(j), Int(lower(j).split(separator: "/").dropFirst().first ?? ""), j) }
                if let n = Int(lower(j)), (1...31).contains(n) { return ("\(n)", nil, j) }
                return nil
            }
            guard let a = end(i + 1), a.last + 1 < words.count, lower(a.last + 1) == "al", let b = end(a.last + 2) else { return nil }
            var fromText = a.text
            // «dal 20 al 27 dicembre»: il primo prende il mese del secondo («dal 28 al 3 gennaio»: quello prima)
            if a.month == nil, let m = b.month, let n1 = Int(a.text), let n2 = Int(b.text.split(separator: "/").first ?? "") {
                fromText = "\(n1)/\(n1 > n2 ? (m + 10) % 12 + 1 : m)"
            }
            guard let from = date(fromText, today: today, cal: cal, bareDay: true),
                  let to = date(b.text, today: from, cal: cal, bareDay: true), to >= from else { return nil }
            return (from, to, b.last)
        }

        /// «e mezza», «e un quarto», «e tre quarti», «e 20», «meno un quarto» dopo un'ora nuda → minuti e ultima parola.
        func fraction(_ j: Int) -> (minutes: Int, last: Int)? {
            guard j + 1 < words.count, ["e", "meno"].contains(lower(j)) else { return nil }
            let sign = lower(j) == "e" ? 1 : -1
            let a = lower(j + 1), b = j + 2 < words.count ? lower(j + 2) : ""
            if ["mezza", "mezzo"].contains(a) { return (sign * 30, j + 1) }
            if a == "un", b == "quarto" { return (sign * 15, j + 2) }
            if a == "tre", b == "quarti" { return (sign * 45, j + 2) }
            // solo multipli di 5: «alle 9 e 2 caffè» non è un orario
            if let n = Int(a), (5...55).contains(n), n % 5 == 0 { return (sign * n, j + 1) }
            return nil
        }
        /// Orario dalla parola `j` (più «e mezza» & co. se è un'ora nuda) → inizio, fine?, ultima parola.
        func clockAt(_ j: Int) -> (start: Int, end: Int?, last: Int)? {
            guard j < words.count, let t = time(lower(j)) else { return nil }
            let bare = t.1 == nil && !lower(j).contains(":") && !lower(j).contains(".")
            if bare, let x = fraction(j + 1), (0..<1440).contains(t.0 + x.minutes) { return (t.0 + x.minutes, nil, x.last) }
            return (t.0, t.1, j)
        }

        var until: Date?
        var monthly = false
        var i = note || goal ? 1 : 0
        while i < words.count {
            let w = lower(i)
            if w.hasPrefix("#"), w.count > 1 {
                category = String(w.dropFirst())
                used.insert(i)
            } else if let n = ["oggi": 0, "domani": 1, "dopodomani": 2][w] {
                day = cal.date(byAdding: .day, value: n, to: today)
                used.insert(i); hourAllowed.insert(i + 1); dayUsed.insert(i)
            } else if let h = ["stamattina": 9, "stasera": 20][w] {
                day = today
                partStart = h * 60
                used.insert(i); hourAllowed.insert(i + 1); dayUsed.insert(i)
            } else if let h = ["mattina": 9, "pomeriggio": 15, "sera": 20, "mezzogiorno": 12][w] {
                partStart = h * 60
                used.insert(i)
                // «di sera», «la mattina», «a mezzogiorno», «del pomeriggio»
                if i > 0, !used.contains(i - 1), ["di", "la", "a", "in", "del", "della", "nel", "nella", "il"].contains(lower(i - 1)) {
                    used.insert(i - 1)
                }
            } else if ["tra", "fra"].contains(w), i + 2 < words.count, let n = count(lower(i + 1)),
                      let unit = ["giorno": 1, "giorni": 1, "settimana": 7, "settimane": 7][lower(i + 2)] {
                day = cal.date(byAdding: .day, value: n * unit, to: today)
                used.formUnion(i...i + 2); hourAllowed.insert(i + 3); dayUsed.formUnion(i...i + 2)
                i += 2
            } else if i + 1 < words.count, (w, lower(i + 1)) == ("prossima", "settimana") || (w, lower(i + 1)) == ("settimana", "prossima") {
                // lunedì della settimana dopo
                day = cal.date(byAdding: .weekOfYear, value: 1, to: Logic.weekStart(today, cal: cal))
                used.formUnion([i, i + 1]); hourAllowed.insert(i + 2); dayUsed.formUnion([i, i + 1])
                if i > 0, lower(i - 1) == "la" { used.insert(i - 1); dayUsed.insert(i - 1) }
                i += 1
            } else if (w == "prima" && i + 2 < words.count && lower(i + 1) == "o" && lower(i + 2) == "poi")
                        || (w == "senza" && i + 1 < words.count && lower(i + 1) == "data") {
                someday = true
                let n = w == "prima" ? 3 : 2
                used.formUnion(i..<i + n)
                i += n - 1
            } else if (w == "tutti" && i + 2 < words.count && lower(i + 1) == "i" && lower(i + 2) == "giorni")
                        || (w == "ogni" && i + 1 < words.count && lower(i + 1) == "giorno") {
                var last = w == "tutti" ? i + 2 : i + 1
                repeats = []
                // «ogni giorno feriale», «tutti i giorni lavorativi»: dal lunedì al venerdì
                if last + 1 < words.count, ["feriale", "feriali", "lavorativo", "lavorativi"].contains(lower(last + 1)) {
                    repeats = [2, 3, 4, 5, 6]
                    last += 1
                }
                used.formUnion(i...last); hourAllowed.insert(last + 1)
                i = last
            } else if w == "ogni", i + 1 < words.count, ["settimana", "weekend"].contains(lower(i + 1)) {
                if lower(i + 1) == "weekend" { repeats = [7, 1] } else { weeklySameDay = true }
                used.formUnion([i, i + 1]); hourAllowed.insert(i + 2)
                i += 1
            } else if w == "ogni", i + 1 < words.count, lower(i + 1) == "mese" {
                monthly = true
                used.formUnion([i, i + 1]); hourAllowed.insert(i + 2)
                i += 1
            } else if (w == "ogni" && i + 1 < words.count && weekdays[lower(i + 1)] != nil)
                        || (["tutti", "tutte"].contains(w) && i + 2 < words.count && ["i", "le"].contains(lower(i + 1))
                            && weekdays[lower(i + 2)] != nil) {
                // «ogni lun e gio», «ogni lunedì, mercoledì», «tutti i lunedì», «tutte le domeniche»
                var days: [Int] = [], j = w == "ogni" ? i + 1 : i + 2
                while j < words.count {
                    if let wd = weekdays[lower(j)] {
                        if !days.contains(wd) { days.append(wd) }
                    } else if !(lower(j) == "e" && j + 1 < words.count && weekdays[lower(j + 1)] != nil) {
                        break
                    }
                    j += 1
                }
                repeats = days
                used.formUnion(i..<j); hourAllowed.insert(j)
                i = j - 1
            } else if let r = dayRange(i) {
                day = r.from
                until = r.to
                used.formUnion(i...r.last); dayUsed.formUnion(i...r.last)
                i = r.last
            } else if let dm = dayWithMonth(i) {
                day = dm.date
                used.formUnion(i...dm.last); dayUsed.formUnion(i...dm.last); hourAllowed.insert(dm.last + 1)
                i = dm.last
            } else if let wd = weekdays[w] {
                let ahead = (wd - cal.component(.weekday, from: today) + 7) % 7
                day = cal.date(byAdding: .day, value: ahead, to: today)
                used.insert(i); hourAllowed.insert(i + 1); weekdayFound = true; dayUsed.insert(i)
                if !weekdaysSeen.contains(where: { $0.wd == wd }) { weekdaysSeen.append((wd, i)) }
                // «venerdì 17 alle 18:30»: il numero dopo il giorno è la data, se dopo c'è un orario
                if i + 2 < words.count, let n = Int(lower(i + 1)), (1...31).contains(n),
                   ["alle", "ore", "dalle", "h"].contains(lower(i + 2)) || lower(i + 2).contains(":") || lower(i + 2).contains("."),
                   let d = date(String(n), today: today, cal: cal, bareDay: true) {
                    day = d
                    used.insert(i + 1); dayUsed.insert(i + 1); hourAllowed.insert(i + 2)
                    i += 1
                }
                // «mercoledì prossimo 11»: l'ora può venire dopo «prossimo»
                if i + 1 < words.count, ["prossimo", "prossima"].contains(lower(i + 1)) { hourAllowed.insert(i + 2) }
            } else if let d = date(w, today: today, cal: cal) {
                day = d
                used.insert(i); hourAllowed.insert(i + 1); dayUsed.insert(i)
            } else if w == "il", i + 1 < words.count, let d = date(lower(i + 1), today: today, cal: cal, bareDay: true) {
                day = d
                used.formUnion([i, i + 1]); hourAllowed.insert(i + 2); dayUsed.formUnion([i, i + 1])
                i += 1
            } else if let m = ["un'ora": 60, "mezz'ora": 30, "mezzora": 30][w] {
                duration = m
                used.insert(i)
                if i > 0, !used.contains(i - 1), lower(i - 1) == "per" { used.insert(i - 1) }
            } else if i + 1 < words.count, let n = count(w),
                      let unit = ["ora": 60, "ore": 60, "minuto": 1, "minuti": 1, "min": 1][lower(i + 1)],
                      !(unit == 60 && i + 2 < words.count && (lower(i + 2).contains(":") || lower(i + 2).contains("."))) {
                // «2 ore», «per 30 minuti»
                duration = n * unit
                used.formUnion([i, i + 1])
                if i > 0, !used.contains(i - 1), lower(i - 1) == "per" { used.insert(i - 1) }
                i += 1
            } else if ["alle", "ore", "dalle", "h"].contains(w), let t = clockAt(i + 1) {
                if w == "alle", start != nil { end = t.start } else { (start, end) = (t.start, t.end ?? end) }
                used.formUnion(i...t.last)
                i = t.last
            } else if let t = clockAt(i), w.contains(":") || w.contains(".") || t.end != nil || hourAllowed.contains(i) {
                (start, end) = (t.start, t.end)
                used.formUnion(i...t.last)
                i = t.last
            } else if let m = minutes(w) {
                duration = m
                used.insert(i)
                if i > 0, !used.contains(i - 1), lower(i - 1) == "per" { used.insert(i - 1) } // «per 1h30»
            }
            i += 1
        }
        // «pomeriggio alle 3», «stasera alle 9»: le ore del mattino vanno al pomeriggio
        if let p = partStart, p >= 15 * 60, let st = start, st < 12 * 60 {
            start = st + 12 * 60
            if let e = end, e < 12 * 60 { end = e + 12 * 60 }
        }
        if weekdayFound {
            // «lunedì prossimo»: il giorno è già quello dopo oggi o oggi stesso
            for j in words.indices where ["prossimo", "prossima"].contains(lower(j)) { used.insert(j); dayUsed.insert(j) }
        }
        if note || goal {
            let text = words.indices.filter { $0 > 0 && !dayUsed.contains($0) }.map { words[$0] }.joined(separator: " ")
            return text.isEmpty ? nil : QuickAdd(title: text, day: day ?? cal.startOfDay(for: base), note: note, goal: goal)
        }

        if repeats == nil, weekdaysSeen.count >= 2 {
            var days = weekdaysSeen.map(\.wd)
            // «da lunedì a venerdì»: anche i giorni in mezzo
            if days.count == 2, let a = weekdaysSeen.first?.at, let b = weekdaysSeen.last?.at, a > 0, b > 0,
               ["da", "dal"].contains(lower(a - 1)), ["a", "al"].contains(lower(b - 1)) {
                let from = (days[0] + 5) % 7, to = (days[1] + 5) % 7 // 0 = lunedì
                days = (0...((to - from + 7) % 7)).map { ((from + $0) % 7 + 1) % 7 + 1 }
                used.formUnion([a - 1, b - 1])
            }
            repeats = days
            day = nil // la prima volta la sceglie la riga sotto: il più vicino
        }
        let title = words.indices.filter { !used.contains($0) }.map { words[$0] }.joined(separator: " ")
        guard !title.isEmpty else { return nil }
        if day == nil, let days = repeats, !days.isEmpty {
            // prima volta: il più vicino dei giorni scelti, oggi compreso
            let wd = cal.component(.weekday, from: today)
            day = cal.date(byAdding: .day, value: days.map { ($0 - wd + 7) % 7 }.min()!, to: today)
        }
        let d = day ?? cal.startOfDay(for: base)
        if let until, repeats == nil, !weeklySameDay {
            return QuickAdd(title: title, day: d, category: category, until: until) // più giorni: tutto il giorno, l'ora non conta
        }
        if monthly { repeats = nil; weeklySameDay = false }
        if weeklySameDay && repeats == nil { repeats = [cal.component(.weekday, from: d)] }
        guard let start = start ?? partStart, let s = cal.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: d) else {
            return QuickAdd(title: title, day: d, repeats: repeats, someday: someday && day == nil && repeats == nil && !monthly,
                            category: category, monthly: monthly, minutes: duration)
        }
        var e = s.addingTimeInterval(Double(duration ?? 60) * 60)
        if let end, let x = cal.date(bySettingHour: end / 60, minute: end % 60, second: 0, of: d) {
            e = x > s ? x : cal.date(byAdding: .day, value: 1, to: x) ?? x // «22-1»: finisce il giorno dopo
        }
        return QuickAdd(title: title, day: d, start: s, end: e, repeats: repeats, category: category, monthly: monthly,
                        defaultLength: duration == nil && end == nil)
    }

    /// «3», «una», «due»… → numero (per «tra 3 giorni», «fra una settimana»).
    private static func count(_ w: String) -> Int? {
        Int(w).flatMap { (1...365).contains($0) ? $0 : nil }
            ?? ["un": 1, "uno": 1, "una": 1, "due": 2, "tre": 3, "quattro": 4, "cinque": 5, "sei": 6, "sette": 7, "dieci": 10][w]
    }

    /// «15», «15:30», «15.30», «9-11», «15:30-17» → minuti del giorno (inizio, fine?).
    private static func time(_ w: String) -> (Int, Int?)? {
        let parts = w.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let a = clock(String(parts[0])) else { return nil }
        if parts.count == 2 {
            guard let b = clock(String(parts[1])) else { return nil }
            return (a, b)
        }
        return (a, nil)
    }

    private static func clock(_ s: String) -> Int? {
        let hm = s.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "." })
        guard (1...2).contains(hm.count), let h = Int(hm[0]), (0...23).contains(h), hm[0].count <= 2 else { return nil }
        guard hm.count == 2 else { return h * 60 }
        guard hm[1].count == 2, let m = Int(hm[1]), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    /// «1h», «30m», «45min», «1h30» → minuti.
    private static func minutes(_ w: String) -> Int? {
        if let r = w.range(of: "h") {
            guard let h = Int(w[..<r.lowerBound]), h > 0 || !w[r.upperBound...].isEmpty else { return nil }
            let rest = w[r.upperBound...]
            if rest.isEmpty { return h * 60 }
            guard let m = Int(rest), (0...59).contains(m) else { return nil }
            return h * 60 + m
        }
        for suffix in ["min", "m"] where w.hasSuffix(suffix) {
            if let m = Int(w.dropLast(suffix.count)), m > 0 { return m }
        }
        return nil
    }

    /// «20/12», «20/12/2027», e con `bareDay` anche «20» (dopo «il»): la prossima data con quel giorno.
    private static func date(_ w: String, today: Date, cal: Calendar, bareDay: Bool = false) -> Date? {
        let p = w.split(separator: "/").map { Int($0) }
        guard !p.contains(nil), let d = p.first ?? nil, (1...31).contains(d) else { return nil }
        var c = cal.dateComponents([.year, .month], from: today)
        c.day = d
        switch p.count {
        case 1:
            guard bareDay else { return nil }
            for _ in 0..<12 { // il 31 salta i mesi che non ce l'hanno
                if let x = valid(c, cal), x >= today { return x }
                c.month! += 1
            }
            return nil
        case 2, 3:
            guard let m = p[1], (1...12).contains(m) else { return nil }
            c.month = m
            if p.count == 3, var y = p[2] {
                if y < 100 { y += 2000 }
                c.year = y
                return valid(c, cal)
            }
            guard let x = valid(c, cal) else { return nil }
            if x >= today { return x }
            c.year! += 1
            return valid(c, cal)
        default:
            return nil
        }
    }

    /// Data solo se esiste davvero (niente 31/02 che slitta a marzo).
    private static func valid(_ c: DateComponents, _ cal: Calendar) -> Date? {
        guard let x = cal.date(from: c), cal.component(.day, from: x) == c.day,
              cal.component(.month, from: x) == ((c.month! - 1) % 12 + 12) % 12 + 1 else { return nil }
        return x
    }
}
