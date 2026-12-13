import SwiftUI

/// Subviews of the Larpnet tab, as on the web: "Larpnet" (posts started here), "Everything"
/// (also replies to posts from outside Larpnet) and the user's own channels. "+" opens the web's
/// channel settings, where a channel (tags, words, people, media) is made; pull to refresh to see
/// it here. Android: `ui/timeline/SubviewRow.kt`.
struct SubviewBar: View {
    let selected: String
    let channels: [LarpnetSubviews.Channel]
    let manageUrl: URL?
    let onSelect: (String) -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(String(localized: "Larpnet"), id: LarpnetSubview.larpnet)
                chip(String(localized: "Everything"), id: LarpnetSubview.all)
                ForEach(channels) { channel in
                    chip(channel.title, id: channel.id)
                }
                if let manageUrl {
                    Button {
                        openURL(manageUrl)
                    } label: {
                        Label("Own view", systemImage: "plus")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.4)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, id: String) -> some View {
        let isSelected = id == selected
        return Button {
            onSelect(id)
        } label: {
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
