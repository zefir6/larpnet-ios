import Foundation

/// The person's groups and pages, and acting as one of them. While acting, `TokenStore`'s
/// `actingAccessToken` is the group's or page's token: ordinary API calls (timelines, posting,
/// its profile, member requests in Contacts) go out as it, while chat, push registration and
/// the notification extension stay on the person's own token (`AppContainer.personAPI()`).
/// `RootView` is rebuilt (`.id(actingAs?.uid)`) whenever this changes.
@MainActor
@Observable
final class LinkedAccountsStore {
    private(set) var accounts: [LinkedAccount] = []
    private(set) var actingAs: LinkedAccount?
    private(set) var isLoading = false
    var errorMessage: String?

    private let tokenStore: TokenStore
    private let personAPI: () throws -> FriendicaAPIClient
    private let currentAccountStore: CurrentAccountStore

    init(tokenStore: TokenStore, personAPI: @escaping () throws -> FriendicaAPIClient, currentAccountStore: CurrentAccountStore) {
        self.tokenStore = tokenStore
        self.personAPI = personAPI
        self.currentAccountStore = currentAccountStore
        if tokenStore.actingAccessToken != nil,
           let json = tokenStore.actingAccountJSON?.data(using: .utf8) {
            actingAs = try? JSONDecoder().decode(LinkedAccount.self, from: json)
        }
        if actingAs == nil { clearActing() }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            accounts = try await personAPI().linkedAccounts()
            errorMessage = nil
        } catch {
            errorMessage = Self.message(for: error, fallback: String(localized: "Couldn't load your groups and pages."))
        }
    }

    /// Returns the new group or page, or nil with `errorMessage` set.
    func create(displayName: String, username: String, kind: LinkedAccount.Kind) async -> LinkedAccount? {
        do {
            let account = try await personAPI().createLinkedAccount(
                displayName: displayName.trimmingCharacters(in: .whitespaces),
                username: username.lowercased(), type: kind.rawValue
            )
            errorMessage = nil
            accounts.append(account)
            accounts.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            return account
        } catch {
            errorMessage = Self.message(for: error, fallback: String(localized: "Couldn't create it. Try again."))
            return nil
        }
    }

    func actAs(_ account: LinkedAccount) async {
        do {
            let token = try await personAPI().linkedAccountToken(uid: account.uid)
            tokenStore.actingAccessToken = token.accessToken
            tokenStore.actingAccountJSON = String(data: try JSONEncoder().encode(account), encoding: .utf8)
            currentAccountStore.set(token.accountId)
            errorMessage = nil
            actingAs = account
        } catch {
            errorMessage = Self.message(for: error, fallback: String(localized: "Couldn't switch. Try again."))
        }
    }

    /// Back to the person's own account; the person's id comes back from `verifyCredentials`.
    func actAsMe() async {
        clearActing()
        actingAs = nil
        if let me = try? await personAPI().verifyCredentials() {
            currentAccountStore.set(me.id)
        }
    }

    /// On logout (`TokenStore.clear()` drops the tokens too).
    func reset() {
        accounts = []
        actingAs = nil
    }

    private func clearActing() {
        tokenStore.actingAccessToken = nil
        tokenStore.actingAccountJSON = nil
    }

    /// The server's `error_description` when it sent one (name taken, too short, ...).
    private static func message(for error: Error, fallback: String) -> String {
        if case let NetworkError.http(_, body) = error,
           let data = body?.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let description = json["error_description"] as? String, !description.isEmpty {
            return description
        }
        return fallback
    }
}
