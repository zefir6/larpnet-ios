import SwiftUI

/// One person's reaction in `ChatReactionsSheet`.
struct ChatReactionRow: Hashable {
    let key: String
    let name: String
    let mine: Bool

    /// Everyone who reacted, one row per person and emoji, yours first; `onlyKey` limits it to
    /// one emoji (its tab).
    static func rows(_ reactions: [ChatReaction], you: String, onlyKey: String? = nil) -> [ChatReactionRow] {
        let rows = reactions
            .filter { onlyKey == nil || $0.key == onlyKey }
            .flatMap { r in
                (r.mine ? [ChatReactionRow(key: r.key, name: you, mine: true)] : [])
                    + r.others.map { ChatReactionRow(key: r.key, name: $0, mine: false) }
            }
        return rows.filter(\.mine) + rows.filter { !$0.mine }
    }
}

/// Messenger-style "who reacted": opened by tapping a reaction under a message. "All" plus a
/// tab per emoji; your own rows take your reaction back.
struct ChatReactionsSheet: View {
    let reactions: [ChatReaction]
    let onRemove: (String) -> Void
    @State private var tab: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let total = reactions.reduce(0) { $0 + ($1.mine ? 1 : 0) + $1.others.count }
                    tabButton(String(localized: "All \(total)"), selected: tab == nil) { tab = nil }
                    ForEach(reactions) { r in
                        tabButton("\(r.key) \((r.mine ? 1 : 0) + r.others.count)", selected: tab == r.key) { tab = r.key }
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.top, 20)
            Divider()
            List {
                ForEach(ChatReactionRow.rows(reactions, you: String(localized: "You"), onlyKey: tab), id: \.self) { row in
                    if row.mine {
                        Button { onRemove(row.key) } label: { rowLabel(row) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove your reaction \(row.key)"))
                    } else {
                        rowLabel(row)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func tabButton(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Text(verbatim: label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? LarpnetTheme.accent : .secondary)
                Capsule()
                    .fill(selected ? LarpnetTheme.accent : .clear)
                    .frame(height: 3)
            }
            .fixedSize()
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func rowLabel(_ row: ChatReactionRow) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: String(row.name.prefix(1)).uppercased())
                .font(.headline)
                .frame(width: 36, height: 36)
                .background(row.mine ? LarpnetTheme.accent.opacity(0.25) : Color.secondary.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.name).font(.body.weight(.semibold)).lineLimit(1)
                if row.mine {
                    Text("Tap to remove").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(verbatim: row.key).font(.title2)
        }
        .contentShape(Rectangle())
    }
}

/// Messenger-style hold on a message: the message in the middle of a dimmed screen, quick
/// reactions above it (yours highlighted; picking it again takes it back) and Reply / Copy below.
struct ChatMessageActionsOverlay: View {
    let isOwn: Bool
    let preview: String
    let quickReactions: [String]
    let myReactions: Set<String>
    let onReact: (String) -> Void
    let onReply: (() -> Void)?
    let onCopy: (() -> Void)?
    let onDismiss: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.25))
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityLabel(Text("Close"))
                .accessibilityAddTraits(.isButton)
            VStack(alignment: isOwn ? .trailing : .leading, spacing: 10) {
                if !quickReactions.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(quickReactions, id: \.self) { key in
                            let mine = myReactions.contains(key)
                            Button { onReact(key) } label: {
                                Text(verbatim: key)
                                    .font(.system(size: 28))
                                    .frame(width: 46, height: 46)
                                    .background(mine ? LarpnetTheme.accent.opacity(0.25) : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(mine ? "Remove reaction \(key)" : "React \(key)"))
                        }
                    }
                    .padding(4)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
                    .scaleEffect(shown ? 1 : 0.7, anchor: isOwn ? .trailing : .leading)
                }
                Text(verbatim: preview)
                    .lineLimit(8)
                    .padding(8)
                    .background(
                        isOwn ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 16)
                    )
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: 300, alignment: isOwn ? .trailing : .leading)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    if let onReply {
                        actionRow("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
                    }
                    if let onCopy {
                        if onReply != nil { Divider() }
                        actionRow("Copy", systemImage: "doc.on.doc", action: onCopy)
                    }
                }
                .frame(width: 220)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
            }
            .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
            .padding(16)
            .opacity(shown ? 1 : 0)
        }
        .onAppear { withAnimation(.spring(duration: 0.25)) { shown = true } }
    }

    private func actionRow(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: systemImage)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
