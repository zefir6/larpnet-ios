@preconcurrency import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// Background polling of `GET /api/v1/notifications`, replacing Android's ntfy long-lived-
/// socket relay (see the plan doc's "Push notifications" section for why): a `BGAppRefreshTask`
/// buys no value from holding a relay connection open, so this polls the Mastodon API this app
/// already has a client for instead. `larpnet_push_config`/ntfy integration is intentionally
/// unused in v1.
///
/// iOS gives **no guaranteed interval** for `BGAppRefreshTask` -- this is best-effort, not real
/// push. The only practical way to trigger it during development is the debugger:
/// `e -l objc -- (void)[[BGTaskScheduler sharedScheduler]
/// _simulateLaunchForTaskWithIdentifier:@"pl.larpnet.ios.refresh"]` after `register(...)` has
/// run once.
enum BackgroundRefresh {
    static let taskIdentifier = "pl.larpnet.ios.refresh"
    private static let lastSeenNotificationIdKey = "last_seen_notification_id"

    static func register(appContainer: AppContainer) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }
            handle(task: refreshTask, appContainer: appContainer)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Cancels any pending request -- called when the user turns the push toggle off, so a
    /// stale request doesn't keep firing and silently no-op against `pushEnabled == false`.
    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
    }

    /// Requests notification authorization if `pushEnabled` and the system hasn't been asked
    /// yet, then schedules the background refresh task. This is the single place that decides
    /// whether to show the system permission prompt -- call it from every path that should
    /// result in one: fresh login, app launch while already logged in, and the Settings push
    /// toggle being turned on.
    ///
    /// Before this existed, the *only* caller was the toggle's `set` closure -- which fixed
    /// nothing for a fresh install, since `TokenStore.pushEnabled` already defaults to `true`
    /// and a SwiftUI `Toggle` only invokes its binding's setter on actual user interaction, not
    /// from that initial `true` value being rendered. So first-launch users were never actually
    /// asked; the prompt only ever appeared after manually turning the toggle off and back on,
    /// which is exactly the bug this fixes.
    @MainActor
    static func requestAuthorizationIfNeededAndSchedule(tokenStore: TokenStore) async {
        guard tokenStore.pushEnabled else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted {
                schedule()
                // Real APNs registration, for Matrix chat push (AppDelegate.swift receives the
                // resulting device token) -- independent of the BGAppRefreshTask scheduled
                // above, which only ever covers classic Friendica notifications. Apple's own
                // guidance is to call this on every launch a user has push enabled, not just
                // once ever, since a token can be reissued at any time.
                UIApplication.shared.registerForRemoteNotifications()
            } else {
                tokenStore.pushEnabled = false
            }
        case .authorized, .provisional, .ephemeral:
            schedule()
            UIApplication.shared.registerForRemoteNotifications()
        case .denied:
            // Previously granted then revoked in iOS Settings -- reflect that back into our
            // own toggle rather than silently scheduling a task whose notifications can never
            // actually show.
            tokenStore.pushEnabled = false
        @unknown default:
            break
        }
    }

    private static func handle(task: BGAppRefreshTask, appContainer: AppContainer) {
        // Reschedule at the *start* of the handler -- a suspended/killed task never
        // reschedules otherwise, silently ending the polling cycle for good.
        schedule()

        let pollTask = Task {
            await poll(appContainer: appContainer)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            pollTask.cancel()
        }
    }

    @MainActor
    static func poll(appContainer: AppContainer) async {
        guard appContainer.tokenStore.isLoggedIn, appContainer.tokenStore.pushEnabled else { return }
        let defaults = UserDefaults.standard
        let sinceId = defaults.string(forKey: lastSeenNotificationIdKey)
        do {
            // The person's notifications, also while acting as a group or page.
            let api = try appContainer.personAPI()
            let page = try await api.notifications(sinceId: sinceId)
            guard !page.items.isEmpty else { return }
            defaults.set(page.items.first?.id, forKey: lastSeenNotificationIdKey)
            // `larpnet_apns` already pushed these to this device -- posting them again here
            // showed every like/comment/follow twice. Polling is only the fallback for a
            // device the server has no APNs token for.
            let tokenStore = appContainer.tokenStore
            if let registered = tokenStore.classicApnsRegisteredToken, registered == tokenStore.apnsDeviceTokenHex {
                return
            }
            await postLocalNotifications(for: page.items)
        } catch {
            // Best-effort background poll -- no user-visible error surface for a failure here.
        }
    }

    private static func postLocalNotifications(for notifications: [LarpnetNotification]) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }

        if notifications.count > 3 {
            let content = UNMutableNotificationContent()
            content.title = "Larpnet"
            content.body = "\(notifications.count) new notifications"
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            return
        }
        for notification in notifications {
            let content = UNMutableNotificationContent()
            content.title = notification.account.displayName.isEmpty
                ? notification.account.username : notification.account.displayName
            content.body = summary(for: notification)
            if let statusId = notification.status?.id {
                content.userInfo = ["status_id": statusId]
            }
            try? await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
        }
    }

    private static func summary(for notification: LarpnetNotification) -> String {
        switch notification.type {
        case "follow": return String(localized: "followed you")
        case "favourite": return String(localized: "favourited your post")
        case "reblog": return String(localized: "boosted your post")
        case "mention": return String(localized: "mentioned you")
        default: return notification.type
        }
    }
}
