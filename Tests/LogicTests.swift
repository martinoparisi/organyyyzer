import SwiftData
import XCTest
@testable import organyyyzer

final class LogicTests: XCTestCase {
    /// Fuso fisso: i test non dipendono da dove gira il Mac.
    let cal: Calendar = {
        var c = Logic.calendar
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))!
    }

    func testWeek() {
        // sabato 12/12/2026 → lunedì 7
        XCTAssertEqual(Logic.weekStart(d(2026, 12, 12, 15), cal: cal), d(2026, 12, 7))
        XCTAssertEqual(Logic.weekStart(d(2026, 12, 7), cal: cal), d(2026, 12, 7))
        XCTAssertEqual(Logic.weekStart(d(2026, 12, 13, 23, 59), cal: cal), d(2026, 12, 7))
        // settimana del cambio all'ora legale (29/3/2026): 167 ore
        let w = Logic.week(d(2026, 3, 27), cal: cal)
        XCTAssertEqual(w.start, d(2026, 3, 23))
        XCTAssertEqual(w.end, d(2026, 3, 30))
        XCTAssertEqual(w.duration, 167 * 3600)
        XCTAssertEqual(Logic.days(of: d(2026, 3, 23), cal: cal).last, d(2026, 3, 29))
    }

    func testCarry() {
        let now = d(2026, 12, 12, 8)
        XCTAssertTrue(Logic.needsCarry(day: d(2026, 12, 11, 23), done: false, today: now, cal: cal))
        XCTAssertFalse(Logic.needsCarry(day: d(2026, 12, 11), done: true, today: now, cal: cal))
        XCTAssertFalse(Logic.needsCarry(day: d(2026, 12, 12), done: false, today: now, cal: cal))
        XCTAssertFalse(Logic.needsCarry(day: d(2026, 12, 13), done: false, today: now, cal: cal))
        XCTAssertFalse(Logic.needsCarry(day: nil, done: false, today: now, cal: cal))
    }

    func testMinutesByCategory() {
        let week = Logic.week(d(2026, 12, 9), cal: cal)
        let spans = [
            Logic.Span(key: "lavoro", start: d(2026, 12, 7, 9), end: d(2026, 12, 7, 13)),
            Logic.Span(key: "lavoro", start: d(2026, 12, 8, 14), end: d(2026, 12, 8, 14, 30)),
            Logic.Span(key: "sport", start: d(2026, 12, 6, 23), end: d(2026, 12, 7, 1)), // a cavallo: conta 1 h
            Logic.Span(key: "sport", start: d(2026, 12, 13, 23), end: d(2026, 12, 14, 2)), // a cavallo: conta 1 h
            Logic.Span(key: "fuori", start: d(2026, 12, 1, 9), end: d(2026, 12, 1, 10)),
        ]
        XCTAssertEqual(Logic.minutesByCategory(spans, in: week), ["lavoro": 270, "sport": 120])
    }

    /// Gli esempi di «Cosa capisce la barra» fanno davvero quello che dicono.
    func testHelpExamples() {
        let now = d(2026, 12, 12, 10)
        func p(_ s: String) -> QuickAdd { QuickAdd.parse(s, base: now, now: now, cal: cal)! }
        for s in ["dentista giovedì 15:30", "riunione domani dalle 9 alle 11", "call lunedì 10 per 30 minuti",
                  "aperitivo venerdì sera", "cena il 20 alle 21", "corsa domani 7 #sport", "esame 15 gennaio alle 9"] {
            XCTAssertTrue(p(s).isEvent && p(s).repeats == nil && p(s).start != nil)
        }
        XCTAssertEqual(p("call lunedì 10 per 30 minuti").end, d(2026, 12, 14, 10, 30))
        XCTAssertEqual(p("cena il 20 alle 21").start, d(2026, 12, 20, 21))
        XCTAssertEqual(p("corsa domani 7 #sport").category, "sport")
        XCTAssertEqual(p("ferie dal 20 al 27 dicembre").until, d(2026, 12, 27))
        XCTAssertTrue(p("ferie dal 20 al 27 dicembre").isEvent)
        XCTAssertEqual(p("palestra ogni lun e gio 18").repeats, [2, 5])
        XCTAssertEqual(p("lavoro da lunedì a venerdì alle 9").repeats, [2, 3, 4, 5, 6])
        XCTAssertTrue(p("affitto ogni mese il 5").monthly)
        XCTAssertEqual(p("corsa domani alle 7 e mezza").title, "corsa")
        XCTAssertEqual(p("vitamine tutti i giorni 8").repeats, [])
        XCTAssertEqual(p("vitamine tutti i giorni 8").start, d(2026, 12, 12, 8))
        XCTAssertEqual(p("pulizie ogni settimana sabato 10").repeats, [7])
        XCTAssertEqual(p("pulizie ogni settimana sabato 10").title, "pulizie")
        for s in ["latte domani", "chiamare banca tra 3 giorni", "report la prossima settimana", "leggere Dune prima o poi"] {
            XCTAssertFalse(p(s).isEvent || p(s).note || p(s).goal)
        }
        XCTAssertTrue(p("leggere Dune prima o poi").someday)
        XCTAssertTrue(p("nota domani portare la tessera").note)
        XCTAssertTrue(p("obiettivo correre 3 volte").goal)
    }

    func testMinute() {
        let day = d(2026, 12, 12)
        XCTAssertEqual(Logic.minute(d(2026, 12, 12, 15, 30), of: day, cal: cal), 930)
        XCTAssertEqual(Logic.minute(d(2026, 12, 11, 23), of: day, cal: cal), 0)
        XCTAssertEqual(Logic.minute(d(2026, 12, 13, 1), of: day, cal: cal), 1439)
        XCTAssertEqual(Logic.minute(d(2026, 12, 13, 1), of: day, isEnd: true, cal: cal), 1440)
        XCTAssertEqual(Logic.minute(d(2027, 3, 28, 4), of: d(2027, 3, 28), cal: cal), 240) // cambio d'ora: l'orologio, non i minuti passati
    }

    func testDayOf() {
        // tutto il giorno dal 20 al 27 (EventKit: fine alle 23:59:59 dell'ultimo giorno)
        let s = d(2026, 12, 20), e = d(2026, 12, 27, 23, 59).addingTimeInterval(59)
        XCTAssertEqual(Logic.dayOf(start: s, end: e, day: d(2026, 12, 20), cal: cal).map { [$0.n, $0.of] }, [1, 8])
        XCTAssertEqual(Logic.dayOf(start: s, end: e, day: d(2026, 12, 27), cal: cal).map { [$0.n, $0.of] }, [8, 8])
        XCTAssertNil(Logic.dayOf(start: s, end: e, day: d(2026, 12, 28), cal: cal))
        // un giorno solo, o fino a mezzanotte: niente
        XCTAssertNil(Logic.dayOf(start: s, end: d(2026, 12, 21), day: s, cal: cal))
        XCTAssertNil(Logic.dayOf(start: d(2026, 12, 20, 9), end: d(2026, 12, 20, 10), day: s, cal: cal))
        // notte a cavallo: 2 giorni
        XCTAssertEqual(Logic.dayOf(start: d(2026, 12, 20, 22), end: d(2026, 12, 21, 2), day: d(2026, 12, 21), cal: cal).map { [$0.n, $0.of] }, [2, 2])
    }

    func testRepeatText() {
        // `repeatText` e `overlaps` usano il fuso del telefono: qui anche le date
        func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0) -> Date {
            Logic.calendar.date(from: DateComponents(year: y, month: m, day: day, hour: h))!
        }
        let t = WeekTemplate(name: "Lavoro", blocks: [])
        XCTAssertNil(t.repeatText(now: d(2026, 12, 12)))
        t.series = ["a"]
        t.repeatFrom = d(2026, 12, 14)
        XCTAssertEqual(t.series, ["a"])
        XCTAssertEqual(t.repeatText(now: d(2026, 12, 12)), "Ogni settimana dal 14 dic, senza fine")
        t.repeatUntil = d(2027, 1, 31)
        XCTAssertEqual(t.repeatText(now: d(2026, 12, 12)), "Ogni settimana dal 14 dic al 31 gen")
        XCTAssertNotNil(t.repeatText(now: d(2027, 1, 31, 20))) // l'ultimo giorno vale ancora
        XCTAssertNil(t.repeatText(now: d(2027, 2, 1))) // finita
        XCTAssertTrue(t.overlaps(from: d(2027, 1, 25), until: nil))
        XCTAssertTrue(t.overlaps(from: d(2026, 12, 7), until: d(2026, 12, 14)))
        XCTAssertFalse(t.overlaps(from: d(2027, 2, 1), until: nil)) // dopo la fine: la successiva non la ferma
        XCTAssertFalse(t.overlaps(from: d(2026, 11, 2), until: d(2026, 12, 13))) // finisce prima che cominci
    }

    func testGaps() {
        func g(_ s: [(start: Int, end: Int)], _ from: Int = 480, _ to: Int = 1320) -> [[Int]] {
            Logic.gaps(s, from: from, to: to, minimum: 60).map { [$0.start, $0.end] }
        }
        XCTAssertEqual(g([]), [[480, 1320]])
        XCTAssertEqual(g([(start: 540, end: 600)]), [[480, 540], [600, 1320]]) // 9–10
        XCTAssertEqual(g([(start: 500, end: 560)]), [[560, 1320]]) // 20 min prima: troppo poco
        XCTAssertEqual(g([(start: 600, end: 720), (start: 660, end: 690), (start: 750, end: 800)]), [[480, 600], [800, 1320]]) // uniti
        XCTAssertEqual(g([(start: 0, end: 1440)]), [])
        XCTAssertEqual(g([(start: 1300, end: 1400)]), [[480, 1300]]) // finisce dopo la fascia
        XCTAssertEqual(g([(start: 400, end: 500), (start: 1400, end: 1430)]), [[500, 1320]]) // prima e dopo la fascia
        XCTAssertEqual(g([], 900, 840), []) // fascia vuota (adesso dopo la fine)
    }

    func testHourRange() {
        XCTAssertEqual(Logic.hourRange([], dayStart: 8, dayEnd: 22), 7..<23)
        XCTAssertEqual(Logic.hourRange([(start: 390, end: 420)], dayStart: 8, dayEnd: 22), 5..<23) // 6:30
        XCTAssertEqual(Logic.hourRange([(start: 1200, end: 1410)], dayStart: 8, dayEnd: 22), 7..<24) // fino alle 23:30
        XCTAssertEqual(Logic.hourRange([(start: 1380, end: 1440)], dayStart: 8, dayEnd: 22), 7..<24) // fino a mezzanotte
        XCTAssertEqual(Logic.hourRange([], dayStart: 8, dayEnd: 22, now: 125), 1..<23) // alle 2 di notte si vede adesso
        XCTAssertEqual(Logic.hourRange([(start: 0, end: 1440)], dayStart: 8, dayEnd: 24), 0..<24)
        XCTAssertEqual(Logic.hourRange([], dayStart: 0, dayEnd: 24), 0..<24)
    }

    func testBusyMinutes() {
        let day = DateInterval(start: d(2026, 12, 12), end: d(2026, 12, 13))
        let spans = [(d(2026, 12, 12, 9), d(2026, 12, 12, 17)), // lavoro
                     (d(2026, 12, 12, 10), d(2026, 12, 12, 11)), // riunione dentro il lavoro
                     (d(2026, 12, 12, 16), d(2026, 12, 12, 18)), // a cavallo della fine
                     (d(2026, 12, 11, 23), d(2026, 12, 12, 1)), // dal giorno prima
                     (d(2026, 12, 12, 20), d(2026, 12, 12, 20))] // durata zero
            .map { (start: $0.0, end: $0.1) }
        XCTAssertEqual(Logic.busyMinutes(spans, in: day), 60 + 9 * 60)
        XCTAssertEqual(Logic.busyMinutes([], in: day), 0)
        let window = DateInterval(start: d(2026, 12, 12, 8), end: d(2026, 12, 12, 22))
        XCTAssertEqual(Logic.busyMinutes(spans, in: window), 9 * 60)
    }

    func testSlotAndColumns() {
        XCTAssertEqual(Logic.slot(y: 0, hourHeight: 60), 0)
        XCTAssertEqual(Logic.slot(y: 9 * 60 + 14, hourHeight: 60), 540)
        XCTAssertEqual(Logic.slot(y: 9 * 60 + 16, hourHeight: 60), 555)
        XCTAssertEqual(Logic.slot(y: -5, hourHeight: 60), 0)
        XCTAssertEqual(Logic.slot(y: 99_999, hourHeight: 60), 1425)

        let c = Logic.columns([(540, 600), (570, 630), (600, 660), (720, 780), (720, 720)])
        XCTAssertEqual(c.map(\.col), [0, 1, 0, 1, 0])
        XCTAssertEqual(c.map(\.of), [2, 2, 2, 2, 2])
        XCTAssertEqual(Logic.columns([(0, 60)]).map(\.of), [1])
    }

    func testFreeSlot() {
        let busy = [(start: d(2026, 12, 12, 9), end: d(2026, 12, 12, 10)),
                    (start: d(2026, 12, 12, 10, 30), end: d(2026, 12, 12, 12, 10)),
                    (start: d(2026, 12, 12, 11), end: d(2026, 12, 12, 11, 30))]
        let until = d(2026, 12, 12, 22)
        // 8:50 → 10 minuti prima delle 9 non bastano per un'ora: dopo il primo blocco
        XCTAssertEqual(Logic.freeSlot(busy: busy, from: d(2026, 12, 12, 8, 50), until: until, minutes: 60), d(2026, 12, 12, 12, 15))
        XCTAssertEqual(Logic.freeSlot(busy: busy, from: d(2026, 12, 12, 8, 50), until: until, minutes: 10), d(2026, 12, 12, 10))
        XCTAssertEqual(Logic.freeSlot(busy: busy, from: d(2026, 12, 12, 7, 1), until: until, minutes: 60), d(2026, 12, 12, 7, 15))
        XCTAssertEqual(Logic.freeSlot(busy: busy, from: d(2026, 12, 12, 9, 10), until: until, minutes: 30), d(2026, 12, 12, 10))
        XCTAssertNil(Logic.freeSlot(busy: busy, from: d(2026, 12, 12, 21, 30), until: until, minutes: 60))
        XCTAssertEqual(Logic.freeSlot(busy: [], from: d(2026, 12, 12, 21), until: until, minutes: 60), d(2026, 12, 12, 21))
    }

    func testCopyOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appending(path: "old.store").path(percentEncoded: false)
        let new = dir.appending(path: "new.store").path(percentEncoded: false)
        Store.copyOnce(from: old, to: new) // niente da copiare
        XCTAssertFalse(FileManager.default.fileExists(atPath: new))
        for s in ["", "-wal"] { try Data("v1\(s)".utf8).write(to: URL(filePath: old + s)) }
        Store.copyOnce(from: old, to: new)
        XCTAssertEqual(try Data(contentsOf: URL(filePath: new)), Data("v1".utf8))
        XCTAssertEqual(try Data(contentsOf: URL(filePath: new + "-wal")), Data("v1-wal".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: new + "-shm"))
        try Data("v2".utf8).write(to: URL(filePath: old))
        Store.copyOnce(from: old, to: new) // la destinazione c'è già: non si tocca
        XCTAssertEqual(try Data(contentsOf: URL(filePath: new)), Data("v1".utf8))
    }

    /// Scrivere in fretta (un set a ogni tasto) non deve creare due note per la stessa settimana o giornata.
    @MainActor func testNotesOnce() throws {
        let c = ModelContext(try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        c.autosaveEnabled = false
        let w = d(2026, 12, 7)
        c.weekNote(w).review = "a"
        c.weekNote(w).review = "ab"
        c.dayNote(w).text = "x"
        c.dayNote(w).text = "xy"
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<WeekNote>()), 1)
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<DayNote>()), 1)
        XCTAssertEqual(c.weekNote(w).review, "ab")
    }

    @MainActor func testSnapshotRoundTrip() throws {
        func memory() throws -> ModelContext {
            ModelContext(try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        }
        let a = try memory()
        let t = Todo(title: "latte", day: d(2026, 12, 12, 15))
        t.toggle()
        t.carried = 2
        t.eventID = "ev1"
        a.insert(t)
        a.insert(Todo(title: "prima o poi", day: nil))
        let w = WeekNote(weekStart: d(2026, 12, 7))
        w.goals = [Goal(text: "correre", done: true), Goal(text: "leggere")]
        w.review = "bene"
        w.rating = 4
        a.insert(w)
        let n = DayNote(day: d(2026, 12, 12))
        n.text = "nota"
        a.insert(n)
        a.insert(WeekTemplate(name: "lavoro", blocks: [Block(weekday: 1, startMinutes: 540, minutes: 480, title: "ufficio", calendarID: "c")]))
        try a.save()

        let snap = try Snapshot(a)
        XCTAssertFalse(snap.isEmpty)
        let json = try Snapshot.encoder.encode(snap)
        let back = try Snapshot.decoder.decode(Snapshot.self, from: json)
        XCTAssertEqual(back, snap)

        let b = try memory()
        b.insert(Todo(title: "da buttare", day: nil)) // il ripristino sostituisce tutto
        try b.save()
        try back.restore(into: b)
        var restored = try Snapshot(b)
        restored.exportedAt = snap.exportedAt
        XCTAssertEqual(restored, snap)
        XCTAssertTrue(try Snapshot(memory()).isEmpty)
    }

    func testTemplate() {
        let ws = d(2026, 3, 23) // settimana del cambio d'ora
        let b = Logic.blockDates(weekStart: ws, weekday: 7, startMinutes: 18 * 60 + 30, minutes: 90, cal: cal)!
        XCTAssertEqual(b.start, d(2026, 3, 29, 18, 30))
        XCTAssertEqual(b.end, d(2026, 3, 29, 20))
        let back = Logic.block(start: b.start, end: b.end, weekStart: ws, cal: cal)!
        XCTAssertEqual(back.weekday, 7)
        XCTAssertEqual(back.startMinutes, 1110)
        XCTAssertEqual(back.minutes, 90)
        XCTAssertNil(Logic.block(start: d(2026, 3, 30, 9), end: d(2026, 3, 30, 10), weekStart: ws, cal: cal))
    }

    func testQuickAdd() {
        let now = d(2026, 12, 12, 10) // sabato
        func p(_ s: String, base: Date? = nil) -> QuickAdd? {
            QuickAdd.parse(s, base: base ?? now, now: now, cal: cal)
        }
        // durata non detta: l'app può usare quella dell'ultima volta
        XCTAssertEqual(p("palestra lun 18")?.defaultLength, true)
        XCTAssertEqual(p("palestra lun 18-20")?.defaultLength, false)
        XCTAssertEqual(p("palestra lun 18 per 2h")?.defaultLength, false)
        XCTAssertEqual(p("palestra lun dalle 18 alle 19")?.defaultLength, false)
        XCTAssertEqual(p("latte domani")?.defaultLength, false)
        // durata senza orario: to-do che sa quanto dura
        q0("studiare domani 2h", "studiare", 120)
        q0("leggere 30m", "leggere", 30)
        q0("studiare per 2 ore domani", "studiare", 120)
        q0("ripasso mezz'ora", "ripasso", 30)
        q0("latte domani", "latte", nil)
        func q0(_ s: String, _ title: String, _ m: Int?) {
            let q = p(s)
            XCTAssertEqual(q?.title, title)
            XCTAssertEqual(q?.isEvent, false)
            XCTAssertEqual(q?.minutes, m)
        }

        var q = p("dentista giovedì 15:30")!
        XCTAssertEqual(q.title, "dentista")
        XCTAssertEqual(q.start, d(2026, 12, 17, 15, 30))
        XCTAssertEqual(q.end, d(2026, 12, 17, 16, 30))

        q = p("latte domani")!
        XCTAssertEqual(q.title, "latte")
        XCTAssertFalse(q.isEvent)
        XCTAssertEqual(q.day, d(2026, 12, 13))

        q = p("Chiamare Luca")!
        XCTAssertEqual(q.title, "Chiamare Luca")
        XCTAssertEqual(q.day, d(2026, 12, 12))
        XCTAssertNil(p("Chiamare Luca", base: d(2026, 12, 20, 9))?.start)
        XCTAssertEqual(p("Chiamare Luca", base: d(2026, 12, 20, 9))?.day, d(2026, 12, 20))

        q = p("riunione domani dalle 9 alle 11")!
        XCTAssertEqual(q.title, "riunione")
        XCTAssertEqual(q.start, d(2026, 12, 13, 9))
        XCTAssertEqual(q.end, d(2026, 12, 13, 11))

        q = p("palestra lun 18-19:30")!
        XCTAssertEqual(q.start, d(2026, 12, 14, 18))
        XCTAssertEqual(q.end, d(2026, 12, 14, 19, 30))

        q = p("cena sabato alle 20 2h")! // sabato = oggi
        XCTAssertEqual(q.start, d(2026, 12, 12, 20))
        XCTAssertEqual(q.end, d(2026, 12, 12, 22))

        q = p("call alle 9.15 30m")!
        XCTAssertEqual(q.start, d(2026, 12, 12, 9, 15))
        XCTAssertEqual(q.end, d(2026, 12, 12, 9, 45))

        q = p("compleanno mamma il 3")! // il 3 di questo mese è passato → gennaio
        XCTAssertEqual(q.title, "compleanno mamma")
        XCTAssertEqual(q.day, d(2027, 1, 3))
        XCTAssertFalse(q.isEvent)

        q = p("volo 20/12 alle 7")!
        XCTAssertEqual(q.start, d(2026, 12, 20, 7))
        q = p("esame 10/2/27 9")!
        XCTAssertEqual(q.start, d(2027, 2, 10, 9))
        q = p("bollo il 5/11")! // passato → anno dopo
        XCTAssertEqual(q.day, d(2027, 11, 5))

        q = p("serata dom 22-1")!
        XCTAssertEqual(q.start, d(2026, 12, 13, 22))
        XCTAssertEqual(q.end, d(2026, 12, 14, 1))

        q = p("leggi 10 pagine")! // numero nudo non dopo una data: resta nel titolo
        XCTAssertEqual(q.title, "leggi 10 pagine")
        XCTAssertFalse(q.isEvent)

        q = p("dentista lunedì prossimo, alle 15")!
        XCTAssertEqual(q.title, "dentista")
        XCTAssertEqual(q.start, d(2026, 12, 14, 15))

        q = p("spesa martedi 1h30 alle 18")!
        XCTAssertEqual(q.start, d(2026, 12, 15, 18))
        XCTAssertEqual(q.end, d(2026, 12, 15, 19, 30))

        XCTAssertEqual(p("medico 31/2")?.title, "medico 31/2") // data che non esiste: resta nel testo
        XCTAssertEqual(p("orario 25:00")?.title, "orario 25:00")
        q = p("palestra ogni lunedì 18")!
        XCTAssertEqual(q.title, "palestra")
        XCTAssertEqual(q.start, d(2026, 12, 14, 18))
        XCTAssertEqual(q.repeats, [2])
        q = p("corsa ogni mar e gio alle 7")!
        XCTAssertEqual(q.title, "corsa")
        XCTAssertEqual(q.start, d(2026, 12, 15, 7))
        XCTAssertEqual(q.repeats, [3, 5])
        q = p("vitamine tutti i giorni alle 8")!
        XCTAssertEqual(q.title, "vitamine")
        XCTAssertEqual(q.start, d(2026, 12, 12, 8))
        XCTAssertEqual(q.repeats, [])
        q = p("pulizie ogni sabato")! // senza ora: evento di tutto il giorno che si ripete
        XCTAssertTrue(q.isEvent)
        XCTAssertNil(q.start)
        XCTAssertEqual(q.day, d(2026, 12, 12))
        XCTAssertEqual(q.repeats, [7])
        q = p("bollette ogni settimana", base: d(2026, 12, 16))!
        XCTAssertEqual(q.day, d(2026, 12, 16))
        XCTAssertEqual(q.repeats, [4])
        q = p("riunione ogni giorno 9-10")! // numero dopo «ogni giorno» = ora
        XCTAssertEqual(q.start, d(2026, 12, 12, 9))
        XCTAssertEqual(q.end, d(2026, 12, 12, 10))
        XCTAssertEqual(p("ognissanti")?.repeats, nil)
        XCTAssertNil(p("ogni lunedì 18"))
        q = p("leggere Dune prima o poi")!
        XCTAssertEqual(q.title, "leggere Dune")
        XCTAssertTrue(q.someday)
        XCTAssertFalse(q.isEvent)
        XCTAssertTrue(p("cambiare gomme senza data")!.someday)
        XCTAssertFalse(p("cambiare gomme senza data domani")!.someday) // una data vince
        XCTAssertFalse(p("prima la spesa")!.someday)
        q = p("palestra stasera")!
        XCTAssertEqual(q.title, "palestra")
        XCTAssertEqual(q.start, d(2026, 12, 12, 20))
        XCTAssertEqual(p("medico domani mattina")?.start, d(2026, 12, 13, 9))
        XCTAssertEqual(p("medico domani mattina")?.title, "medico")
        XCTAssertEqual(p("aperitivo venerdì sera")?.start, d(2026, 12, 18, 20))
        XCTAssertEqual(p("call lunedì pomeriggio")?.start, d(2026, 12, 14, 15))
        q = p("pranzo con Anna a mezzogiorno")!
        XCTAssertEqual(q.title, "pranzo con Anna")
        XCTAssertEqual(q.start, d(2026, 12, 12, 12))
        XCTAssertEqual(p("cena di sera")?.title, "cena")
        XCTAssertEqual(p("dentista domani mattina alle 10")?.start, d(2026, 12, 13, 10)) // l'ora vera vince
        q = p("chiamare banca tra 3 giorni")!
        XCTAssertEqual(q.title, "chiamare banca")
        XCTAssertEqual(q.day, d(2026, 12, 15))
        XCTAssertFalse(q.isEvent)
        XCTAssertEqual(p("rinnovo fra una settimana")?.day, d(2026, 12, 19))
        XCTAssertEqual(p("call fra due giorni 10")?.start, d(2026, 12, 14, 10))
        q = p("report la prossima settimana")!
        XCTAssertEqual(q.title, "report")
        XCTAssertEqual(q.day, d(2026, 12, 14))
        XCTAssertEqual(p("report settimana prossima")?.day, d(2026, 12, 14))
        XCTAssertEqual(p("tra poco")?.title, "tra poco")
        XCTAssertEqual(p("serata giochi")?.title, "serata giochi")
        q = p("riunione domani 10 per 2 ore")!
        XCTAssertEqual(q.title, "riunione")
        XCTAssertEqual(q.start, d(2026, 12, 13, 10))
        XCTAssertEqual(q.end, d(2026, 12, 13, 12))
        XCTAssertEqual(p("corsa domani 7 mezz’ora")?.end, d(2026, 12, 13, 7, 30))
        XCTAssertEqual(p("corsa domani 7 mezz’ora")?.title, "corsa")
        q = p("call 30 minuti domani 9")!
        XCTAssertEqual(q.title, "call")
        XCTAssertEqual(q.end, d(2026, 12, 13, 9, 30))
        XCTAssertEqual(p("yoga stasera per un'ora")?.end, d(2026, 12, 12, 21))
        XCTAssertEqual(p("yoga stasera per un'ora")?.title, "yoga")
        XCTAssertEqual(p("regalo per mamma")?.title, "regalo per mamma")
        XCTAssertEqual(p("le 2 ore di ritardo")?.isEvent, false) // durata senza orario: resta un to-do
        q = p("riunione domani 10 #Lavoro")!
        XCTAssertEqual(q.title, "riunione")
        XCTAssertEqual(q.category, "lavoro")
        XCTAssertEqual(q.start, d(2026, 12, 13, 10))
        XCTAssertNil(p("latte domani")?.category)
        XCTAssertEqual(p("canale # 5")?.title, "canale # 5")
        q = p("nota domani dentista alle 15, portare la tessera")!
        XCTAssertTrue(q.note)
        XCTAssertFalse(q.isEvent)
        XCTAssertEqual(q.day, d(2026, 12, 13))
        XCTAssertEqual(q.title, "dentista alle 15, portare la tessera")
        XCTAssertEqual(p("Nota: comprare il regalo")?.day, d(2026, 12, 12))
        XCTAssertEqual(p("Nota: comprare il regalo")?.title, "comprare il regalo")
        XCTAssertNil(p("nota domani"))
        q = p("obiettivo: correre 3 volte la prossima settimana")!
        XCTAssertTrue(q.goal)
        XCTAssertEqual(q.title, "correre 3 volte")
        XCTAssertEqual(q.day, d(2026, 12, 14))
        XCTAssertEqual(p("Obiettivo leggere 50 pagine")?.day, d(2026, 12, 12))
        XCTAssertFalse(p("notare il dettaglio")!.note)
        q = p("esame il 15 gennaio")!
        XCTAssertEqual(q.title, "esame")
        XCTAssertEqual(q.day, d(2027, 1, 15))
        q = p("esame 15 gennaio alle 9")!
        XCTAssertEqual(q.title, "esame")
        XCTAssertEqual(q.start, d(2027, 1, 15, 9))
        XCTAssertEqual(p("concerto 20 dicembre 21")?.start, d(2026, 12, 20, 21))
        XCTAssertEqual(p("visita 3 mar 2028")?.day, d(2028, 3, 3))
        XCTAssertEqual(p("cena 12 dic")?.day, d(2026, 12, 12)) // oggi conta
        XCTAssertEqual(p("buono 31 feb")?.title, "buono 31 feb") // non esiste: resta testo
        q = p("riunione mercoledì prossimo 11")!
        XCTAssertEqual(q.title, "riunione")
        XCTAssertEqual(q.start, d(2026, 12, 16, 11))
        XCTAssertEqual(p("comprare 2 mar")?.day, d(2027, 3, 2)) // numero + mese = data, anche «mar»
        q = p("ferie dal 20 al 27")!
        XCTAssertEqual(q.title, "ferie")
        XCTAssertTrue(q.isEvent)
        XCTAssertNil(q.start)
        XCTAssertEqual(q.day, d(2026, 12, 20))
        XCTAssertEqual(q.until, d(2026, 12, 27))
        XCTAssertEqual(p("vacanza dal 28 al 3 gennaio")?.day, d(2026, 12, 28))
        XCTAssertEqual(p("vacanza dal 28 al 3 gennaio")?.until, d(2027, 1, 3))
        XCTAssertEqual(p("viaggio dal 23/12 al 2/1")?.until, d(2027, 1, 2))
        XCTAssertEqual(p("corso dal 3 febbraio al 5 febbraio #studio")?.category, "studio")
        XCTAssertEqual(p("andare dal dentista domani")?.title, "andare dal dentista") // «dal» senza date: testo
        XCTAssertNil(p("andare dal dentista domani")?.until)
        XCTAssertEqual(p("palestra domani 18 per 1h30")?.title, "palestra")
        XCTAssertEqual(p("palestra domani 18 per 1h30")?.end, d(2026, 12, 13, 19, 30))
        q = p("allenamento lun mer ven 18")!
        XCTAssertEqual(q.title, "allenamento")
        XCTAssertEqual(q.repeats, [2, 4, 6])
        XCTAssertEqual(q.start, d(2026, 12, 14, 18)) // il più vicino: lunedì
        q = p("lavoro da lunedì a venerdì alle 9")!
        XCTAssertEqual(q.title, "lavoro")
        XCTAssertEqual(q.repeats, [2, 3, 4, 5, 6])
        XCTAssertEqual(q.start, d(2026, 12, 14, 9))
        XCTAssertEqual(p("weekend da sab a dom")?.repeats, [7, 1])
        XCTAssertEqual(p("weekend da sab a dom")?.day, d(2026, 12, 12))
        q = p("venerdì 18 ore 18:30 aperitivo")!
        XCTAssertEqual(q.title, "aperitivo")
        XCTAssertEqual(q.start, d(2026, 12, 18, 18, 30))
        XCTAssertEqual(q.end, d(2026, 12, 18, 19, 30)) // «18 ore» non è una durata
        XCTAssertEqual(p("cena giovedì 24 alle 20")?.start, d(2026, 12, 24, 20)) // il numero è la data
        XCTAssertEqual(p("call venerdì 9")?.start, d(2026, 12, 18, 9)) // senza orario dopo: è l'ora
        q = p("corsa domani alle 7 e mezza")!
        XCTAssertEqual(q.title, "corsa")
        XCTAssertEqual(q.start, d(2026, 12, 13, 7, 30))
        XCTAssertEqual(p("pranzo alle 13 e un quarto")?.start, d(2026, 12, 12, 13, 15))
        XCTAssertEqual(p("treno domani 8 e 45")?.start, d(2026, 12, 13, 8, 45))
        XCTAssertEqual(p("treno domani alle 9 meno un quarto")?.start, d(2026, 12, 13, 8, 45))
        XCTAssertEqual(p("riunione dalle 9 e mezza alle 11")?.end, d(2026, 12, 12, 11))
        XCTAssertEqual(p("riunione dalle 9 e mezza alle 11")?.start, d(2026, 12, 12, 9, 30))
        XCTAssertEqual(p("caffè alle 9 e 2 biscotti")?.title, "caffè e 2 biscotti")
        q = p("tutti i lunedì 18 calcetto")!
        XCTAssertEqual(q.title, "calcetto")
        XCTAssertEqual(q.repeats, [2])
        XCTAssertEqual(q.start, d(2026, 12, 14, 18))
        XCTAssertEqual(p("messa tutte le domeniche 10")?.repeats, [1])
        XCTAssertEqual(p("lavoro ogni giorno feriale 8")?.repeats, [2, 3, 4, 5, 6])
        XCTAssertEqual(p("lavoro ogni giorno feriale 8")?.start, d(2026, 12, 14, 8))
        XCTAssertEqual(p("lavoro tutti i giorni lavorativi alle 9")?.repeats, [2, 3, 4, 5, 6])
        XCTAssertEqual(p("gita ogni weekend")?.repeats, [7, 1])
        q = p("affitto ogni mese il 5")!
        XCTAssertEqual(q.title, "affitto")
        XCTAssertTrue(q.monthly)
        XCTAssertTrue(q.isEvent)
        XCTAssertNil(q.repeats)
        XCTAssertEqual(q.day, d(2027, 1, 5))
        XCTAssertNil(q.start)
        XCTAssertEqual(p("bollette ogni mese il 20 alle 9")?.start, d(2026, 12, 20, 9))
        q = p("tennis domani pomeriggio alle 3")!
        XCTAssertEqual(q.title, "tennis")
        XCTAssertEqual(q.start, d(2026, 12, 13, 15))
        XCTAssertEqual(p("cinema stasera alle 9")?.start, d(2026, 12, 12, 21))
        XCTAssertEqual(p("cinema stasera alle 21")?.start, d(2026, 12, 12, 21))
        XCTAssertEqual(p("call alle 3 del pomeriggio")?.title, "call")
        XCTAssertEqual(p("call alle 3 del pomeriggio")?.start, d(2026, 12, 12, 15))
        XCTAssertEqual(p("studio pomeriggio dalle 2 alle 5")?.end, d(2026, 12, 12, 17))
        XCTAssertEqual(p("colazione domani mattina alle 8")?.start, d(2026, 12, 13, 8))
        XCTAssertNil(p("domani alle 15"))
        XCTAssertNil(p("   "))
    }
}
