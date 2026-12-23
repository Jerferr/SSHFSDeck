import Foundation
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private static let disconnectCategoryID = "SSHFS_DISCONNECT"
    private static let remountActionID = "SSHFS_REMOUNT_ACTION"

    var onRemountRequested: ((String) -> Void)?
    private var isAvailable = false

    func configure() {
        // Ensure running inside a real .app bundle before accessing UNUserNotificationCenter
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let remountAction = UNNotificationAction(
            identifier: Self.remountActionID,
            title: "重新挂载",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.disconnectCategoryID,
            actions: [remountAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        isAvailable = true
    }

    func requestAuthorizationIfNeeded() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
        }
    }

    func sendDisconnected(alias: String, displayName: String, mountPath: String) {
        guard isAvailable else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "SSHFS 连接已断开"
        content.body = "\(displayName)（\(mountPath)）意外掉线，可点击重新挂载。"
        content.sound = .default
        content.categoryIdentifier = Self.disconnectCategoryID
        content.userInfo = ["alias": alias]

        let req = UNNotificationRequest(
            identifier: "disconnect-\(alias)-\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func sendMounted(displayName: String, mountPath: String) {
        guard isAvailable else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "已挂载 \(displayName)"
        content.body = "挂载路径：\(mountPath)"

        let req = UNNotificationRequest(
            identifier: "mounted-\(displayName)-\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.remountActionID,
           let alias = response.notification.request.content.userInfo["alias"] as? String {
            DispatchQueue.main.async { [weak self] in
                self?.onRemountRequested?(alias)
            }
        }
        completionHandler()
    }
}
