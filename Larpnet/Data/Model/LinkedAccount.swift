import Foundation

/// A group or page the person runs (`GET /api/v1/larpnet/linked_accounts`). The app can act as
/// it with a token from `linkedAccountToken(uid:)` -- see `LinkedAccountsStore`.
struct LinkedAccount: Codable, Hashable, Identifiable {
    let uid: String
    let username: String
    let displayName: String
    let type: String
    let accountId: String
    let url: String
    let avatar: String

    var id: String { uid }
    var kind: Kind? { Kind(rawValue: type) }
    var isGroup: Bool { kind?.isGroup ?? false }

    enum CodingKeys: String, CodingKey {
        case uid, username, type, url, avatar
        case displayName = "display_name"
        case accountId = "account_id"
    }

    /// Same values as the server's `User::PUBGROUP` ... `User::NEWSPAGE`.
    enum Kind: String, CaseIterable, Identifiable {
        case group, groupRestricted = "group-restricted", groupPrivate = "group-private"
        case page, newsPage = "newspage"

        var id: String { rawValue }
        var isGroup: Bool { [.group, .groupRestricted, .groupPrivate].contains(self) }

        var title: String {
            switch self {
            case .group: "Group: anyone can join"
            case .groupRestricted: "Group: you accept members"
            case .groupPrivate: "Private group"
            case .page: "Organisation page"
            case .newsPage: "Announcements page"
            }
        }

        var shortTitle: String {
            switch self {
            case .group, .groupRestricted: "Group"
            case .groupPrivate: "Private group"
            case .page: "Page"
            case .newsPage: "Announcements"
            }
        }

        var explanation: String {
            switch self {
            case .group: "Anyone who follows the group becomes a member and can post."
            case .groupRestricted: "You accept each new member. Posts are public."
            case .groupPrivate: "You accept each new member. Only members see the posts."
            case .page: "A profile for a larp, team or organisation. People follow it and can write to it."
            case .newsPage: "An announcements channel. People follow it and get its posts."
            }
        }
    }
}

struct LinkedAccountToken: Decodable {
    let accessToken: String
    let accountId: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case accountId = "account_id"
    }
}
