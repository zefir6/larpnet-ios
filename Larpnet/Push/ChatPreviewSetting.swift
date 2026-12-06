import Foundation

/// Settings -> Chat "Show message text in notifications" (Android's `push/ChatPreview.kt`).
/// On (the default): a chat notification shows the decrypted text. Off: it says who wrote and
/// where, with "New message" instead of the text.
///
/// iOS decides by itself whether a notification's text shows on the lock screen (Settings ->
/// Notifications -> Larpnet -> Show Previews), so unlike Android this can't force the text onto
/// a locked screen; it only decides whether the text goes into the notification at all.
///
/// Compiled into both the app and `NotificationServiceExtension` (see project.yml); the choice
/// lives in the App Group's defaults so the extension can read it, like `ChatSound`.
enum ChatPreviewSetting {
    static let defaultsKey = "chat_show_text"

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: MatrixSessionPaths.appGroupIdentifier)
    }

    static var showText: Bool {
        get { defaults?.object(forKey: defaultsKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: defaultsKey) }
    }
}
