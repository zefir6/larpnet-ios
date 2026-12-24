import Foundation

/// Authenticated Mastodon-compatible API surface (Bearer token attached from `TokenStore` on
/// every call). Direct port of Android's `network/FriendicaApi.kt` -- endpoint coverage grows
/// phase by phase alongside the screens that need them; this file currently covers what
/// Phase 1 (OAuth spike) and Phase 3 (timelines) need. See the plan doc for the full 27-endpoint
/// list ported from Android.
///
/// On any 401/403, `forceLogout` is broadcast instead of retrying -- mirrors Android's
/// `AuthInterceptor`, which never retries and instead emits a one-shot event a top-level
/// screen collects to clear the token and navigate back to login.
final class FriendicaAPIClient: Sendable {
    let baseURL: URL
    private let session: URLSession
    private let tokenStore: TokenStore
    /// Always the person's own token (`TokenStore.accessToken`), even while the app acts as a
    /// group or page: for chat, push registration and the group/page list itself.
    private let asPerson: Bool
    let forceLogout: AsyncStream<Void>
    private let forceLogoutContinuation: AsyncStream<Void>.Continuation

    init(baseURL: URL, session: URLSession, tokenStore: TokenStore, asPerson: Bool = false) {
        self.baseURL = baseURL
        self.session = session
        self.tokenStore = tokenStore
        self.asPerson = asPerson
        var continuation: AsyncStream<Void>.Continuation!
        self.forceLogout = AsyncStream { continuation = $0 }
        self.forceLogoutContinuation = continuation
    }

    // MARK: - Accounts

    func verifyCredentials() async throws -> Account {
        try await send(path: "api/v1/accounts/verify_credentials")
    }

    func getAccount(id: String) async throws -> Account {
        try await send(path: "api/v1/accounts/\(id)")
    }

    /// Exact match for a local nickname -- unlike `searchAccounts`, which also returns
    /// federated accounts that happen to share the name. Qualified with this instance's host
    /// so the lookup never resolves to a remote account.
    func lookupLocalAccount(nickname: String) async throws -> Account {
        let acct = baseURL.host.map { "\(nickname)@\($0)" } ?? nickname
        return try await send(path: "api/v1/accounts/lookup", query: [URLQueryItem(name: "acct", value: acct)])
    }

    func getAccountStatuses(id: String, maxId: String? = nil) async throws -> Page<Status> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/accounts/\(id)/statuses", query: query)
    }

    func follow(id: String) async throws -> Relationship {
        try await send(path: "api/v1/accounts/\(id)/follow", method: "POST")
    }

    func unfollow(id: String) async throws -> Relationship {
        try await send(path: "api/v1/accounts/\(id)/unfollow", method: "POST")
    }

    func searchAccounts(query: String, limit: Int = 20, resolve: Bool = false) async throws -> [Account] {
        try await send(path: "api/v1/accounts/search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "resolve", value: resolve ? "true" : "false"),
        ])
    }

    /// With an http(s) URL as `query`, the server fetches that post or account from its home
    /// instance (Search::searchLinks) and returns it with a local id -- how fediverse links
    /// open natively (`LinkStore`).
    func search(query: String, resolve: Bool = true, limit: Int = 1) async throws -> SearchResults {
        try await send(path: "api/v2/search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "resolve", value: resolve ? "true" : "false"),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// No Link-header pagination on this endpoint (Friendica's `Directory.php` just does
    /// `jsonExit`) -- callers page via a client-tracked `offset`, matching Android's
    /// `DirectoryViewModel`.
    func directory(offset: Int = 0, limit: Int = 40, order: String = "active", local: Bool = true) async throws -> [Account] {
        try await send(path: "api/v1/directory", query: [
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "order", value: order),
            URLQueryItem(name: "local", value: local ? "true" : "false"),
        ])
    }

    func relationships(ids: [String]) async throws -> [Relationship] {
        let query = ids.map { URLQueryItem(name: "id[]", value: $0) }
        return try await send(path: "api/v1/accounts/relationships", query: query)
    }

    /// Source list for the custom-audience post picker's "People" section.
    func followers(id: String, maxId: String? = nil) async throws -> Page<Account> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/accounts/\(id)/followers", query: query)
    }

    func following(id: String, maxId: String? = nil) async throws -> Page<Account> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/accounts/\(id)/following", query: query)
    }

    /// Larpnet: birthday, location, homepage, custom fields... and whether the person's contacts
    /// are visible (`LarpnetProfile.php`).
    func profileDetails(id: String) async throws -> ProfileDetails {
        try await send(path: "api/v1/larpnet/accounts/\(id)/profile")
    }

    /// Pending incoming follow requests -- people who want to follow this (locked) account.
    /// Friendica implements the standard Mastodon `follow_requests` endpoints
    /// (`src/Module/Api/Mastodon/FollowRequests.php`); returns plain `Account`s, Link-header paged.
    func followRequests(maxId: String? = nil) async throws -> Page<Account> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/follow_requests", query: query)
    }

    /// `action` is one of "authorize" | "ignore" | "reject" (mirrors `report(...)`'s `category`
    /// convention -- a plain string, not an enum, matching Friendica's route param directly).
    func respondToFollowRequest(accountId: String, action: String) async throws -> Relationship {
        try await send(path: "api/v1/follow_requests/\(accountId)/\(action)", method: "POST")
    }

    func updateCredentials(
        displayName: String? = nil, note: String? = nil, locked: Bool? = nil, discoverable: Bool? = nil,
        bot: Bool? = nil
    ) async throws -> Account {
        var fields: [String: String] = [:]
        if let displayName { fields["display_name"] = displayName }
        if let note { fields["note"] = note }
        if let locked { fields["locked"] = locked ? "true" : "false" }
        if let discoverable { fields["discoverable"] = discoverable ? "true" : "false" }
        if let bot { fields["bot"] = bot ? "true" : "false" }
        let request = try buildFormRequest(path: "api/v1/accounts/update_credentials", fields: fields, method: "PATCH")
        let (data, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(Account.self, from: data)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    // MARK: - Groups and pages (larpnet)

    /// `GET /api/v1/larpnet/linked_accounts` -- the person's groups and pages, and ones they
    /// were given to manage (`LarpnetLinkedAccounts.php`). Call with the person's token.
    func linkedAccounts() async throws -> [LinkedAccount] {
        try await send(path: "api/v1/larpnet/linked_accounts")
    }

    /// `type` is one of `LinkedAccount.Kind`'s raw values. Errors carry the server's
    /// `error_description` in `NetworkError.http`'s body.
    func createLinkedAccount(displayName: String, username: String, type: String) async throws -> LinkedAccount {
        let request = try buildFormRequest(
            path: "api/v1/larpnet/linked_accounts",
            fields: ["display_name": displayName, "username": username, "type": type]
        )
        let (data, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(LinkedAccount.self, from: data)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    /// A token for this app to act as the group or page.
    func linkedAccountToken(uid: String) async throws -> LinkedAccountToken {
        try await send(path: "api/v1/larpnet/linked_accounts/\(uid)/token", method: "POST")
    }

    // MARK: - Blocks & Reports

    func block(id: String) async throws -> Relationship {
        try await send(path: "api/v1/accounts/\(id)/block", method: "POST")
    }

    func unblock(id: String) async throws -> Relationship {
        try await send(path: "api/v1/accounts/\(id)/unblock", method: "POST")
    }

    /// Same Link-header pagination shape as `followers`/`getAccountStatuses`.
    func blockedAccounts(maxId: String? = nil) async throws -> Page<Account> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/blocks", query: query)
    }

    /// `category` is one of "spam" | "violation" | "other" -- Friendica may not enforce it
    /// server-side, so don't build UI whose correctness depends on it being honored.
    /// `statusIds: []` reports the account alone, with no specific post attached.
    func report(accountId: String, statusIds: [String], comment: String?, category: String) async throws {
        var fields = ["account_id": accountId, "category": category]
        if let comment { fields["comment"] = comment }
        let request = try buildFormRequest(
            path: "api/v1/reports", fields: fields, arrayField: ("status_ids[]", statusIds)
        )
        _ = try await perform(request)
    }

    // MARK: - Photo albums (Friendica-native, not Mastodon-compatible)
    //
    // No Mastodon-API equivalent -- photo albums are a Friendica-only feature, reachable under
    // `api/friendica/photo*`/`api/friendica/photoalbum*` (confirmed against Friendica's own
    // `static/routes.config.php` and `src/Module/Api/Friendica/Photo*` source, not just the
    // wiki docs, which mismatch the source on a couple of paths). Response shapes verified the
    // same way: `src/Factory/Api/Friendica/Photo.php` for the single/list photo field names,
    // `Module/Api/Friendica/Photoalbum/Index.php` for the album-list shape.

    /// `GET api/friendica/photoalbums` -- every album name this account has, with a photo count.
    /// Album *creation* has no dedicated endpoint: uploading the first photo with a new album
    /// name implicitly creates it (see `uploadPhoto`).
    ///
    /// Response is a **bare JSON array**, not `{"albums": [...]}` -- confirmed live (a
    /// `DecodingError.typeMismatch` against an enveloped-object decode target, "expected
    /// Dictionary but found an array"). The PHP source builds `['albums' => $items]` before
    /// handing it to `addFormattedContent`, which reads like it should produce an object, but
    /// that wrapper key is apparently only used to name the root element for XML output --
    /// the JSON formatter strips it and serializes the array bare. `photos(inAlbum:)` below
    /// shares the exact same `addFormattedContent` call shape (`['photo' => [...]]`), so it
    /// almost certainly has the identical bare-array shape even though only the albums endpoint
    /// has been confirmed live so far.
    func photoAlbums() async throws -> [FriendicaPhotoAlbum] {
        let array: LossyArray<FriendicaPhotoAlbum> = try await send(path: "api/friendica/photoalbums")
        return array.elements
    }

    /// `GET api/friendica/photoalbum?album=<name>` -- every photo in one album. See
    /// `photoAlbums()`'s doc comment for why this decodes a bare array, not `{"photo": [...]}`.
    func photos(inAlbum album: String) async throws -> [FriendicaPhoto] {
        let array: LossyArray<FriendicaPhoto> = try await send(
            path: "api/friendica/photoalbum", query: [URLQueryItem(name: "album", value: album)]
        )
        return array.elements
    }

    /// `POST api/friendica/photo/create` -- `media` as a multipart file part (confirmed against
    /// `Photo/Create.php`: it reads `$_FILES['media']`, not a base64 text field, despite what the
    /// wiki docs say). Doesn't parse the response body: `photo/create`'s single-photo response
    /// shape (`link`/`scales`, not the `thumb` field `photos(inAlbum:)`/`photoAlbums()` use) isn't
    /// worth a second model just to skip a re-fetch -- callers should reload the album's photo
    /// list afterward instead, same as `LocalPostListView`'s reload-after-mutation pattern.
    func uploadPhoto(data: Data, mimeType: String, filename: String, album: String, description: String? = nil) async throws {
        var fields = ["album": album]
        if let description { fields["desc"] = description }
        let files = [MultipartFile(fieldName: "media", filename: filename, mimeType: mimeType, data: data)]
        let request = try buildMultipartRequest(path: "api/friendica/photo/create", fields: fields, files: files)
        _ = try await perform(request)
    }

    /// `POST api/friendica/photo/delete`.
    func deletePhoto(id: String) async throws {
        let request = try buildFormRequest(path: "api/friendica/photo/delete", fields: ["photo_id": id])
        _ = try await perform(request)
    }

    // MARK: - Notifications

    func notifications(maxId: String? = nil, sinceId: String? = nil) async throws -> Page<LarpnetNotification> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        if let sinceId { query.append(URLQueryItem(name: "since_id", value: sinceId)) }
        return try await sendPaged(path: "api/v1/notifications", query: query)
    }

    func clearNotifications() async throws {
        let request = try buildRequest(path: "api/v1/notifications/clear", method: "POST")
        _ = try await perform(request)
    }

    func dismissNotification(id: String) async throws {
        let request = try buildRequest(path: "api/v1/notifications/\(id)/dismiss", method: "POST")
        _ = try await perform(request)
    }

    // MARK: - Timelines

    func homeTimeline(maxId: String? = nil, sinceId: String? = nil, limit: Int = 40) async throws -> Page<Status> {
        try await sendPaged(path: "api/v1/timelines/home", query: pagingQuery(maxId: maxId, sinceId: sinceId, limit: limit))
    }

    /// `subview`: Larpnet tab subview (`LarpnetSubview`), only sent with `local == true`.
    func publicTimeline(
        maxId: String? = nil, sinceId: String? = nil, limit: Int = 40, local: Bool? = nil, subview: String = ""
    ) async throws -> Page<Status> {
        var query = pagingQuery(maxId: maxId, sinceId: sinceId, limit: limit)
        if let local {
            query.append(URLQueryItem(name: "local", value: local ? "true" : "false"))
        }
        if local == true, !subview.isEmpty {
            query.append(URLQueryItem(name: "larpnet_subview", value: subview))
        }
        return try await sendPaged(path: "api/v1/timelines/public", query: query)
    }

    /// Larpnet: the home tab as the web /network page (`LarpnetNetwork.php`): `view` is a
    /// `HomeView` raw value, `filter` a sidebar entry's `filter`.
    func larpnetNetwork(
        view: String, filter: String?, maxId: String? = nil, sinceId: String? = nil, limit: Int = 40
    ) async throws -> Page<Status> {
        var query = pagingQuery(maxId: maxId, sinceId: sinceId, limit: limit)
        query.append(URLQueryItem(name: "view", value: view))
        if let filter {
            query.append(URLQueryItem(name: "filter", value: filter))
        }
        return try await sendPaged(path: "api/v1/larpnet/network", query: query)
    }

    /// Larpnet: the web /network sidebar for the home tab.
    func larpnetNetworkFilters() async throws -> NetworkFilters {
        try await send(path: "api/v1/larpnet/network/filters")
    }

    /// Larpnet: the user's own subviews of the Larpnet tab, their channels (`LarpnetSubviews.php`).
    func larpnetSubviews() async throws -> LarpnetSubviews {
        try await send(path: "api/v1/larpnet/subviews")
    }

    func hashtagTimeline(
        tag: String, maxId: String? = nil, sinceId: String? = nil, limit: Int = 40
    ) async throws -> Page<Status> {
        try await sendPaged(path: "api/v1/timelines/tag/\(tag)", query: pagingQuery(maxId: maxId, sinceId: sinceId, limit: limit))
    }

    // MARK: - Statuses

    func getStatus(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)")
    }

    func getContext(id: String) async throws -> StatusContext {
        try await send(path: "api/v1/statuses/\(id)/context")
    }

    func postStatus(
        status: String, inReplyToId: String? = nil, visibility: String = "public",
        spoilerText: String? = nil, sensitive: Bool? = nil, mediaIds: [String] = [],
        // Poll and media are mutually exclusive server-side; only ever send one. Local-only,
        // see `Poll`'s doc comment.
        pollOptions: [String] = [], pollMultiple: Bool? = nil, pollExpiresIn: Int? = nil
    ) async throws -> Status {
        var fields = ["status": status, "visibility": visibility]
        if let inReplyToId { fields["in_reply_to_id"] = inReplyToId }
        if let spoilerText { fields["spoiler_text"] = spoilerText }
        if let sensitive { fields["sensitive"] = sensitive ? "true" : "false" }
        if let pollMultiple { fields["poll[multiple]"] = pollMultiple ? "true" : "false" }
        if let pollExpiresIn { fields["poll[expires_in]"] = String(pollExpiresIn) }
        let request = try buildFormRequest(
            path: "api/v1/statuses", fields: fields,
            arrayFields: [("media_ids[]", mediaIds), ("poll[options][]", pollOptions)]
        )
        let (data, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(Status.self, from: data)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    func deleteStatus(id: String) async throws {
        let request = try buildRequest(path: "api/v1/statuses/\(id)", method: "DELETE")
        _ = try await perform(request)
    }

    /// `GET /api/v1/lists` also returns non-numeric pseudo-lists (Mastodon "channels") that
    /// aren't real circles -- see `FriendicaCircle`'s doc comment. Filtered out here so every caller gets
    /// a clean "can actually post to this" list.
    func circles() async throws -> [FriendicaCircle] {
        let all: [FriendicaCircle] = try await send(path: "api/v1/lists")
        return all.filter { Int($0.id) != nil }
    }

    /// Posts to a specific audience of individual accounts and/or circles, mixed freely --
    /// something the standard `POST /api/v1/statuses` `visibility` field can't do (it only takes
    /// a single circle id, not a combination of circles and individual people). Goes through
    /// Friendica's legacy Twitter-compatible `POST /api/statuses/update` instead, which accepts
    /// `contact_allow[]`/`circle_allow[]` directly (confirmed live: both plain account ids and
    /// circle ids from `circles()` work unmodified, no separate internal-id lookup needed).
    ///
    /// Two real capability losses versus `postStatus`, both because this legacy endpoint doesn't
    /// support them at all -- confirmed against the server source, not assumed:
    ///  - No `sensitive` flag. `title` (content warning) still works and round-trips to
    ///    `spoiler_text` correctly.
    ///  - No media: `media_ids` here means Friendica's internal `photo.id`, not the
    ///    `api/v1/media`-issued `MediaAttachment.id` this app's upload flow produces -- those are
    ///    different id spaces, so passing our media ids through would silently attach nothing (or
    ///    someone else's photo). Callers must not offer media pickers for a custom-audience post.
    ///
    /// The endpoint itself returns a legacy Twitter-shaped status object, not a Mastodon one, so
    /// this only pulls the new post's numeric id out of that response and re-fetches it through
    /// the normal `getStatus(id:)` to hand callers back a proper `Status`.
    func postStatusWithACL(
        status: String, title: String? = nil, inReplyToId: String? = nil,
        contactIds: [String], circleIds: [String]
    ) async throws -> Status {
        var fields = ["status": status]
        if let title { fields["title"] = title }
        if let inReplyToId { fields["in_reply_to_status_id"] = inReplyToId }
        let request = try buildFormRequest(
            path: "api/statuses/update", fields: fields,
            arrayFields: [("contact_allow[]", contactIds), ("circle_allow[]", circleIds)]
        )
        let (data, _) = try await perform(request)
        let newId: Int
        do {
            newId = try FriendicaJSON.decoder.decode(LegacyStatusIdEnvelope.self, from: data).id
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
        return try await getStatus(id: String(newId))
    }

    private struct LegacyStatusIdEnvelope: Decodable {
        let id: Int
    }

    func favourite(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/favourite", method: "POST")
    }

    func unfavourite(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/unfavourite", method: "POST")
    }

    func reblog(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/reblog", method: "POST")
    }

    func unreblog(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/unreblog", method: "POST")
    }

    func bookmark(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/bookmark", method: "POST")
    }

    func unbookmark(id: String) async throws -> Status {
        try await send(path: "api/v1/statuses/\(id)/unbookmark", method: "POST")
    }

    // MARK: - Polls (local voting/creation only, not federated -- see `Poll`'s doc comment)

    func getPoll(id: String) async throws -> Poll {
        try await send(path: "api/v1/polls/\(id)")
    }

    func votePoll(id: String, choices: [Int]) async throws -> Poll {
        let request = try buildFormRequest(
            path: "api/v1/polls/\(id)/votes", fields: [:],
            arrayField: ("choices[]", choices.map(String.init))
        )
        let (data, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(Poll.self, from: data)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    // MARK: - Conversations (DMs)
    //
    // GET/DELETE/read use the Mastodon-compatible `/api/v1/conversations` surface, which
    // reads/mutates Friendica's legacy `mail` table -- the same store the web UI's own
    // Messages uses. There is no Mastodon-API endpoint to *send* into that store
    // (`POST /api/v1/statuses?visibility=direct` is a fully separate, disconnected mechanism),
    // so sending and fetching one conversation's full message history go through the
    // Twitter-compat `/api/direct_messages` endpoints instead, which read/write the same
    // `mail` rows. Both surfaces share the same OAuth Bearer auth. Direct port of Android's
    // `FriendicaApi.kt` Conversations section -- see its doc comment for the full rationale.

    func conversations(maxId: String? = nil) async throws -> Page<Conversation> {
        var query: [URLQueryItem] = []
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/v1/conversations", query: query)
    }

    func markConversationRead(id: String) async throws -> Conversation {
        try await send(path: "api/v1/conversations/\(id)/read", method: "POST")
    }

    func deleteConversation(id: String) async throws {
        let request = try buildRequest(path: "api/v1/conversations/\(id)", method: "DELETE")
        _ = try await perform(request)
    }

    /// All messages exchanged with one contact (both directions), newest first,
    /// Link-header paginated.
    func directMessages(profileUrl: String, count: Int = 40, maxId: String? = nil) async throws -> Page<DirectMessage> {
        var query = [
            URLQueryItem(name: "profileurl", value: profileUrl),
            URLQueryItem(name: "count", value: String(count)),
        ]
        if let maxId { query.append(URLQueryItem(name: "max_id", value: maxId)) }
        return try await sendPaged(path: "api/direct_messages/all.json", query: query)
    }

    enum SendDirectMessageResult {
        case sent(DirectMessage)
        /// `NewDM.php`'s early guard only checks for `screen_name`/`user_id`, never
        /// `profileurl` -- and a failed send comes back as HTTP 200 with `{"error": N}` in the
        /// body, not a non-2xx status, so this must be checked explicitly rather than relying
        /// on `perform`'s status-code handling. Matches Android's documented workaround.
        case failed(errorCode: Int)
    }

    private struct DirectMessageErrorEnvelope: Decodable {
        let error: Int
    }

    func sendDirectMessage(screenName: String, text: String) async throws -> SendDirectMessageResult {
        let request = try buildFormRequest(
            path: "api/direct_messages/new.json",
            fields: ["screen_name": screenName, "text": text]
        )
        let (data, _) = try await perform(request)
        if let envelope = try? FriendicaJSON.decoder.decode(DirectMessageErrorEnvelope.self, from: data) {
            return .failed(errorCode: envelope.error)
        }
        do {
            return .sent(try FriendicaJSON.decoder.decode(DirectMessage.self, from: data))
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    // MARK: - Matrix chat

    /// `POST /larpnet_matrix` -- the `larpnet_matrix` addon's native-app identity endpoint
    /// (`larpnet_matrix_post()`). Any valid app token works, same trust level as reading the
    /// user's own timeline. Returns a short-lived (60s) JWT the caller trades at the returned
    /// homeserver's `/login` for a real Matrix session -- see `MatrixClientStore`.
    func matrixLogin() async throws -> MatrixLoginResponse {
        try await send(path: "larpnet_matrix", method: "POST")
    }

    /// `POST /larpnet_matrix/encryption` (`larpnet_matrix_encryption_endpoint()`) -- `action`
    /// is `get`, `confirm`, `set_private` or `prepare_standard`. See `MatrixEncryptionInfo`.
    func matrixEncryption(action: String) async throws -> MatrixEncryptionInfo {
        try await send(path: "larpnet_matrix/encryption", method: "POST", query: [URLQueryItem(name: "action", value: action)])
    }

    /// `POST /larpnet_matrix/mute` (`larpnet_matrix_mute_endpoint()`) -- the shared per-room mute
    /// the web and Android clients use too: a Matrix push rule written server-side, so a timed
    /// mute also ends with no client running. `action` is `list`, `mute` (with `untilMillis`, or
    /// none for permanent) or `unmute`.
    func matrixMute(action: String, roomId: String? = nil, untilMillis: Int64? = nil) async throws -> MatrixMutesResponse {
        var query = [URLQueryItem(name: "action", value: action)]
        if let roomId { query.append(URLQueryItem(name: "room_id", value: roomId)) }
        if let untilMillis { query.append(URLQueryItem(name: "until", value: String(untilMillis))) }
        return try await send(path: "larpnet_matrix/mute", method: "POST", query: query)
    }

    // MARK: - Classic notification push (APNs)

    /// `POST /larpnet_apns` -- the `larpnet_apns` addon's device-token registration endpoint,
    /// the iOS counterpart of Android's FCM registration. Separate from Matrix chat's own
    /// pusher registration (`MatrixClientStore.registerPusher`, which talks to Synapse
    /// directly) -- this is for classic Friendica notifications (likes, comments, follows,
    /// DMs), which have no encryption/content restriction, so the real title/body goes
    /// straight to Apple server-side.
    func registerApnsToken(_ token: String) async throws {
        _ = try await perform(buildFormRequest(path: "larpnet_apns", fields: ["token": token]))
    }

    func unregisterApnsToken(_ token: String) async throws {
        _ = try await perform(buildFormRequest(path: "larpnet_apns", fields: ["token": token, "unregister": "1"]))
    }

    // MARK: - Media

    /// Uploads the avatar via Friendica's legacy Twitter-compatible
    /// `POST api/account/update_profile_image`, **not** the Mastodon-API
    /// `PATCH api/v1/accounts/update_credentials` (confirmed live: that endpoint accepted the
    /// multipart request and returned 200 with no error, but the avatar never actually changed
    /// server-side -- didn't persist when checked via the web UI). Root cause, confirmed against
    /// Friendica's own source: `UpdateCredentials.php`'s `avatar` field goes through Friendica's
    /// own hand-rolled multipart-over-PATCH parser (`HTTPInputData`, needed since PHP doesn't
    /// natively populate `$_FILES` for non-POST methods) -- and even if that parsing fails,
    /// `Photo::uploadAvatar`'s return value is discarded uninspected by the caller, so a failure
    /// there is silently invisible to the client. `UpdateProfileImage.php`, by contrast, reads
    /// `$_FILES['image']` directly -- PHP's native superglobal, populated automatically by the
    /// runtime for any real POST multipart/form-data request, no custom parser involved at all --
    /// and it actually throws a real error (`InternalServerErrorException`) if the upload fails,
    /// rather than silently no-op'ing.
    ///
    /// Returns a legacy Twitter-shaped user object, not a Mastodon `Account`, so this re-fetches
    /// via `verifyCredentials()` afterward for a clean typed result -- the same
    /// upload-then-refetch shape `postStatusWithACL` already uses for its own legacy-endpoint
    /// response.
    func uploadAvatarImage(data: Data, mimeType: String, filename: String) async throws -> Account {
        let files = [MultipartFile(fieldName: "image", filename: filename, mimeType: mimeType, data: data)]
        let request = try buildMultipartRequest(path: "api/account/update_profile_image", files: files)
        _ = try await perform(request)
        return try await verifyCredentials()
    }

    func uploadMedia(data: Data, mimeType: String, filename: String, description: String? = nil) async throws -> MediaAttachment {
        var fields: [String: String] = [:]
        if let description { fields["description"] = description }
        let files = [MultipartFile(fieldName: "file", filename: filename, mimeType: mimeType, data: data)]
        let request = try buildMultipartRequest(path: "api/v1/media", fields: fields, files: files)
        let (responseData, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(MediaAttachment.self, from: responseData)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    // MARK: - Request plumbing

    private struct MultipartFile {
        let fieldName: String
        let filename: String
        let mimeType: String
        let data: Data
    }

    /// Shared multipart/form-data body builder -- originally `uploadMedia`'s own inline
    /// implementation, generalized to also carry `updateCredentials`'s avatar and
    /// `uploadPhoto`'s image, since all three need the same boundary/`Content-Disposition`
    /// machinery, just with a different mix of text fields and file parts.
    private func buildMultipartRequest(
        path: String, method: String = "POST", fields: [String: String] = [:], files: [MultipartFile] = []
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw NetworkError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        guard let token = currentToken else { throw NetworkError.notLoggedIn }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let boundary = "larpnet-ios-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        for (name, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        for file in files {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append(
                "Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.filename)\"\r\n"
                    .data(using: .utf8)!
            )
            body.append("Content-Type: \(file.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(file.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
        return request
    }

    private func pagingQuery(maxId: String?, sinceId: String?, limit: Int) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let maxId { items.append(URLQueryItem(name: "max_id", value: maxId)) }
        if let sinceId { items.append(URLQueryItem(name: "since_id", value: sinceId)) }
        return items
    }

    private func buildRequest(path: String, method: String = "GET", query: [URLQueryItem] = []) throws -> URLRequest {
        guard var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw NetworkError.invalidURL
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw NetworkError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        guard let token = currentToken else { throw NetworkError.notLoggedIn }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func buildFormRequest(
        path: String, fields: [String: String], arrayField: (name: String, values: [String])? = nil,
        arrayFields: [(name: String, values: [String])] = [], method: String = "POST"
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw NetworkError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        guard let token = currentToken else { throw NetworkError.notLoggedIn }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        var pairs = fields.map { key, value in "\(percentEncode(key))=\(percentEncode(value))" }
        for field in (arrayField.map { [$0] } ?? []) + arrayFields {
            pairs += field.values.map { "\(percentEncode(field.name))=\(percentEncode($0))" }
        }
        request.httpBody = pairs.joined(separator: "&").data(using: .utf8)
        return request
    }

    private func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private var currentToken: String? {
        asPerson ? tokenStore.accessToken : tokenStore.apiToken
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NetworkError.network(underlying: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NetworkError.network(underlying: "no HTTP response")
        }
        if http.statusCode == 403, String(data: data, encoding: .utf8)?.contains("insufficient_scope") == true {
            throw NetworkError.insufficientScope
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            forceLogoutContinuation.yield(())
            throw NetworkError.auth
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NetworkError.http(status: http.statusCode, body: String(data: data, encoding: .utf8))
        }
        return (data, http)
    }

    private func send<T: Decodable>(path: String, method: String = "GET", query: [URLQueryItem] = []) async throws -> T {
        let request = try buildRequest(path: path, method: method, query: query)
        let (data, _) = try await perform(request)
        do {
            return try FriendicaJSON.decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
    }

    private func sendPaged<T: Decodable & HasID>(path: String, query: [URLQueryItem] = []) async throws -> Page<T> {
        let request = try buildRequest(path: path, query: query)
        let (data, http) = try await perform(request)
        let items: [T]
        do {
            items = try FriendicaJSON.decoder.decode(LossyArray<T>.self, from: data).elements
        } catch {
            throw NetworkError.parse(underlying: String(describing: error))
        }
        return LinkHeaderPaging.page(items: items, response: http)
    }
}
