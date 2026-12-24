import Foundation

/// Direct port of Android's `ui/login/LoginViewModel.kt`'s state machine, minus the
/// `ON_RESUME`-based "recover from backing out of the browser" workaround Android needed --
/// `ASWebAuthenticationSession`'s completion handler fires on cancel too (as
/// `OAuthFlow.OAuthError.cancelled`), so there's no equivalent "stuck on Opening browser..."
/// failure mode to guard against here.
enum LoginUIState: Equatable {
    case idle
    case awaitingBrowser
    case exchangingToken
    case error(String)
    case loggedIn
}

@MainActor
@Observable
final class LoginViewModel {
    private(set) var uiState: LoginUIState = .idle
    /// "google" / "apple" offered by the server's web login, for the hint under the login
    /// button. Empty (no hint) until known, and when the server has none or can't be asked.
    private(set) var ssoProviders: [String] = []

    private let oAuthFlow: OAuthFlow
    private let tokenStore: TokenStore
    private let authAPIFactory: (URL) -> AuthAPI

    init(oAuthFlow: OAuthFlow, tokenStore: TokenStore, authAPIFactory: @escaping (URL) -> AuthAPI) {
        self.oAuthFlow = oAuthFlow
        self.tokenStore = tokenStore
        self.authAPIFactory = authAPIFactory
    }

    func loadSsoProviders() async {
        guard let baseURL = InstanceURL.normalize(tokenStore.preferredInstance) else { return }
        let providers = (try? await authAPIFactory(baseURL).ssoProviders()) ?? []
        ssoProviders = providers.filter { $0 == "google" || $0 == "apple" }
    }

    var ssoHint: String? {
        switch (ssoProviders.contains("google"), ssoProviders.contains("apple")) {
        case (true, true):
            return String(localized: "Have a Google or Apple account? Log in with it – if you don't have a Larpnet account yet, one is created right away.")
        case (true, false):
            return String(localized: "Have a Google account? Log in with it – if you don't have a Larpnet account yet, one is created right away.")
        case (false, true):
            return String(localized: "Have an Apple account? Log in with it – if you don't have a Larpnet account yet, one is created right away.")
        case (false, false):
            return nil
        }
    }

    func login() {
        guard uiState != .awaitingBrowser, uiState != .exchangingToken else { return }
        // Read fresh at the moment of the tap, not cached at init -- the only way to change
        // this is the iOS Settings app's "Larpnet" page (see `Settings.bundle/Root.plist`),
        // which the user could easily have visited *while this screen sat backgrounded*, so
        // caching it earlier risks logging into a stale instance.
        let instance = tokenStore.preferredInstance
        uiState = .awaitingBrowser
        Task {
            do {
                try await oAuthFlow.login(instanceInput: instance)
                tokenStore.preferredInstance = instance.trimmingCharacters(in: .whitespacesAndNewlines)
                uiState = .exchangingToken
                uiState = .loggedIn
            } catch OAuthFlow.OAuthError.cancelled {
                uiState = .idle
            } catch OAuthFlow.OAuthError.couldNotStart {
                uiState = .error(String(localized: "Couldn't open the login page. Try again."))
            } catch {
                uiState = .error(String(describing: error))
            }
        }
    }
}
