import SwiftUI

struct ContactsView: View {
    @State private var viewModel: ContactsViewModel
    let filters: [ContactsViewModel.Filter]
    let onOpenProfile: (String) -> Void

    /// `filters`: `.people` for the Users tab (everyone first), `.contacts` for the Contacts
    /// screen under More (requests first).
    init(
        appContainer: AppContainer, filters: [ContactsViewModel.Filter] = ContactsViewModel.Filter.contacts,
        onOpenProfile: @escaping (String) -> Void
    ) {
        _viewModel = State(initialValue: ContactsViewModel(appContainer: appContainer, initialFilter: filters[0]))
        self.filters = filters
        self.onOpenProfile = onOpenProfile
    }

    /// Requests only when there are any (or it's the screen's first category).
    private var shownFilters: [ContactsViewModel.Filter] {
        filters.filter { $0 != .requests || viewModel.requestCount > 0 || filters.first == .requests || viewModel.selectedFilter == .requests }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Chips rather than a segmented control: up to six categories don't fit one.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shownFilters) { filter in
                        let selected = filter == viewModel.selectedFilter
                        Button {
                            viewModel.selectedFilter = filter
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.label)
                                if filter == .requests, viewModel.requestCount > 0 {
                                    Text("\(viewModel.requestCount)").font(.caption.weight(.bold))
                                }
                            }
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selected ? LarpnetTheme.accent : Color.secondary.opacity(0.12), in: Capsule())
                            .foregroundStyle(selected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }

            List {
                ForEach(viewModel.accounts) { account in
                    row(for: account)
                        .onAppear {
                            if account.id == viewModel.accounts.last?.id {
                                Task { await viewModel.loadMore() }
                            }
                        }
                }
                if viewModel.accounts.isEmpty, !viewModel.isLoading, viewModel.errorMessage == nil {
                    Text(emptyMessage)
                        .foregroundStyle(.secondary)
                }
                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .overlay {
                if viewModel.isLoading, viewModel.accounts.isEmpty {
                    ProgressView()
                }
            }
        }
        .background(LarpnetTheme.pageBackground)
        .task(id: viewModel.selectedFilter) { await viewModel.loadIfNeeded() }
        .task { await viewModel.loadRequestCount() }
    }

    @ViewBuilder
    private func row(for account: Account) -> some View {
        switch viewModel.selectedFilter {
        case .everyone, .suggested:
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    accountButton(account)
                    if viewModel.selectedFilter == .suggested, let via = viewModel.suggestedVia[account.id], !via.isEmpty {
                        Text(String(localized: "Followed by \(via.prefix(3).joined(separator: ", "))"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let relationship = viewModel.relationshipsByAccountId[account.id] {
                    if relationship.following || relationship.requested {
                        Button(relationship.following ? String(localized: "Unfollow") : String(localized: "Requested")) {
                            viewModel.unfollow(account)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button("Follow") { viewModel.follow(account) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }
        case .requests:
            VStack(alignment: .leading, spacing: 8) {
                accountButton(account)
                HStack {
                    Button("Accept") { viewModel.accept(account) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Accept & follow back") { viewModel.acceptAndFollowBack(account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Decline", role: .destructive) { viewModel.decline(account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        case .following:
            HStack {
                accountButton(account)
                Spacer(minLength: 8)
                Button("Unfollow") { viewModel.unfollow(account) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        case .followers, .notFollowingBack:
            HStack {
                accountButton(account)
                Spacer(minLength: 8)
                if let relationship = viewModel.relationshipsByAccountId[account.id], !relationship.following {
                    let label = relationship.requested ? String(localized: "Requested") : String(localized: "Follow back")
                    Button(label) { viewModel.follow(account) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(relationship.requested)
                }
            }
        }
    }

    private func accountButton(_ account: Account) -> some View {
        Button { onOpenProfile(account.id) } label: {
            AccountRow(account: account)
        }
        .buttonStyle(.plain)
    }

    private var emptyMessage: String {
        switch viewModel.selectedFilter {
        case .everyone: String(localized: "Nothing here.")
        case .suggested: String(localized: "No suggestions yet. Follow a few people first.")
        case .requests: String(localized: "No pending follow requests.")
        case .following: String(localized: "You're not following anyone yet.")
        case .followers: String(localized: "No followers yet.")
        case .notFollowingBack: String(localized: "Everyone who follows you is followed back.")
        }
    }
}
