import SwiftUI

/// "New chat" / "Add person" recipient picker. Replaces reusing `SearchView` for this: an empty
/// search screen gave no hint who to message, and on iOS 26+ its `.searchable` field stayed
/// hidden until pulled down, so the screen looked blank apart from the Matrix-address box.
///
/// Before typing: Recent (1:1 partners, newest first), then Everyone (local directory, A-Z).
/// While typing: one flat list of matches. Only local accounts are offered -- Matrix
/// identities exist only for them (see `larpnet_matrix_localpart()`); a federated address can
/// still be typed into the Matrix-address section at the bottom.
struct NewChatView: View {
    @State private var viewModel: NewChatViewModel
    @State private var customAddress = ""
    /// "New group" mode: tapping people ticks them instead of opening a 1:1 chat.
    @State private var groupMode = false
    @State private var selected: [Account] = []
    @State private var groupName = ""
    @State private var isCreating = false
    @State private var createError: String?
    let title: String
    let onSelectAccount: (Account) -> Void
    var onEnterMatrixAddress: ((String) -> Void)?
    /// Set where a group can be started (the Chat tab's "New chat"); creates it and opens it.
    var onCreateGroup: ((String, [Account]) async throws -> Void)?

    init(
        appContainer: AppContainer,
        title: String = "New chat",
        onSelectAccount: @escaping (Account) -> Void,
        onEnterMatrixAddress: ((String) -> Void)? = nil,
        onCreateGroup: ((String, [Account]) async throws -> Void)? = nil
    ) {
        _viewModel = State(initialValue: NewChatViewModel(appContainer: appContainer))
        self.title = title
        self.onSelectAccount = onSelectAccount
        self.onEnterMatrixAddress = onEnterMatrixAddress
        self.onCreateGroup = onCreateGroup
    }

    var body: some View {
        List {
            if groupMode {
                Section {
                    TextField("Group name (optional)", text: $groupName)
                    if !selected.isEmpty {
                        Text(selected.map(\.displayName).joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await createGroup() }
                    } label: {
                        HStack {
                            Text("Create group (\(selected.count))").bold()
                            if isCreating { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(selected.count < 2 || isCreating)
                    if let createError {
                        Text(createError).font(.footnote).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Tick at least two people.")
                }
            }
            if viewModel.queryIsBlank {
                if !viewModel.recent.isEmpty {
                    Section("Recent") {
                        ForEach(viewModel.recent) { accountRow($0) }
                    }
                }
                if !viewModel.contacts.isEmpty {
                    Section("People you follow") {
                        ForEach(viewModel.contacts) { accountRow($0) }
                    }
                }
                if !viewModel.everyone.isEmpty {
                    Section(viewModel.recent.isEmpty && viewModel.contacts.isEmpty ? String(localized: "People on Larpnet") : String(localized: "Everyone")) {
                        ForEach(viewModel.everyone) { accountRow($0) }
                    }
                }
            } else {
                ForEach(viewModel.matches) { accountRow($0) }
            }
            if let onEnterMatrixAddress, !groupMode {
                Section {
                    TextField("@user:server", text: $customAddress)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Start chat") {
                        let trimmed = customAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onEnterMatrixAddress(trimmed)
                    }
                    .disabled(customAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Matrix address")
                } footer: {
                    Text("For someone on another Matrix server.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LarpnetTheme.pageBackground)
        // `.always`: with an inline title the default placement hides the field until the
        // list is pulled down, which made this screen look empty.
        .searchable(
            text: $viewModel.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Name or @nickname"
        )
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .overlay {
            if viewModel.queryIsBlank, viewModel.isLoading, viewModel.recent.isEmpty, viewModel.everyone.isEmpty {
                ProgressView()
            } else if !viewModel.queryIsBlank, viewModel.matches.isEmpty {
                if viewModel.isSearching {
                    ProgressView()
                } else {
                    Text("No one found").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(groupMode ? String(localized: "New group") : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onCreateGroup != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(groupMode ? String(localized: "Cancel") : String(localized: "New group")) {
                        groupMode.toggle()
                        selected = []
                        createError = nil
                    }
                }
            }
        }
        .task { await viewModel.loadIfNeeded() }
    }

    private func accountRow(_ account: Account) -> some View {
        Button {
            if groupMode {
                if let index = selected.firstIndex(where: { $0.id == account.id }) {
                    selected.remove(at: index)
                } else {
                    selected.append(account)
                }
            } else {
                onSelectAccount(account)
            }
        } label: {
            HStack {
                AccountRow(account: account)
                if groupMode {
                    Spacer()
                    Image(systemName: selected.contains { $0.id == account.id } ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected.contains { $0.id == account.id } ? LarpnetTheme.accent : Color.secondary)
                        .font(.title3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func createGroup() async {
        guard let onCreateGroup, selected.count >= 2 else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            try await onCreateGroup(groupName, selected)
        } catch {
            createError = String(localized: "Couldn't create the group. Try again.")
        }
    }
}
