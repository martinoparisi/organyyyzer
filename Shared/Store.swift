import Foundation

/// Contenitore condiviso fra app e widget (App Group, funziona anche col team gratuito).
enum Store {
    /// Dall'Info.plist di app e widget: dipende da `BUNDLE_PREFIX` in `Secrets.xcconfig`.
    static let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as! String

    /// Il database SwiftData: sta nel contenitore condiviso, così il widget legge i to-do.
    static var url: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? URL.applicationSupportDirectory
        return base.appending(path: "Library/Application Support/organyyyzer.store")
    }

    /// Copia un database SQLite (con `-shm` e `-wal`) solo se la destinazione non c'è ancora: non sovrascrive mai.
    static func copyOnce(from old: String, to new: String, fm: FileManager = .default) {
        guard !fm.fileExists(atPath: new), fm.fileExists(atPath: old) else { return }
        for suffix in ["", "-shm", "-wal"] where fm.fileExists(atPath: old + suffix) {
            try? fm.copyItem(atPath: old + suffix, toPath: new + suffix)
        }
    }

    /// Impostazioni che servono anche al widget (calendari nascosti).
    static let defaults = UserDefaults(suiteName: group) ?? .standard
}
