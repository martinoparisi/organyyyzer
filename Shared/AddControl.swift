import AppIntents
import SwiftUI
import WidgetKit

/// Apre l'app sulla settimana con la tastiera già nella barra in basso. Sta in entrambi i target:
/// il controllo vive nel widget, ma con `openAppWhenRun` iOS lo esegue nell'app.
struct OpenAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Scrivi in organyyyzer"
    static let description = IntentDescription("Apre la barra per aggiungere un evento o un to-do.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        #if APP
        let nav = Nav.shared
        nav.tab = .week
        nav.wantsAdd = true
        #endif
        return .result()
    }
}

#if !APP
/// Pulsante per Centro di Controllo, schermata di blocco e tasto Azione.
struct AddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "add") {
            ControlWidgetButton(action: OpenAddIntent()) {
                Label("Aggiungi", systemImage: "plus.circle")
            }
        }
        .displayName("Aggiungi")
        .description("Apre organyyyzer pronto a scrivere.")
    }
}
#endif
