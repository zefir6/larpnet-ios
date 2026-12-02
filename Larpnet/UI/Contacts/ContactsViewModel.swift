import Foundation

/// Segmented view of the logged-in account's connections: pending incoming follow requests
/// (default/first segment -- "requests on top"), people you follow, people who follow you, and
/// people who follow you but you don't follow back. Each segment keeps its own independent
/// pagination state (`SegmentState`) so switching segments doesn't discard progress. "Not
/// following back" has no dedicated endpoint -- it's a client-side filter over the Followers
/// segment's already-loaded page, cross-referenced against `relationshipsByAccountId`.
@MainActor
@Observable
final class ContactsViewModel {
    enum Filter: String, CaseIterable, Identifiable {
        /// The local directory (everyone on Larpnet but you).
        case everyone
        case following, followers
        /// Followed by the people you follow, and not by you yet.
        case suggested
        case requests, notFollowingBack

        var id: String { rawValue }

        var label: String {
            switch self {
            case .everyone: String(localized: "Everyone")
            case .requests: String(localized: "Requests")
            case .following: String(localized: "Following")
            case .followers: String(localized: "Followers")
            case .suggested: String(localized: "Friends of friends")
            case .notFollowingBack: String(localized: "Not following back")
            }
        }

        /// The Users tab: everything, everyone first.
        static let people: [Filter] = [.everyone, .following, .followers, .suggested, .requests, .notFollowingBack]
        /// The Contacts screen (More): your own connections, requests first.
        static let contacts: [Filter] = [.requests, .following, .followers, .notFollowingBack]
    }

    private struct SegmentState {
        var accounts: [Account] = []
        var nextMaxId: String?
        var isLoading = false
        var isLoadingMore = false
        var loadedOnce = false
    }

    var selectedFilter: Filter
    private(set) var relationshipsByAccountId: [String: Relationship] = [:]
    /// For "Friends of friends": who among the people you follow follows each suggestion.
    private(set) var suggestedVia: [String: [String]] = [:]
    /// Pending follow requests, loaded up front so the Users tab shows the Requests chip only
    /// when there are any.
    private(set) var requestCount = 0
    var errorMessage: String?

    private let appContainer: AppContainer
    private var segments: [Filter: SegmentState] = [:]

    init(appContainer: AppContainer, initialFilter: Filter = .requests) {
        self.appContainer = appContainer
        self.selectedFilter = initialFilter
    }

    var accounts: [Account] {
        let own = appContainer.currentAccountStore.accountId
        let list: [Account]
        switch selectedFilter {
        case .notFollowingBack:
            list = (segments[.followers]?.accounts ?? [])
                .filter { relationshipsByAccountId[$0.id]?.following != true }
        default:
            list = segments[selectedFilter]?.accounts ?? []
        }
        // You aren't someone to find or follow.
        return list.filter { $0.id != own }
    }

    func loadRequestCount() async {
        guard let api = try? appContainer.friendicaAPI(),
              let page = try? await api.followRequests(maxId: nil) else { return }
        requestCount = page.items.count
        if segments[.requests]?.loadedOnce != true {
            segments[.requests] = SegmentState(accounts: page.items, nextMaxId: page.nextMaxId, loadedOnce: true)
        }
    }

    var isLoading: Bool { segments[backingFilter]?.isLoading ?? false }
    var isLoadingMore: Bool { segments[backingFilter]?.isLoadingMore ?? false }

    /// "Not following back" rides on the Followers segment's data -- there's no separate endpoint.
    private var backingFilter: Filter {
        selectedFilter == .notFollowingBack ? .followers : selectedFilter
    }

    func loadIfNeeded() async {
        let filter = backingFilter
        guard segments[filter]?.loadedOnce != true else { return }
        segments[filter, default: SegmentState()].isLoading = true
        await fetchPage(filter: filter, maxId: nil, append: false)
    }

    func loadMore() async {
        let filter = backingFilter
        guard let maxId = segments[filter]?.nextMaxId, segments[filter]?.isLoadingMore != true else { return }
        segments[filter, default: SegmentState()].isLoadingMore = true
        await fetchPage(filter: filter, maxId: maxId, append: true)
    }

    private func fetchPage(filter: Filter, maxId: String?, append: Bool) async {
        do {
            let api = try appContainer.friendicaAPI()
            let page = try await page(for: filter, api: api, maxId: maxId)
            if append {
                segments[filter, default: SegmentState()].accounts.append(contentsOf: page.items)
            } else {
                segments[filter, default: SegmentState()].accounts = page.items
            }
            segments[filter]?.nextMaxId = page.nextMaxId
            segments[filter]?.isLoading = false
            segments[filter]?.isLoadingMore = false
            segments[filter]?.loadedOnce = true
            if !page.items.isEmpty {
                let relationships = try await api.relationships(ids: page.items.map(\.id))
                for relationship in relationships {
                    relationshipsByAccountId[relationship.id] = relationship
                }
            }
            errorMessage = nil
        } catch {
            segments[filter]?.isLoading = false
            segments[filter]?.isLoadingMore = false
            errorMessage = String(describing: error)
        }
    }

    private func page(for filter: Filter, api: FriendicaAPIClient, maxId: String?) async throws -> Page<Account> {
        switch filter {
        case .everyone:
            // The directory pages by offset, not max_id: the offset rides in `nextMaxId`.
            let offset = Int(maxId ?? "") ?? 0
            let items = try await api.directory(offset: offset, limit: 40)
            return Page(items: items, nextMaxId: items.count < 40 ? nil : String(offset + items.count), prevMinId: nil)
        case .suggested:
            return Page(items: try await friendsOfFriends(api: api), nextMaxId: nil, prevMinId: nil)
        case .requests:
            return try await api.followRequests(maxId: maxId)
        case .following:
            guard let id = appContainer.currentAccountStore.accountId else {
                return Page(items: [], nextMaxId: nil, prevMinId: nil)
            }
            return try await api.following(id: id, maxId: maxId)
        case .followers, .notFollowingBack:
            guard let id = appContainer.currentAccountStore.accountId else {
                return Page(items: [], nextMaxId: nil, prevMinId: nil)
            }
            return try await api.followers(id: id, maxId: maxId)
        }
    }

    /// Who the people you follow follow, that you don't follow yet, most-followed first.
    /// Looks at up to 25 of your follows (one request each, run together).
    private func friendsOfFriends(api: FriendicaAPIClient) async throws -> [Account] {
        guard let own = appContainer.currentAccountStore.accountId else { return [] }
        var following: [Account] = []
        var maxId: String?
        repeat {
            let page = try await api.following(id: own, maxId: maxId)
            following.append(contentsOf: page.items)
            maxId = page.nextMaxId
        } while maxId != nil && following.count < 200
        let followingIds = Set(following.map(\.id))
        let sample = Array(following.filter { !$0.acct.contains("@") }.prefix(25))
        let theirs = await withTaskGroup(of: (Account, [Account]).self) { group in
            for friend in sample {
                group.addTask { (friend, (try? await api.following(id: friend.id, maxId: nil).items) ?? []) }
            }
            var all: [(Account, [Account])] = []
            for await result in group { all.append(result) }
            return all
        }
        var candidates: [String: Account] = [:]
        var via: [String: [String]] = [:]
        for (friend, accounts) in theirs {
            for account in accounts where account.id != own && !followingIds.contains(account.id) {
                candidates[account.id] = account
                via[account.id, default: []].append(friend.displayName.isEmpty ? friend.username : friend.displayName)
            }
        }
        suggestedVia = via
        return candidates.values.sorted {
            let (a, b) = (via[$0.id]?.count ?? 0, via[$1.id]?.count ?? 0)
            return a != b ? a > b : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    func unfollow(_ account: Account) {
        segments[.following]?.accounts.removeAll { $0.id == account.id }
        relationshipsByAccountId[account.id]?.following = false
        relationshipsByAccountId[account.id]?.requested = false
        Task {
            guard let api = try? appContainer.friendicaAPI() else { return }
            _ = try? await api.unfollow(id: account.id)
        }
    }

    func follow(_ account: Account) {
        Task {
            guard let api = try? appContainer.friendicaAPI() else { return }
            if let updated = try? await api.follow(id: account.id) {
                relationshipsByAccountId[account.id] = updated
            }
        }
    }

    func accept(_ account: Account) {
        removeRequest(account)
        Task {
            guard let api = try? appContainer.friendicaAPI() else { return }
            try? await FollowRequestActions.accept(account, api: api)
        }
    }

    func acceptAndFollowBack(_ account: Account) {
        removeRequest(account)
        Task {
            guard let api = try? appContainer.friendicaAPI() else { return }
            try? await FollowRequestActions.acceptAndFollowBack(account, api: api)
        }
    }

    func decline(_ account: Account) {
        removeRequest(account)
        Task {
            guard let api = try? appContainer.friendicaAPI() else { return }
            try? await FollowRequestActions.decline(account, api: api)
        }
    }

    private func removeRequest(_ account: Account) {
        segments[.requests]?.accounts.removeAll { $0.id == account.id }
        requestCount = max(0, requestCount - 1)
    }
}
