import Foundation

/// The rest of a profile (`GET /api/v1/larpnet/accounts/{id}/profile`, `LarpnetProfile.php`):
/// the web profile's "Profil" tab for the logged-in user. `fields`' values are HTML.
/// `contactsVisible` is false when the person hides their contacts -- the followers/following
/// lists are then empty. Android: `data/model/ProfileDetails.kt`.
struct ProfileDetails: Codable, Hashable {
    var contactsVisible: Bool = true
    var fields: [Field] = []

    struct Field: Codable, Hashable {
        let name: String
        let value: String
    }

    enum CodingKeys: String, CodingKey {
        case fields
        case contactsVisible = "contacts_visible"
    }

    init(contactsVisible: Bool = true, fields: [Field] = []) {
        self.contactsVisible = contactsVisible
        self.fields = fields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contactsVisible = try container.decodeIfPresent(Bool.self, forKey: .contactsVisible) ?? true
        fields = try container.decodeIfPresent([Field].self, forKey: .fields) ?? []
    }
}
