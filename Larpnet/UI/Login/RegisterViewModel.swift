import Foundation
import os

/// In-app account registration: form -> logged in (or "waits for approval"). Older servers
/// emailed a code first, which the `.code` step still handles. Port of Android's `ui/register/RegisterViewModel.kt`. The proof that the request
/// comes from this genuine app is App Attest (`AppAttestProvider`); without it the registration
/// is still sent and the server decides (it refuses by default, with `attestation_failed`).
@MainActor
@Observable
final class RegisterViewModel {
    enum Step: Equatable {
        case form
        case code(id: String, email: String, approvalRequired: Bool)
        case approvalPending
        /// Confirmed, but log in the normal way (link used, or no token for this app).
        case logIn
        /// Logged in (the token is stored): one more screen for the display name, which the
        /// form no longer asks for -- the server starts it out as the username.
        case displayName
        case loggedIn
    }

    struct Message: Equatable {
        let text: String
        var useWebsite = false
        var isInfo = false
    }

    private(set) var step: Step = .form
    private(set) var busy = false
    private(set) var message: Message?

    /// Asked on the `.displayName` step, after the account exists.
    var displayName = ""
    var username = ""
    var email = ""
    var password = ""
    var passwordRepeat = ""
    var reason = ""
    var code = ""

    private let appContainer: AppContainer
    private let logger = Logger(subsystem: "pl.larpnet.ios", category: "Registration")

    init(appContainer: AppContainer) {
        self.appContainer = appContainer
    }

    /// Same instance choice as the login screen (iOS Settings -> Larpnet can change it).
    var baseURL: URL? { InstanceURL.normalize(appContainer.tokenStore.preferredInstance) }

    var instanceHost: String { baseURL?.host() ?? "larpnet.pl" }

    var passwordsMatch: Bool { passwordRepeat.isEmpty || password == passwordRepeat }

    var canSubmit: Bool {
        !busy && !username.isEmpty
            && email.contains("@") && password.count >= 8 && password == passwordRepeat
    }

    var canConfirm: Bool { !busy && code.filter(\.isNumber).count == 6 }

    func submit() {
        guard canSubmit, let baseURL else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let app = try await appContainer.oAuthFlow.ensureAppRegistered(
                    baseURL: baseURL, authAPI: appContainer.authAPI(baseURL: baseURL)
                )
                let api = appContainer.registrationAPI(baseURL: baseURL)
                let challenge = try await api.challenge(clientId: app.clientId, clientSecret: app.clientSecret).challenge

                var fields = [
                    "client_id": app.clientId,
                    "client_secret": app.clientSecret,
                    "username": username,
                    "email": email.trimmingCharacters(in: .whitespaces),
                    "password": password,
                    "reason": reason.trimmingCharacters(in: .whitespacesAndNewlines),
                    // The terms were accepted on TermsGateView before this screen.
                    "agreement": "true",
                    "locale": Locale.preferredLanguages.first ?? "pl",
                    "platform": "ios",
                    "challenge": challenge,
                ]
                do {
                    let proof = try await AppAttestProvider.attest(challenge: challenge)
                    fields["attestation"] = proof.attestation
                    fields["key_id"] = proof.keyId
                } catch {
                    logger.warning("App Attest unavailable: \(String(describing: error), privacy: .public)")
                }

                let started = try await api.register(fields: fields)
                password = ""
                passwordRepeat = ""
                if let token = started.accessToken, !token.isEmpty {
                    appContainer.tokenStore.accessToken = token
                    step = .displayName
                } else if started.status == "approval_pending" {
                    // Kept until the account is approved; then PendingRegistration logs in.
                    appContainer.tokenStore.registrationClaim = started.claim
                    step = .approvalPending
                } else if started.status == "confirmed" {
                    step = .logIn
                } else {
                    step = .code(
                        id: started.id ?? "",
                        email: started.email ?? email,
                        approvalRequired: started.approvalRequired ?? false
                    )
                }
            } catch let failure as RegistrationAPI.Failure {
                message = Message(
                    text: failure.message ?? String(localized: "Couldn't create the account. Try again."),
                    useWebsite: failure.code == "attestation_failed"
                )
            } catch {
                message = Message(text: String(localized: "Couldn't create the account. Check your connection and try again."))
            }
        }
    }

    func confirm() {
        guard case .code(let id, _, _) = step, canConfirm, let baseURL,
              let clientId = appContainer.tokenStore.clientId,
              let clientSecret = appContainer.tokenStore.clientSecret else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let result = try await appContainer.registrationAPI(baseURL: baseURL).confirm(
                    clientId: clientId, clientSecret: clientSecret, id: id, code: code.filter(\.isNumber)
                )
                if result.status == "approval_pending" {
                    step = .approvalPending
                } else if let token = result.accessToken, !token.isEmpty {
                    appContainer.tokenStore.accessToken = token
                    step = .displayName
                } else {
                    step = .logIn
                }
            } catch let failure as RegistrationAPI.Failure {
                code = ""
                message = Message(text: failure.message ?? String(localized: "That didn't work. Try again."))
                if failure.status == 410 { step = .form }
            } catch {
                message = Message(text: String(localized: "Couldn't reach the server. Check your connection and try again."))
            }
        }
    }

    func resend() {
        guard case .code(let id, _, _) = step, let baseURL,
              let clientId = appContainer.tokenStore.clientId,
              let clientSecret = appContainer.tokenStore.clientSecret else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                _ = try await appContainer.registrationAPI(baseURL: baseURL).resend(
                    clientId: clientId, clientSecret: clientSecret, id: id
                )
                message = Message(text: String(localized: "We sent a new email. The previous code no longer works."), isInfo: true)
            } catch let failure as RegistrationAPI.Failure {
                message = Message(text: failure.message ?? String(localized: "Couldn't send the email. Try again later."))
            } catch {
                message = Message(text: String(localized: "Couldn't reach the server. Check your connection and try again."))
            }
        }
    }

    /// "Check now" on the waiting-for-approval step.
    func checkApproval() {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            switch await PendingRegistration.check(appContainer: appContainer) {
            case .loggedIn:
                step = .displayName
            case .waiting:
                message = Message(text: String(localized: "Not approved yet. We'll log you in as soon as it is."), isInfo: true)
            case .none:
                step = .logIn
            case .failed:
                message = Message(text: String(localized: "Couldn't reach the server. Check your connection and try again."))
            }
        }
    }

    var canSaveDisplayName: Bool { !busy && !displayName.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Saves the display name, then finishes. A failure isn't worth blocking on: the name can
    /// be changed in the profile any time, so it just goes on.
    func saveDisplayName() {
        let name = displayName.trimmingCharacters(in: .whitespaces)
        guard canSaveDisplayName else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await appContainer.friendicaAPI().updateCredentials(displayName: name)
            } catch {
                logger.warning("Saving the display name failed: \(String(describing: error), privacy: .public)")
            }
            step = .loggedIn
        }
    }

    func skipDisplayName() {
        step = .loggedIn
    }

    var hasClaim: Bool { appContainer.tokenStore.registrationClaim != nil }

    /// "I clicked the link in the email": confirmed -- log in the normal way, or wait for approval.
    func linkUsed() {
        guard case .code(_, _, let approvalRequired) = step else { return }
        step = approvalRequired ? .approvalPending : .logIn
    }
}
