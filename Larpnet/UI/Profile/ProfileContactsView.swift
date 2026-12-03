import SwiftUI

enum ProfileContactsTab: String, Hashable, CaseIterable, Identifiable {
    case followers, following
    var id: String { rawValue }

    var title: String {
        switch self {
        case .followers: String(localized: "Followers")
        case .following: String(localized: "Following")
        }
    }
}

/// A profile's followers and following (web: the profile's "Kontakty" tab). Android:
/// `ui/profile/ProfileContactsScreen.kt`.
@MainActor
@Observable
final class ProfileContactsViewModel {
    struct ContactsPage {
        var accounts: [Account] = []
        var next: String?
        var loaded = false
        var isLoading = false
        var errorMessage: String?
    }

    var tab: ProfileContactsTab
    private(set) var lists: [ProfileContactsTab: ContactsPage] = [.followers: ContactsPage(), .following: ContactsPage()]
    private let accountId: String
    private let appContainer: AppContainer

    var current: ContactsPage { lists[tab] ?? ContactsPage() }

    init(accountId: String, tab: ProfileContactsTab, appContainer: AppContainer) {
        self.accountId = accountId
        self.tab = tab
        self.appContainer = appContainer
    }

    func loadIfNeeded() async {
        if !current.loaded { await load(reset: true) }
    }

    func refresh() async { await load(reset: true) }

    func loadMore() async {
        guard !current.isLoading, current.next != nil else { return }
        await load(reset: false)
    }

    private func load(reset: Bool) async {
        let tab = self.tab
        let cursor = reset ? nil : lists[tab]?.next
        lists[tab]?.isLoading = true
        defer { lists[tab]?.isLoading = false }
        do {
            let api = try appContainer.friendicaAPI()
            let page = switch tab {
            case .followers: try await api.followers(id: accountId, maxId: cursor)
            case .following: try await api.following(id: accountId, maxId: cursor)
            }
            var accounts = reset ? page.items : (lists[tab]?.accounts ?? []) + page.items
            var seen = Set<String>()
            accounts = accounts.filter { seen.insert($0.id).inserted }
            lists[tab]?.accounts = accounts
            lists[tab]?.next = page.items.isEmpty ? nil : page.nextMaxId
            lists[tab]?.errorMessage = nil
        } catch {
            lists[tab]?.errorMessage = String(describing: error)
        }
        lists[tab]?.loaded = true
    }
}

struct ProfileContactsView: View {
    @State private var viewModel: ProfileContactsViewModel
    let onOpenProfile: (String) -> Void

    init(accountId: String, tab: ProfileContactsTab, appContainer: AppContainer, onOpenProfile: @escaping (String) -> Void) {
        _viewModel = State(initialValue: ProfileContactsViewModel(accountId: accountId, tab: tab, appContainer: appContainer))
        self.onOpenProfile = onOpenProfile
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Contacts", selection: $viewModel.tab) {
                ForEach(ProfileContactsTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            List {
                ForEach(viewModel.current.accounts) { account in
                    Button { onOpenProfile(account.id) } label: {
                        AccountRow(account: account)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if account.id == viewModel.current.accounts.last?.id {
                            Task { await viewModel.loadMore() }
                        }
                    }
                }
                if viewModel.current.loaded, viewModel.current.accounts.isEmpty, viewModel.current.errorMessage == nil {
                    Text("Nobody here yet.")
                        .foregroundStyle(.secondary)
                }
                if let errorMessage = viewModel.current.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable { await viewModel.refresh() }
            .overlay {
                if viewModel.current.isLoading, viewModel.current.accounts.isEmpty {
                    ProgressView()
                }
            }
        }
        .background(LarpnetTheme.pageBackground)
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: viewModel.tab) { await viewModel.loadIfNeeded() }
    }
}
