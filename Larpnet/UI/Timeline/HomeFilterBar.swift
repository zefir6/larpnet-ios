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

/// Filters of the home tab, as on the web's /network page: the tabs and, when the user has
/// circles, the Circles widget ("All contacts" or one circle). Android: `HomeFilterRow.kt`.
struct HomeFilterBar: View {
    let view: HomeView
    let circle: String?
    let circles: [FriendicaCircle]
    let onSelectView: (HomeView) -> Void
    let onSelectCircle: (String?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            chipRow {
                ForEach(HomeView.allCases) { v in
                    chip(v.title, isSelected: v == view) { onSelectView(v) }
                }
            }
            if !circles.isEmpty {
                chipRow {
                    chip(String(localized: "All contacts"), isSelected: circle == nil) { onSelectCircle(nil) }
                    ForEach(circles) { c in
                        chip(c.title, isSelected: c.id == circle) { onSelectCircle(c.id) }
                    }
                }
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
