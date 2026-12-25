import SwiftUI

struct LoginView: View {
    @State private var viewModel: LoginViewModel
    @State private var showsRegistration = false
    /// Set by the registration sheet's "Log in": the browser login starts only once the sheet
    /// is fully gone, because iOS won't present the login page while a sheet is dismissing.
    @State private var logInAfterRegistration = false
    /// An in-app registration waits for approval (`PendingRegistration`).
    @State private var waitsForApproval = false
    @State private var checkingApproval = false
    @Environment(\.scenePhase) private var scenePhase
    private let appContainer: AppContainer
    let onLoggedIn: () -> Void

    init(appContainer: AppContainer, onLoggedIn: @escaping () -> Void) {
        _viewModel = State(initialValue: LoginViewModel(
            oAuthFlow: appContainer.oAuthFlow, tokenStore: appContainer.tokenStore,
            authAPIFactory: appContainer.authAPI(baseURL:)
        ))
        self.appContainer = appContainer
        self.onLoggedIn = onLoggedIn
    }

    /// Trades the pending registration's claim for a token once the account is approved.
    private func checkApproval() {
        waitsForApproval = appContainer.tokenStore.registrationClaim != nil
        guard waitsForApproval, !checkingApproval, !showsRegistration else { return }
        checkingApproval = true
        Task {
            let outcome = await PendingRegistration.check(appContainer: appContainer)
            checkingApproval = false
            waitsForApproval = appContainer.tokenStore.registrationClaim != nil
            if outcome == .loggedIn { onLoggedIn() }
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Larpnet")
                .font(.custom(LarpnetTheme.FontName.bold, size: 34))
                .foregroundStyle(LarpnetTheme.navBar)

            switch viewModel.uiState {
            case .idle:
                if waitsForApproval {
                    Text("Your new account waits for approval by an admin. You'll be logged in here as soon as it's approved.")
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    Button {
                        checkApproval()
                    } label: {
                        if checkingApproval { ProgressView() } else { Text("Check now") }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LarpnetTheme.navBar)
                    .disabled(checkingApproval)
                    .padding(.bottom, 24)
                }
                Button("Log in") { viewModel.login() }
                    .buttonStyle(.borderedProminent)
                    .tint(LarpnetTheme.navBar)
                if let hint = viewModel.ssoHint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                }
                Text("Don't have an account yet?")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 24)
                Button("Create account") { showsRegistration = true }
                    .buttonStyle(.bordered)
                    .tint(LarpnetTheme.navBar)
            case .awaitingBrowser, .exchangingToken:
                ProgressView("Opening browser…")
            case .error(let message):
                Text(message)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("Try again") { viewModel.login() }
                    .buttonStyle(.borderedProminent)
                    .tint(LarpnetTheme.navBar)
            case .loggedIn:
                ProgressView()
            }
            Spacer()
        }
        .sheet(isPresented: $showsRegistration, onDismiss: {
            if logInAfterRegistration {
                logInAfterRegistration = false
                viewModel.login()
            }
        }) {
            RegisterView(
                appContainer: appContainer,
                onLoggedIn: {
                    showsRegistration = false
                    onLoggedIn()
                },
                onLogIn: {
                    logInAfterRegistration = true
                    showsRegistration = false
                }
            )
        }
        .task { checkApproval() }
        .task { await viewModel.loadSsoProviders() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkApproval() }
        }
        .onChange(of: showsRegistration) { _, shown in
            if !shown { waitsForApproval = appContainer.tokenStore.registrationClaim != nil }
        }
        .onChange(of: viewModel.uiState) { _, newValue in
            if newValue == .loggedIn { onLoggedIn() }
        }
        // iPad: the form stays phone-width in the middle instead of stretching across.
        .frame(maxWidth: ReadableLayout.formMaxWidth)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LarpnetTheme.pageBackground)
    }
}
