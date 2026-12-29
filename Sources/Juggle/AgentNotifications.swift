import Foundation
import UserNotifications

/// Fallback only when the widget cannot display its own completion pop-up.
/// Never include chat contents or window titles on the lock screen.
final class AgentNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AgentNotifications()
    private weak var store: SessionStore?

    func deliver(_ session: Session, store: SessionStore) {
        guard !Config.isolated, Bundle.main.bundleURL.pathExtension == "app",
              session.isWindowCompletion, let app = session.agentApp else { return }
        self.store = store
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let id = session.id, completedAt = session.since
        center.requestAuthorization(options: [.alert]) { allowed, _ in
            guard allowed else { return }
            DispatchQueue.main.async {
                guard let row = store.sessions.first(where: { $0.id == id }), row.since == completedAt,
                      row.isWindowCompletion, row.unseen else { return }
                let content = UNMutableNotificationContent()
                content.title = app.rawValue
                content.body = "Done"
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async { [weak self] in
            if let store = self?.store, let row = store.sessions.first(where: { $0.id == id && $0.isWindowCompletion }) {
                store.jump(to: row)
            }
            completionHandler()
        }
    }
}
