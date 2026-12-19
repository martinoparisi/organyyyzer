import ActivityKit
import Foundation

/// Live Activity di un blocco del calendario: titolo e colore della categoria, conto alla rovescia fino alla fine.
struct BlockAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var start: Date
        var end: Date
    }

    /// Evento + inizio: le ripetizioni di una routine hanno lo stesso identificativo.
    var key: String
    var title: String
    var category: String
    var rgb: [Double]
    /// «Poi: Cena alle 20:00», il primo impegno dopo la fine nello stesso giorno.
    var next: String?
    /// To-do aperto legato al blocco: la Live Activity mostra «Fatto».
    var todo: String? = nil
}
