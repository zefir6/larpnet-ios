import Foundation

/// An in-app registration that waits for admin approval. The server handed the app a one-time
/// claim (`TokenStore.registrationClaim`); once an admin approves the account, the claim is
/// traded for this app's access token, so the person is logged in without the browser.
enum PendingRegistration {
    enum Outcome: Equatable {
        /// Approved: the token is stored, the app is logged in.
        case loggedIn
        /// Not approved yet.
        case waiting
        /// No claim, or the server no longer knows it (denied, expired, used).
        case none
        /// Couldn't reach the server.
        case failed
    }

    @MainActor
    static func check(appContainer: AppContainer) async -> Outcome {
        let store = appContainer.tokenStore
        guard let claim = store.registrationClaim else { return .none }
        guard let base = store.instanceBaseURL, let baseURL = URL(string: base),
              let clientId = store.clientId, let clientSecret = store.clientSecret else {
            store.registrationClaim = nil
            return .none
        }
        do {
            let result = try await appContainer.registrationAPI(baseURL: baseURL).claim(
                clientId: clientId, clientSecret: clientSecret, claim: claim
            )
            if let token = result.accessToken, !token.isEmpty {
                store.accessToken = token
                store.registrationClaim = nil
                return .loggedIn
            }
            return .waiting
        } catch let failure as RegistrationAPI.Failure where failure.status == 410 || failure.status == 401 {
            store.registrationClaim = nil
            return .none
        } catch {
            return .failed
        }
    }
}
