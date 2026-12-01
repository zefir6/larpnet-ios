import SwiftUI

/// Settings -> "Groups and pages": the person's groups and pages, acting as one of them, and
/// creating a new one. See `LinkedAccountsStore`.
struct LinkedAccountsView: View {
    let appContainer: AppContainer
    @State private var creating: CreateKind?
    @State private var switchingId: String?

    private var store: LinkedAccountsStore { appContainer.linkedAccountsStore }

    enum CreateKind: String, Identifiable {
        case group, page
        var id: String { rawValue }
    }

    var body: some View {
        List {
            if let acting = store.actingAs {
                Section {
                    Text(acting.isGroup
                        ? String(localized: "You're acting as \(acting.displayName). Posts, likes and your profile are now the group's; chat and notifications stay yours.")
                        : String(localized: "You're acting as \(acting.displayName). Posts, likes and your profile are now the page's; chat and notifications stay yours."))
                    Button("Back to my account") {
                        Task { await store.actAsMe() }
                    }
                    .bold()
                    .accessibilityIdentifier("linked-back-to-me")
                }
            }

            if let message = store.errorMessage {
                Section {
                    Text(message).foregroundStyle(.red)
                }
            }

            Section {
                if store.accounts.isEmpty && !store.isLoading {
                    Text("You don't run any groups or pages yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.accounts) { account in
                    row(account)
                }
            } header: {
                Text("Your groups and pages")
            } footer: {
                Text("Switch to a group or page to post as it, change its photo and description, and accept new members in Contacts.")
            }

            Section {
                Button {
                    creating = .group
                } label: {
                    Label(String(localized: "New group"), systemImage: "person.3")
                }
                .accessibilityIdentifier("linked-new-group")
                Button {
                    creating = .page
                } label: {
                    Label(String(localized: "New page"), systemImage: "flag")
                }
                .accessibilityIdentifier("linked-new-page")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LarpnetTheme.pageBackground)
        .navigationTitle("Groups and pages")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if store.isLoading && store.accounts.isEmpty { ProgressView() }
        }
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(item: $creating) { kind in
            CreateLinkedAccountView(store: store, kind: kind, instanceHost: instanceHost)
        }
    }

    private var instanceHost: String {
        appContainer.tokenStore.instanceBaseURL.flatMap { URL(string: $0)?.host } ?? "larpnet.pl"
    }

    @ViewBuilder
    private func row(_ account: LinkedAccount) -> some View {
        HStack(spacing: 12) {
            RemoteImage(url: URL(string: account.avatar))
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName).bold()
                Text("@\(account.username) · \(account.kind?.shortTitle ?? "")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.actingAs?.uid == account.uid {
                Text("Active").font(.footnote).foregroundStyle(LarpnetTheme.accent)
            } else if switchingId == account.uid {
                ProgressView()
            } else {
                Button("Switch") {
                    switchingId = account.uid
                    Task {
                        await store.actAs(account)
                        switchingId = nil
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("linked-switch-\(account.username)")
            }
        }
    }
}

/// "New group" / "New page": name, address and kind -- same as the website's short form.
struct CreateLinkedAccountView: View {
    let store: LinkedAccountsStore
    let kind: LinkedAccountsView.CreateKind
    let instanceHost: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var username = ""
    @State private var type: LinkedAccount.Kind
    @State private var busy = false
    @State private var created: LinkedAccount?

    init(store: LinkedAccountsStore, kind: LinkedAccountsView.CreateKind, instanceHost: String) {
        self.store = store
        self.kind = kind
        self.instanceHost = instanceHost
        _type = State(initialValue: kind == .group ? .group : .page)
    }

    private var kinds: [LinkedAccount.Kind] {
        LinkedAccount.Kind.allCases.filter { $0.isGroup == (kind == .group) }
    }

    private var canCreate: Bool {
        !busy && name.trimmingCharacters(in: .whitespaces).count >= 3 && username.count >= 3
    }

    var body: some View {
        NavigationStack {
            Form {
                if let created {
                    Section {
                        Text("\(created.displayName) is ready. Switch to it to add a photo and a description.")
                        Button("Switch to \(created.displayName)") {
                            Task {
                                await store.actAs(created)
                                dismiss()
                            }
                        }
                        .bold()
                        Button("Close") { dismiss() }
                    }
                } else {
                    Section {
                        Text(kind == .group
                             ? "A group has its own address on Larpnet. People follow it and its posts reach every member. You run it from your own account."
                             : "A page has its own address on Larpnet, for a larp, a team or an organisation. People follow it, and you post as the page from your own account.")
                            .font(.callout)
                    }
                    if let message = store.errorMessage {
                        Section { Text(message).foregroundStyle(.red) }
                    }
                    Section {
                        TextField(kind == .group ? String(localized: "Group name") : String(localized: "Page name"), text: $name)
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("linked-name")
                    } footer: {
                        Text(kind == .group ? "For example: Larpy we Wrocławiu" : "For example: Stowarzyszenie Larpowe Dragonia")
                    }
                    Section {
                        TextField("Address", text: Binding(
                            get: { username },
                            set: { username = $0.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } }
                        ))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("linked-username")
                    } footer: {
                        Text("Lowercase letters, digits and _. It will be @\(username.isEmpty ? String(localized: "name") : username)@\(instanceHost)")
                    }
                    Section(kind == .group ? String(localized: "Who can join") : String(localized: "Kind of page")) {
                        Picker("", selection: $type) {
                            ForEach(kinds) { kind in
                                VStack(alignment: .leading) {
                                    Text(kind.title)
                                    Text(kind.explanation).font(.footnote).foregroundStyle(.secondary)
                                }
                                .tag(kind)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LarpnetTheme.pageBackground)
            .navigationTitle(kind == .group ? String(localized: "New group") : String(localized: "New page"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if created == nil {
                    // In the bar, not at the end of the form: there the keyboard covers it.
                    ToolbarItem(placement: .confirmationAction) {
                        if busy {
                            ProgressView()
                        } else {
                            Button("Create") {
                                busy = true
                                Task {
                                    created = await store.create(displayName: name, username: username, kind: type)
                                    busy = false
                                }
                            }
                            .bold()
                            .disabled(!canCreate)
                            .accessibilityIdentifier("linked-create")
                        }
                    }
                }
            }
            .onAppear { store.errorMessage = nil }
        }
    }
}
