import CryptoKit
import SwiftData
import SwiftUI

/// Copia automatica sul VPS quando l'app va in background (stesso schema di employyyer, senza foto).
@MainActor @Observable final class Backup {
    static let shared = Backup()

    var context: ModelContext?
    var restorable: Snapshot?
    private(set) var lastOK = UserDefaults.standard.object(forKey: "backupAt") as? Date
    private(set) var error: String?
    private let host = Bundle.main.object(forInfoDictionaryKey: "BackupHost") as? String ?? ""
    private let token = Bundle.main.object(forInfoDictionaryKey: "BackupToken") as? String ?? ""

    var configured: Bool { !host.isEmpty && !token.isEmpty && context != nil }
    var statusText: String {
        if !configured { return "non configurato" }
        if let error { return error }
        return lastOK.map { "ok, \($0.formatted(.relative(presentation: .named)))" } ?? "mai fatto"
    }

    private func request(_ method: String) -> URLRequest? {
        // http solo verso localhost, per le prove
        guard configured, let url = URL(string: "\(host.hasPrefix("localhost") ? "http" : "https")://\(host)/backup") else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }

    func upload() async {
        guard configured, let context else { return }
        do {
            try context.save()
            var snap = try Snapshot(context)
            guard !snap.isEmpty else { return }
            // l'impronta ignora la data di export: se i dati sono gli stessi non si rimanda niente
            let exportedAt = snap.exportedAt
            snap.exportedAt = .distantPast
            let hash = SHA256.hash(data: try Snapshot.encoder.encode(snap)).map { String(format: "%02x", $0) }.joined()
            if hash == UserDefaults.standard.string(forKey: "backupHash") {
                error = nil
                return
            }
            snap.exportedAt = exportedAt
            guard var req = request("PUT") else { return }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (_, resp) = try await URLSession.shared.upload(for: req, from: try Snapshot.encoder.encode(snap))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            lastOK = .now
            error = nil
            UserDefaults.standard.set(lastOK, forKey: "backupAt")
            UserDefaults.standard.set(hash, forKey: "backupHash")
        } catch {
            self.error = "non riuscito: \(error.localizedDescription)"
        }
    }

    func uploadInBackground() {
        guard configured else { return }
        let id = UIApplication.shared.beginBackgroundTask()
        Task {
            await upload()
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    func retryIfFailed() {
        if error != nil { Task { await upload() } }
    }

    /// Niente scritto sul telefono e un backup sul server: si propone il ripristino.
    func checkRestore() async {
        guard let req = request("GET"), let context,
              let local = try? Snapshot(context), local.isEmpty,
              let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let snap = try? Snapshot.decoder.decode(Snapshot.self, from: data), !snap.isEmpty
        else { return }
        restorable = snap
    }

    func restore(_ snap: Snapshot) {
        restorable = nil
        guard let context else { return }
        do {
            try snap.restore(into: context)
            error = nil
        } catch {
            context.rollback()
            self.error = "ripristino non riuscito"
        }
    }
}
