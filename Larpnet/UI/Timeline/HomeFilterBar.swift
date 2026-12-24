import SwiftUI

/// The home tab ("Strona główna") views, as the tabs of the web's /network page. The value goes
/// to `GET /api/v1/larpnet/network?view=` (server: `LarpnetNetwork.php`). Android:
/// `data/model/HomeFilters.kt`.
enum HomeView: String, CaseIterable, Identifiable {
    /// Threads by their newest comment, the web default.
    case activity
    /// By when the post arrived here.
    case received
    /// By when the post was written.
    case created
    /// Posts that mention or involve you.
    case personal
    /// Your bookmarked posts.
    case bookmarked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activity: String(localized: "Latest activity")
        case .received: String(localized: "Latest posts")
        case .created: String(localized: "Latest creation")
        case .personal: String(localized: "Personal")
        case .bookmarked: String(localized: "Bookmarked")
        }
    }
}

/// Filters of the home tab, as on the web's /network page: the tabs and a "Filters" chip
/// opening the web's sidebar (circles, groups, pages, archives, protocols, account types,
/// channels, saved searches, folders -- whichever the user has enabled on the web). One sidebar
/// entry at a time; the chosen one shows as a chip with a cross. A channel has its own order, so
/// the tabs hide for it. Android: `HomeFilterRow.kt`.
struct HomeFilterBar: View {
    let view: HomeView
    let filter: NetworkFilters.Filter?
    let sections: [NetworkFilters.Section]
    let onSelectView: (HomeView) -> Void
    let onSelectFilter: (NetworkFilters.Filter?) -> Void

    @State private var showsSheet = false

    var body: some View {
        VStack(spacing: 0) {
            if filter?.isChannel != true {
                chipRow {
                    ForEach(HomeView.allCases) { v in
                        chip(v.title, isSelected: v == view) { onSelectView(v) }
                    }
                }
            }
            if !sections.isEmpty || filter != nil {
                chipRow {
                    Button {
                        showsSheet = true
                    } label: {
                        Label("Filters", systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.4)))
                    }
                    .buttonStyle(.plain)
                    if let filter {
                        Button {
                            onSelectFilter(nil)
                        } label: {
                            HStack(spacing: 6) {
                                Text(filter.title)
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.bold))
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(Color.white)
                            .background(Capsule().fill(LarpnetTheme.accent))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Clear filter"))
                        .accessibilityValue(Text(filter.title))
                    }
                }
            }
        }
        .sheet(isPresented: $showsSheet) {
            FilterSheet(sections: sections, selected: filter) { chosen in
                showsSheet = false
                onSelectFilter(chosen)
            }
        }
    }

    private func chipRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(Capsule().fill(isSelected ? LarpnetTheme.accent : Color.clear))
                .overlay(Capsule().stroke(isSelected ? Color.clear : Color.secondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The web sidebar as a list: a "No filter" row, then each section with its entries.
private struct FilterSheet: View {
    let sections: [NetworkFilters.Section]
    let selected: NetworkFilters.Filter?
    let onSelect: (NetworkFilters.Filter?) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(String(localized: "No filter"), avatar: nil, isSelected: selected == nil) { onSelect(nil) }
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            row(item.title, avatar: item.avatar, isSelected: item.filter == selected?.filter) { onSelect(item) }
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            if let url = section.manageUrl.flatMap(URL.init(string:)) {
                                Button("Manage") { openURL(url) }
                                    .font(.caption)
                                    .textCase(nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func row(_ title: String, avatar: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let avatar {
                    RemoteImage(url: URL(string: avatar))
                        .frame(width: 28, height: 28)
                        .clipShape(Circle())
                }
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(LarpnetTheme.accent)
                }
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
