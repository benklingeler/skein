import AppKit
import UserNotifications

/// Notices in Notification Center and on the Dock icon.
final class SystemNotices: NSObject, NoticePresenter, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let onOpen: (UUID) -> Void

    init(onOpen: @escaping (UUID) -> Void) {
        self.onOpen = onOpen
        super.init()
        center.delegate = self
        // What waited before the last quit waits no more.
        center.removeAllDeliveredNotifications()
    }

    func askForPermission() {
        // Without .badge, macOS also hides the badge of the Dock icon.
        center.requestAuthorization(options: [.alert, .sound, .badge]) { @Sendable _, error in
            if let error { NSLog("Notifications could not be allowed: %@", error.localizedDescription) }
        }
    }

    /// The pane is the identifier, so a new notice of a pane replaces the old one.
    func show(_ notice: Notice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.sound = notice.playsSound ? .default : nil
        let request = UNNotificationRequest(identifier: notice.pane.uuidString, content: content, trigger: nil)
        center.add(request) { @Sendable error in
            if let error { NSLog("The notification could not be shown: %@", error.localizedDescription) }
        }
    }

    func withdraw(_ pane: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [pane.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [pane.uuidString])
    }

    func setBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = count == 0 ? nil : String(count)
    }

    func bounce() {
        NSApp.requestUserAttention(.informationalRequest)
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let pane = UUID(uuidString: response.notification.request.identifier) {
            Task { @MainActor in self.onOpen(pane) }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
