import Foundation

/// The web /network sidebar for this user (`GET /api/v1/larpnet/network/filters`,
/// `LarpnetNetwork.php`): the widgets they have enabled, in their order, with the web's labels
/// (circles, groups, pages, archives, protocols, account types, channels, saved searches,
/// folders). Android: `data/model/HomeFilters.kt`.
struct NetworkFilters: Codable, Hashable {
    var sections: [Section] = []

    struct Section: Codable, Hashable, Identifiable {
        let key: String
        let title: String
        var items: [Filter] = []
        /// Where the web manages this section (circles, channels), if it has such a page.
        var manageUrl: String?

        var id: String { key }

        enum CodingKeys: String, CodingKey {
            case key, title, items
            case manageUrl = "manage_url"
        }
    }

    /// One sidebar entry; `filter` (`<type>:<value>`) goes to `api/v1/larpnet/network?filter=`.
    struct Filter: Codable, Hashable, Identifiable {
        let filter: String
        let title: String
        var avatar: String?

        var id: String { filter }
        /// A channel has its own order, so the view tabs don't apply to it.
        var isChannel: Bool { filter.hasPrefix("channel:") }
    }
}
