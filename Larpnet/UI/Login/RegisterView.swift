import SwiftUI

/// In-app account registration, presented as a sheet from `LoginView`. See `RegisterViewModel`.
struct RegisterView: View {
    @State private var viewModel: RegisterViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let onLoggedIn: () -> Void
    /// Close the sheet and, once it's gone, start the normal browser login.
    let onLogIn: () -> Void

    init(appContainer: AppContainer, onLoggedIn: @escaping () -> Void, onLogIn: @escaping () -> Void) {
        _viewModel = State(initialValue: RegisterViewModel(appContainer: appContainer))
        self.onLoggedIn = onLoggedIn
        self.onLogIn = onLogIn
    }

    var body: some View {
        NavigationStack {
            Form {
                if let message = viewModel.message {
                    Section {
                        Text(message.text)
                            .foregroundStyle(message.isInfo ? LarpnetTheme.accent : .red)
                        if message.useWebsite {
                            Button("Create an account on the website") { openWebsite("register") }
                        }
                    }
                }

                switch viewModel.step {
                case .form:
                    formSections
                case .code(_, let email, let approvalRequired):
                    codeSections(email: email, approvalRequired: approvalRequired)
                case .approvalPending:
                    if viewModel.hasClaim {
                        Section {
                            Text("Account created. It now waits for approval by an admin -- you'll get an email when it's approved. The app logs you in by itself then.")
                            Button("Check now") { viewModel.checkApproval() }
                                .bold()
                            Button("Close") { dismiss() }
                        }
                    } else {
                        finished(String(localized: "Account created. It now waits for approval by an admin -- you'll get an email when it's approved. Then log in."))
                    }
                case .logIn:
                    finished(String(localized: "Your account is active. Log in with your username or email address."))
                case .displayName:
                    displayNameSections
                case .loggedIn:
                    ProgressView()
                }
            }
            .scrollContentBackground(.hidden)
            .background(LarpnetTheme.pageBackground)
            .navigationTitle("New account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Past the form the account exists and is logged in: closing = skipping the name.
                    if viewModel.step == .displayName {
                        Button("Skip") { viewModel.skipDisplayName() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .disabled(viewModel.busy)
            .onChange(of: viewModel.step) { _, step in
                if step == .loggedIn { onLoggedIn() }
            }
        }
    }

    @ViewBuilder
    private var formSections: some View {
        Section {
            TextField("Email address", text: $viewModel.email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } footer: {
            Text("You can also log in with it.")
        }
        Section {
            TextField("Username (login)", text: Binding(
                get: { viewModel.username },
                set: { viewModel.username = $0.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } }
            ))
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } footer: {
            Text("This is your login. Lowercase letters, digits and _. Your address: @name@\(viewModel.instanceHost). You choose the name others see in the next step.")
        }
        Section {
            SecureField("Password", text: $viewModel.password)
                .textContentType(.newPassword)
            SecureField("Repeat password", text: $viewModel.passwordRepeat)
                .textContentType(.newPassword)
        } footer: {
            Text(viewModel.passwordsMatch ? String(localized: "At least 8 characters") : String(localized: "Passwords don't match"))
                .foregroundStyle(viewModel.passwordsMatch ? Color.secondary : Color.red)
        }
        Section {
            TextField("A few words about you (optional)", text: $viewModel.reason, axis: .vertical)
                .lineLimit(2...5)
        } footer: {
            Text("If the account needs approval, an admin reads this.")
        }
        Section {
            Button {
                viewModel.submit()
            } label: {
                HStack {
                    Spacer()
                    if viewModel.busy { ProgressView() } else { Text("Create account").bold() }
                    Spacer()
                }
            }
            .disabled(!viewModel.canSubmit)
            Button("Create an account on the website") { openWebsite("register") }
        }
    }

    @ViewBuilder
    private var displayNameSections: some View {
        Section {
            Text("Your account is ready. One more thing: how should others see you?")
        }
        Section {
            TextField("Display name", text: $viewModel.displayName)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit { viewModel.saveDisplayName() }
        } footer: {
            Text("Your name or nickname, shown next to your posts. You can change it later in your profile.")
        }
        Section {
            Button {
                viewModel.saveDisplayName()
            } label: {
                HStack {
                    Spacer()
                    if viewModel.busy { ProgressView() } else { Text("Next").bold() }
                    Spacer()
                }
            }
            .disabled(!viewModel.canSaveDisplayName)
            Button("Skip") { viewModel.skipDisplayName() }
        }
    }

    @ViewBuilder
    private func codeSections(email: String, approvalRequired: Bool) -> some View {
        Section {
            Text("We sent a code to \(email). Enter it below to confirm your address.")
            if approvalRequired {
                Text("After you confirm your address, an admin still has to approve the account.")
                    .font(.footnote)
            }
            TextField("Code from the email", text: Binding(
                get: { viewModel.code },
                set: { viewModel.code = String($0.filter(\.isNumber).prefix(6)) }
            ))
            .textContentType(.oneTimeCode)
            .keyboardType(.numberPad)
        }
        Section {
            Button {
                viewModel.confirm()
            } label: {
                HStack {
                    Spacer()
                    if viewModel.busy { ProgressView() } else { Text("Confirm").bold() }
                    Spacer()
                }
            }
            .disabled(!viewModel.canConfirm)
            Button("Send the email again") { viewModel.resend() }
            Button("I clicked the link in the email") { viewModel.linkUsed() }
        } footer: {
            Text("No email? Check your spam folder. Unconfirmed accounts are deleted after 48 hours.")
        }
    }

    @ViewBuilder
    private func finished(_ text: String) -> some View {
        Section {
            Text(text)
            // LoginView closes the sheet and starts the browser login once it is gone.
            Button("Log in") { onLogIn() }
            .bold()
        }
    }

    private func openWebsite(_ path: String) {
        if let url = viewModel.baseURL?.appendingPathComponent(path) {
            openURL(url)
        }
    }
}
