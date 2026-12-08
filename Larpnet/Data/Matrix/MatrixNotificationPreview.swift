import Foundation
import MatrixRustSDK

/// Turns a decrypted `NotificationItem` into a title/body pair ready to show in a local
/// notification -- shared between `MatrixClientStore` (not currently a caller, but kept here
/// rather than duplicated) and `NotificationServiceExtension`, which is the actual caller: both
/// targets list this file in their `sources` (see project.yml). Never touches the push payload
/// itself, which only ever carries `event_id`/`room_id` (see `larpnet_matrix_push_notify()`'s
/// own doc comment for why).
enum MatrixNotificationPreview {
    static func build(from item: NotificationItem) -> (title: String, body: String)? {
        // No raw mxid available here to run through a Friendica-name lookup the way room-list
        // rows do (`NotificationSenderInfo` only carries a display name, not a user id) --
        // relying instead on `larpnet_matrix_sync_profile()`'s own server-side sync (throttled
        // hourly, or via its cron hook for everyone) already having given this sender a real
        // Matrix displayname by the time push notifications matter.
        guard let senderName = item.senderInfo.displayName, !senderName.isEmpty else { return nil }
        let roomName = item.roomInfo.displayName
        let title = (item.roomInfo.isDm || roomName.isEmpty) ? senderName : "\(senderName) (\(roomName))"

        let messageBody: String?
        switch item.event {
        case .invite:
            messageBody = String(localized: "Chat invitation")
        case .timeline(let event):
            messageBody = bodyFor(content: try? event.content())
        }
        guard let messageBody else { return nil }

        return (title, messageBody)
    }

    /// Label for a media message (also the room list's preview), nil for text-like ones.
    static func mediaLabel(for messageType: MessageType) -> String? {
        switch messageType {
        case .image: return String(localized: "📷 Photo")
        case .file: return String(localized: "📎 File")
        case .audio: return String(localized: "🎤 Voice message")
        case .video: return String(localized: "🎬 Video")
        default: return nil
        }
    }

    private static func bodyFor(content: TimelineEventContent?) -> String? {
        // An invite seen from a room we're already in: the homeserver accepts invites between
        // Larpnet users at once (Synapse `auto_accept_invites`), so by the time the push is
        // handled it's a state event, not `.invite`. Only an invite of our own is ever pushed.
        if case .state(.roomMemberContent(_, .invite)) = content {
            return String(localized: "Added you to a conversation")
        }
        guard let content, case .messageLike(let messageLike) = content else { return nil }
        switch messageLike {
        case .roomMessage(let messageType, _):
            if case .text(let content) = messageType { return content.body }
            return mediaLabel(for: messageType) ?? String(localized: "New message")
        case .roomEncrypted:
            // Room key not here yet (MatrixChatPushResolver already retried): who wrote and
            // where, without a bare lock.
            return String(localized: "New message")
        default:
            return nil
        }
    }
}
