import SwiftUI
import UserNotifications

/// Notifiche della review la domenica e di «pianifica domani» la sera. Gli avvisi degli eventi li manda già il Calendario (`EKAlarm`).
@MainActor @Observable final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Reminders()

    var reviewOn = UserDefaults.standard.bool(forKey: "reviewReminder") {
        didSet {
            UserDefaults.standard.set(reviewOn, forKey: "reviewReminder")
            Task { await schedule() }
        }
    }
    /// Minuti dalla mezzanotte, la domenica.
    var reviewMinutes = UserDefaults.standard.object(forKey: "reviewMinutes") as? Int ?? 19 * 60 {
        didSet {
            UserDefaults.standard.set(reviewMinutes, forKey: "reviewMinutes")
            Task { await schedule() }
        }
    }
    var planOn = UserDefaults.standard.bool(forKey: "planReminder") {
        didSet {
            UserDefaults.standard.set(planOn, forKey: "planReminder")
            Task { await schedule() }
        }
    }
    /// Minuti dalla mezzanotte, ogni sera.
    var planMinutes = UserDefaults.standard.object(forKey: "planMinutes") as? Int ?? 21 * 60 {
        didSet {
            UserDefaults.standard.set(planMinutes, forKey: "planMinutes")
            Task { await schedule() }
        }
    }
    private(set) var denied = false

    private func schedule() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["review", "plan"])
        guard reviewOn || planOn else { return }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
            denied = true
            reviewOn = false
            planOn = false
            return
        }
        denied = false
        if planOn {
            let plan = UNMutableNotificationContent()
            plan.title = "Domani"
            plan.body = "Un minuto per mettere in fila la giornata di domani."
            plan.sound = .default
            plan.userInfo = ["url": "organyyyzer://tomorrow"]
            var at = DateComponents()
            at.hour = planMinutes / 60
            at.minute = planMinutes % 60
            try? await center.add(UNNotificationRequest(identifier: "plan", content: plan,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: true)))
        }
        guard reviewOn else { return }
        let content = UNMutableNotificationContent()
        content.title = "Review della settimana"
        content.body = "Due minuti: obiettivi, ore, com'è andata. Poi la settimana nuova."
        content.sound = .default
        content.userInfo = ["url": "organyyyzer://review"]
        var when = DateComponents()
        when.weekday = 1
        when.hour = reviewMinutes / 60
        when.minute = reviewMinutes % 60
        try? await center.add(UNNotificationRequest(identifier: "review", content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: s) else { return }
        await MainActor.run { Nav.shared.open(url) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
