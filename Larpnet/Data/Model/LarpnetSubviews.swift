import Foundation

/// The user's own subviews of the Larpnet tab (`GET /api/v1/larpnet/subviews`,
/// `LarpnetSubviews.php`): their channels from the web's /settings/channels, each applied to the
/// posts started on Larpnet. The built-in "Larpnet" (empty id) and "Everything"
/// (`LarpnetSubview.all`) are added by the app. The id goes to
/// `timelines/public?local=true&larpnet_subview=`. Android: `data/model/LarpnetSubviews.kt`.
struct LarpnetSubviews: Codable, Hashable {
    var channels: [Channel] = []
    var manageUrl: String?

    struct Channel: Codable, Hashable, Identifiable {
        let id: String
        let title: String
        var description: String = ""
    }

    enum CodingKeys: String, CodingKey {
        case channels
        case manageUrl = "manage_url"
    }
}

enum LarpnetSubview {
    /// Default: posts started on Larpnet.
    static let larpnet = ""
    /// Also threads from outside Larpnet that a Larpnet user replied to.
    static let all = "all"
}
