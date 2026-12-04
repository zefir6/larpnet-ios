import Foundation

/// Direct port of Android's `ui/profile/ProfileViewModel.kt`: own account (`accountId == nil`)
/// or another account's profile, header + statuses list, follow/unfollow,
/// favourite/reblog/bookmark/delete on posts.
@MainActor
@Observable
final class ProfileViewModel {
    private(set) var account: Account?
    private(set) var relationship: Relationship?
    /// Nil until loaded, or when the server is too old for it (then nothing extra shows).
    private(set) var details: ProfileDetails?
    private(set) var statuses: [Status] = []
    private(set) var isLoading = false
    var errorMessage: String?

    let accountId: String?
    let isOwnProfile: Bool
    private let appContainer: AppContainer
    private var nextMaxId: String?

    /// `statuses` filtered against the hidden/blocked local post-id sets, computed so an
    /// unhide/unblock from the management screens reflects immediately -- same approach as
    /// `TimelineViewModel.visibleStatuses`.
    var visibleStatuses: [Status] {
        let excluded = appContainer.hiddenPostsStore.idSet.union(appContainer.blockedPostsStore.idSet)
        return statuses.filter { !excluded.contains($0.id) && !(($0.reblog?.id).map(excluded.contains) ?? false) }
    }

    init(accountId: String?, appContainer: AppContainer) {
        self.accountId = accountId
        self.isOwnProfile = accountId == nil
        self.appContainer = appContainer
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let api = try appContainer.friendicaAPI()
            let resolvedAccount: Account
            if let accountId {
                resolvedAccount = try await api.getAccount(id: accountId)
            } else {
                resolvedAccount = try await api.verifyCredentials()
                appContainer.currentAccountStore.set(resolvedAccount.id)
            }
            account = resolvedAccount
            // Extra profile data: never fails the screen.
            Task { [weak self] in
                if let details = try? await api.profileDetails(id: resolvedAccount.id) {
                    self?.details = details
                }
            }
            let page = try await api.getAccountStatuses(id: resolvedAccount.id)
            statuses = page.items
            nextMaxId = page.nextMaxId
            if !isOwnProfile {
                relationship = try await api.relationships(ids: [resolvedAccount.id]).first
            }
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func loadMore() async {
        guard let maxId = nextMaxId, let account else { return }
        do {
            let page = try await appContainer.friendicaAPI().getAccountStatuses(id: account.id, maxId: maxId)
            statuses.append(contentsOf: page.items)
            nextMaxId = page.nextMaxId
        } catch {
            errorMessage = String(describing: error)
        }
    }

    /// A pending request (locked account, not yet approved) must unfollow to cancel it, not
    /// follow again -- `following == false` is true in both the "not following" and "requested"
    /// states, so `requested` has to be checked too, matching Android's `toggleFollow`.
    func toggleFollow() {
        guard let account else { return }
        let shouldFollow = relationship?.following != true && relationship?.requested != true
        var updatedRelationship = relationship ?? Relationship(id: account.id)
        updatedRelationship.following = shouldFollow && !account.locked
        updatedRelationship.requested = shouldFollow && account.locked
        relationship = updatedRelationship
        Task {
            let api = try? appContainer.friendicaAPI()
            let updated = try? await (shouldFollow ? api?.follow(id: account.id) : api?.unfollow(id: account.id))
            if let updated { relationship = updated }
        }
    }

    /// Takes an `id`, not a `Status` snapshot -- see `TimelineViewModel`'s toggle methods for
    /// why (a stale caller-captured `Status` can't be trusted to reflect the just-toggled
    /// state).
    func toggleFavourite(id: String) {
        guard let wasFavourited = currentStatus(id: id)?.favourited else { return }
        apply(id: id) { $0.favourited.toggle(); $0.favouritesCount += $0.favourited ? 1 : -1 }
        Task {
            let api = try? appContainer.friendicaAPI()
            let updated = try? await (wasFavourited ? api?.unfavourite(id: id) : api?.favourite(id: id))
            if let updated { replace(with: updated) }
        }
    }

    func toggleReblog(id: String) {
        guard let wasReblogged = currentStatus(id: id)?.reblogged else { return }
        apply(id: id) { $0.reblogged.toggle(); $0.reblogsCount += $0.reblogged ? 1 : -1 }
        Task {
            let api = try? appContainer.friendicaAPI()
            let updated = try? await (wasReblogged ? api?.unreblog(id: id) : api?.reblog(id: id))
            if let updated { replace(with: updated) }
        }
    }

    func toggleBookmark(id: String) {
        guard let wasBookmarked = currentStatus(id: id)?.bookmarked else { return }
        apply(id: id) { $0.bookmarked.toggle() }
        Task {
            let api = try? appContainer.friendicaAPI()
            let updated = try? await (wasBookmarked ? api?.unbookmark(id: id) : api?.bookmark(id: id))
            if let updated { replace(with: updated) }
        }
    }

    /// Local-only (see `Poll`'s doc comment). Waits for the server's tally rather than
    /// optimistically updating -- see `TimelineViewModel.votePoll`'s doc comment.
    func votePoll(statusId: String, choices: [Int]) {
        guard let pollId = currentStatus(id: statusId)?.poll?.id else { return }
        Task {
            let api = try? appContainer.friendicaAPI()
            guard let poll = try? await api?.votePoll(id: pollId, choices: choices) else { return }
            apply(id: statusId) { $0.poll = poll }
        }
    }

    func delete(_ status: Status) {
        statuses.removeAll { $0.id == status.id }
        Task { try? await appContainer.friendicaAPI().deleteStatus(id: status.id) }
    }

    /// Local-only removal of every post by `accountId` -- called right after blocking that
    /// account so their other already-loaded posts disappear immediately. The `block(id:)`
    /// network call itself is fired separately by the caller.
    func removeStatuses(byAccount accountId: String) {
        statuses.removeAll { $0.account.id == accountId || $0.reblog?.account.id == accountId }
    }

    /// See `TimelineViewModel.apply` -- `id` is the unwrapped status's id, but `statuses` holds
    /// top-level entries whose id differs from a boost's wrapped `reblog.id`.
    private func currentStatus(id: String) -> Status? {
        guard let entry = statuses.first(where: { $0.id == id || $0.reblog?.id == id }) else { return nil }
        return entry.id == id ? entry : entry.reblog
    }

    private func apply(id: String, _ mutate: (inout Status) -> Void) {
        guard let index = statuses.firstIndex(where: { $0.id == id || $0.reblog?.id == id }) else { return }
        if statuses[index].id == id {
            mutate(&statuses[index])
        } else if var reblog = statuses[index].reblog {
            mutate(&reblog)
            statuses[index].reblog = reblog
        }
    }

    private func replace(with status: Status) {
        guard let index = statuses.firstIndex(where: { $0.id == status.id || $0.reblog?.id == status.id }) else { return }
        if statuses[index].id == status.id {
            statuses[index] = status
        } else {
            statuses[index].reblog = status
        }
    }
}
