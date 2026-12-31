import AppIntents
import Foundation

/// Segna fatto un to-do dal widget o dalla Live Activity (solo fatto, mai indietro: un tocco in più non lo riapre). Essendo un LiveActivityIntent, iOS lo esegue nel processo
/// dell'app anche quando parte dal widget: il database lo scrive solo l'app, che vede subito la modifica.
struct DoneTodoIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Segna fatto"
    static let isDiscoverable = false

    @Parameter(title: "To-do") var id: String

    init() {}
    init(id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        #if APP
        await Store.markDone(id)
        #endif
        return .result()
    }
}
