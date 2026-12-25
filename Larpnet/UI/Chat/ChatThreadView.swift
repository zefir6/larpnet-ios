import PhotosUI
import SwiftUI

struct ChatThreadView: View {
    @State private var viewModel: ChatThreadViewModel
    @State private var isAtBottom = true
    @State private var viewportHeight: CGFloat = 0
    @State private var pendingNewMessages = 0
    /// Newest message timestamp already accounted for. "New" means newer than this -- not "the
    /// list got longer": back-pagination prepends up to ~90 older messages and a timeline
    /// reset/clear rebuilds the whole list, and counting those as new made the banner climb
    /// ("25 nowych", growing) with nothing unread (seen on Android, same logic here).
    @State private var newestSeen: Date?
    /// The message box; Reply focuses it.
    @FocusState private var messageFocused: Bool
    @State private var pickedPhoto: PhotosPickerItem?
    /// Messenger-style panels: who reacted (tap a reaction), actions (hold a message).
    @State private var reactionsFor: ChatMessageRef?
    @State private var actionsFor: ChatMessageRef?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    private let appContainer: AppContainer
    let onOpenInfo: (String) -> Void
    /// nil where the thread is shown outside a navigation stack (the notification sheet).
    let onOpenProfile: ((String) -> Void)?

    private static let bottomAnchorId = "chat-bottom-anchor"
    nonisolated private static let scrollSpace = "chat-scroll"

    init(
        target: ChatThreadTarget, appContainer: AppContainer,
        onOpenInfo: @escaping (String) -> Void, onOpenProfile: ((String) -> Void)? = nil
    ) {
        _viewModel = State(initialValue: ChatThreadViewModel(target: target, appContainer: appContainer))
        self.appContainer = appContainer
        self.onOpenInfo = onOpenInfo
        self.onOpenProfile = onOpenProfile
    }

    var body: some View {
        // The load and lifecycle hooks sit out here, not on `thread`: switching between the
        // invite prompt and the thread must not count as the screen going away.
        content
            .task { await viewModel.load() }
            .onAppear { viewModel.setVisible(scenePhase == .active) }
            .onChange(of: scenePhase) { _, phase in viewModel.setVisible(phase == .active) }
            .onDisappear {
                viewModel.setVisible(false)
                viewModel.close()
            }
            .onChange(of: viewModel.declined) { _, declined in if declined { dismiss() } }
            .sheet(item: $reactionsFor) { ref in
                // The live message, so a reaction removed here disappears from the list.
                if let message = viewModel.messages.first(where: { $0.id == ref.id }), !message.reactions.isEmpty {
                    ChatReactionsSheet(reactions: message.reactions) { key in
                        let total = message.reactions.reduce(0) { $0 + ($1.mine ? 1 : 0) + $1.others.count }
                        if total <= 1 { reactionsFor = nil }
                        Task { await viewModel.toggleReaction(message, key: key) }
                    }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                } else {
                    Color.clear.onAppear { reactionsFor = nil }
                }
            }
            .fullScreenCover(item: $actionsFor) { ref in
                Group {
                    if let message = viewModel.messages.first(where: { $0.id == ref.id }) {
                        actionsOverlay(message)
                    } else {
                        Color.clear.onAppear { setActions(nil) }
                    }
                }
                .presentationBackground(.clear)
            }
    }

    /// Opens or closes the hold-a-message overlay without the cover's slide-up animation (it
    /// fades in by itself, like Messenger's).
    private func setActions(_ message: ChatMessage?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { actionsFor = message.map { ChatMessageRef(id: $0.id) } }
    }

    private func actionsOverlay(_ message: ChatMessage) -> some View {
        // Reacting and replying need a message the server already has.
        let sent = message.eventId != nil
        return ChatMessageActionsOverlay(
            isOwn: message.isOwn,
            preview: message.body.isEmpty ? (message.image != nil ? "📷" : "") : message.body,
            quickReactions: sent ? Self.quickReactions : [],
            myReactions: Set(message.reactions.filter(\.mine).map(\.key)),
            onReact: { key in
                setActions(nil)
                Task { await viewModel.toggleReaction(message, key: key) }
            },
            onReply: sent ? {
                setActions(nil)
                viewModel.replyingTo = message
                // Reply (tracker #19): into the message box with the keyboard up, once the
                // overlay has gone.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    messageFocused = true
                }
            } : nil,
            onCopy: message.body.isEmpty ? nil : {
                UIPasteboard.general.string = message.body
                setActions(nil)
            },
            onDismiss: { setActions(nil) }
        )
    }

    @ViewBuilder
    private var content: some View {
        if let invite = viewModel.invite {
            invitePrompt(invite)
                .navigationTitle(invite.roomName)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            thread
        }
    }

    /// An invite not accepted yet: who invited you, and Join / Decline. Shown instead of the
    /// timeline and composer, which only work once the room is joined.
    private func invitePrompt(_ invite: ChatInvite) -> some View {
        VStack(spacing: 12) {
            Text(invite.roomName).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            Group {
                if let inviterName = invite.inviterName {
                    Text("\(inviterName) invited you to this conversation")
                } else {
                    Text("Conversation invite")
                }
            }
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            if viewModel.isAnsweringInvite {
                ProgressView().padding(.top, 12)
            } else {
                HStack(spacing: 12) {
                    Button("Decline") { Task { await viewModel.declineInvite() } }
                        .buttonStyle(.bordered)
                    Button("Join") { Task { await viewModel.acceptInvite() } }
                        .buttonStyle(.borderedProminent)
                        .tint(LarpnetTheme.accent)
                }
                .padding(.top, 12)
            }
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var thread: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    // Not lazy: a lazy stack only estimates the height of rows it hasn't built,
                    // so "the bottom" moved as they got measured, and both opening a long
                    // conversation and following new messages landed mid-history (2026-10-28).
                    // The timeline holds at most a few hundred messages; the trade-off is that
                    // every image thumbnail in it starts loading on open (they're cached).
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(ChatMessageGrouping.build(from: viewModel.messages)) { day in
                            daySeparator(day.date)
                            ForEach(day.clusters) { cluster in
                                clusterView(cluster)
                            }
                        }
                        // Bottom = this anchor is inside the viewport (with a little slack for
                        // the list's padding). Measured by geometry rather than onAppear/
                        // onDisappear: a lazy stack kept the anchor "appeared" after it scrolled
                        // off screen, so isAtBottom stuck at true -- the "N new" banner never
                        // showed and every incoming message yanked a reader of older history
                        // back to the bottom (seen on the simulator, 2026-10-25).
                        Color.clear.frame(height: 1)
                            .id(Self.bottomAnchorId)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.frame(in: .named(Self.scrollSpace)).minY
                            } action: { anchorY in
                                let atBottom = anchorY <= viewportHeight + 40
                                if atBottom != isAtBottom { isAtBottom = atBottom }
                                if atBottom { pendingNewMessages = 0 }
                            }
                    }
                    .padding()
                }
                .coordinateSpace(.named(Self.scrollSpace))
                // Opens at the newest message and keeps the bottom in place while the content
                // above it changes size (back-pagination, images loading, the keyboard).
                .defaultScrollAnchor(.bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
                .overlay(alignment: .bottom) {
                    if pendingNewMessages > 0 {
                        Button {
                            withAnimation { scrollProxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                        } label: {
                            Label("\(pendingNewMessages) new", systemImage: "arrow.down")
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(LarpnetTheme.accent, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .padding(.bottom, 8)
                    }
                }
                .onChange(of: viewModel.messages) { oldMessages, messages in
                    guard let newest = messages.map(\.timestamp).max() else { return }
                    let previous = newestSeen
                    newestSeen = max(previous ?? newest, newest)
                    let arrived = previous.map { seen in messages.filter { $0.timestamp > seen } } ?? []
                    let grew = messages.count > oldMessages.count
                    if previous == nil {
                        scrollProxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
                    } else if (grew && isAtBottom) || arrived.contains(where: \.isOwn) {
                        withAnimation { scrollProxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                    } else if !isAtBottom {
                        pendingNewMessages += arrived.filter { !$0.isOwn }.count
                    }
                }
                .onAppear {
                    scrollProxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
                }
            }
            if let errorMessage = viewModel.errorMessage, !viewModel.failedToLoad {
                Text(errorMessage).font(.caption).foregroundStyle(.red).padding(.horizontal)
            }
            // Hidden rather than just disabled when there's no room to send into at all --
            // a visible-but-grayed composer still reads as "this will work once you type
            // something", which isn't true here.
            if !viewModel.failedToLoad, let replying = viewModel.replyingTo {
                replyBar(replying)
            }
            if !viewModel.failedToLoad, !viewModel.mentionSuggestions.isEmpty {
                mentionSuggestions
            }
            if !viewModel.failedToLoad {
                // Bottom-aligned so the photo and send buttons stay next to the last line while
                // the message box grows (up to 6 lines, then it scrolls).
                HStack(alignment: .bottom, spacing: 10) {
                    PhotosPicker(selection: $pickedPhoto, matching: .images) {
                        Image(systemName: "photo")
                            .font(.title3)
                            .frame(width: 36, height: 42)
                    }
                    .disabled(viewModel.isSending || viewModel.roomId == nil)
                    .accessibilityLabel("Send photo")
                    TextField("Message", text: $viewModel.draft, axis: .vertical)
                        .lineLimit(1...6)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(minHeight: 42)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 21))
                        .overlay(RoundedRectangle(cornerRadius: 21).stroke(Color(.separator), lineWidth: 0.5))
                        .focused($messageFocused)
                        .accessibilityIdentifier("chat_message_input")
                    Button { Task { await viewModel.send() } } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 34))
                            .frame(height: 42)
                    }
                    .tint(LarpnetTheme.accent)
                    .disabled(viewModel.isSending || viewModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send")
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .overlay(alignment: .top) {
                    if viewModel.isSending { ProgressView().controlSize(.small) }
                }
                .onChange(of: pickedPhoto) { _, item in
                    guard let item else { return }
                    pickedPhoto = nil
                    Task { await viewModel.sendImage(item) }
                }
            }
        }
        .overlay {
            if viewModel.isLoading, viewModel.messages.isEmpty {
                ProgressView()
            } else if viewModel.failedToLoad {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.bubble")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Couldn't start this conversation")
                        .font(.headline)
                    if let errorMessage = viewModel.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                }
            } else if !viewModel.isLoading, viewModel.messages.isEmpty {
                Text("No messages yet -- say hello").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(viewModel.roomName ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.roomId != nil {
                ToolbarItem(placement: .principal) {
                    let header = HStack(spacing: 8) {
                        MatrixAvatarView(
                            avatarUrl: viewModel.avatarUrl, name: viewModel.roomName ?? "Chat", size: 28,
                            userId: viewModel.peerUserId, appContainer: appContainer
                        )
                        Text(viewModel.roomName ?? "Chat").font(.headline).lineLimit(1)
                    }
                    // 1:1: the person's avatar + name open their profile (web: the header's
                    // `lnc-header-person` link).
                    if !viewModel.isGroup, let onOpenProfile,
                       let nickname = appContainer.matrixClientStore.friendicaNickname(userId: viewModel.peerUserId) {
                        Button { onOpenProfile(nickname) } label: { header }
                            .buttonStyle(.plain)
                            .accessibilityHint("View profile")
                    } else {
                        header
                    }
                }
            }
            if let roomId = viewModel.roomId {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Info") { onOpenInfo(roomId) }
                }
            }
        }
    }

    @ViewBuilder
    private func daySeparator(_ date: Date) -> some View {
        Text(ChatMessageGrouping.dayLabel(for: date))
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func clusterView(_ cluster: ChatMessageGrouping.Cluster) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !cluster.isOwn {
                if viewModel.isGroup {
                    // Group rooms: the sender's avatar and name open their profile.
                    profileTapTarget(userId: cluster.senderId) {
                        MatrixAvatarView(
                            avatarUrl: cluster.senderAvatarUrl, name: cluster.senderDisplayName ?? "?",
                            size: 28, userId: cluster.senderId, appContainer: appContainer
                        )
                    }
                } else {
                    Color.clear.frame(width: 28, height: 28)
                }
            }
            VStack(alignment: cluster.isOwn ? .trailing : .leading, spacing: 3) {
                if !cluster.isOwn, viewModel.isGroup, let senderDisplayName = cluster.senderDisplayName {
                    profileTapTarget(userId: cluster.senderId) {
                        Text(senderDisplayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }
                ForEach(Array(cluster.messages.enumerated()), id: \.element.id) { index, message in
                    messageBubble(message, isOwn: cluster.isOwn, isLastInCluster: index == cluster.messages.count - 1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: cluster.isOwn ? .trailing : .leading)
    }

    /// Wraps [content] in a plain button opening [userId]'s Larpnet profile, or leaves it as is
    /// for a user who isn't a local Larpnet account.
    @ViewBuilder
    private func profileTapTarget<Content: View>(userId: String?, @ViewBuilder content: () -> Content) -> some View {
        if let onOpenProfile, let nickname = appContainer.matrixClientStore.friendicaNickname(userId: userId) {
            Button { onOpenProfile(nickname) } label: { content() }
                .buttonStyle(.plain)
                .accessibilityHint("View profile")
        } else {
            content()
        }
    }

    /// The body with @mentions in bold accent (a mention of a Larpnet account links to its
    /// profile, handled by the bubble's `openURL`) and web addresses as underlined links, which
    /// the bubble leaves to the system (Safari).
    private func messageText(_ message: ChatMessage) -> AttributedString {
        let segments = message.mentionLinks.isEmpty
            ? [ChatTextSegment(text: message.body, userId: nil)]
            : ChatMentions.split(message.body, links: message.mentionLinks)
        var out = AttributedString()
        for segment in segments {
            guard let userId = segment.userId else {
                for piece in ChatLinks.split(segment.text) {
                    var part = AttributedString(piece.text)
                    if let url = piece.url {
                        part.link = url
                        part.underlineStyle = .single
                    }
                    out += part
                }
                continue
            }
            var part = AttributedString(segment.text)
            part.foregroundColor = LarpnetTheme.accent
            part.inlinePresentationIntent = .stronglyEmphasized
            if onOpenProfile != nil, let nickname = appContainer.matrixClientStore.friendicaNickname(userId: userId),
               let url = URL(string: "larpnet-mention://\(nickname)") {
                part.link = url
            }
            out += part
        }
        return out
    }

    /// "@" suggestions above the composer: the room's people matching what was typed.
    private var mentionSuggestions: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.mentionSuggestions) { person in
                Button {
                    viewModel.acceptMention(person)
                } label: {
                    HStack {
                        Text(person.name).foregroundStyle(.primary)
                        Spacer()
                        Text("@" + person.localpart).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mention_suggestion")
                Divider()
            }
        }
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func messageBubble(_ message: ChatMessage, isOwn: Bool, isLastInCluster: Bool) -> some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: 2) {
            if message.isUndecryptable {
                undecryptableNote
            } else {
                let bubbleColor: Color = isOwn ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.15)
                Group {
                    if let image = message.image {
                        VStack(alignment: isOwn ? .trailing : .leading, spacing: 4) {
                            if let reply = message.replyTo { replyQuote(reply) }
                            ChatImageView(image: image, appContainer: appContainer)
                        }
                    }
                    if message.image == nil || !message.body.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            if let reply = message.replyTo, message.image == nil { replyQuote(reply) }
                            Text(messageText(message))
                                .environment(\.openURL, OpenURLAction { url in
                                    // larpnet-mention://<nickname>: a mention of a Larpnet account.
                                    guard url.scheme == "larpnet-mention", let nickname = url.host else { return .systemAction }
                                    onOpenProfile?(nickname)
                                    return .handled
                                })
                        }
                        .padding(8)
                        .background(bubbleColor, in: RoundedRectangle(cornerRadius: 16))
                        // A message that mentions you (or replies to you): accent ring.
                        .overlay {
                            if message.mentionsMe {
                                RoundedRectangle(cornerRadius: 16).strokeBorder(LarpnetTheme.accent, lineWidth: 2)
                            }
                        }
                        .frame(maxWidth: 280, alignment: isOwn ? .trailing : .leading)
                    }
                }
                // Hold: reactions, reply, copy (Messenger-style overlay).
                .onLongPressGesture(minimumDuration: 0.35) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    setActions(message)
                }
                .accessibilityAction(named: Text("React or reply")) { setActions(message) }
                if !message.reactions.isEmpty {
                    reactionsRow(message)
                }
            }
            if isLastInCluster {
                Text(message.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
    }

    private static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    /// The quoted original above a reply's text.
    private func replyQuote(_ reply: ChatReplyPreview) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(LarpnetTheme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if let senderName = reply.senderName {
                    Text(senderName).font(.caption.weight(.semibold)).foregroundStyle(LarpnetTheme.accent)
                }
                Text(reply.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Emoji chips under a message; yours are highlighted. Tapping one shows who reacted with
    /// what (Messenger); reacting itself is on the message (hold it).
    private func reactionsRow(_ message: ChatMessage) -> some View {
        HStack(spacing: 4) {
            ForEach(message.reactions) { reaction in
                Button {
                    reactionsFor = ChatMessageRef(id: message.id)
                } label: {
                    HStack(spacing: 2) {
                        Text(reaction.key)
                        if reaction.count > 1 {
                            Text("\(reaction.count)").font(.caption2.weight(.medium))
                        }
                    }
                    .font(.footnote)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        reaction.mine ? LarpnetTheme.accent.opacity(0.25) : Color.secondary.opacity(0.12),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(reaction.mine ? LarpnetTheme.accent : .clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows who reacted"))
            }
        }
    }

    /// Above the composer while replying: who and what, with a button to cancel.
    private func replyBar(_ message: ChatMessage) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(LarpnetTheme.accent).frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(message.isOwn ? String(localized: "Replying to yourself") : String(localized: "Replying to \(message.senderDisplayName ?? "")"))
                    .font(.caption.weight(.semibold))
                Text(message.image != nil && message.body.isEmpty ? String(localized: "📷 Photo") : message.body)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                viewModel.replyingTo = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .accessibilityLabel("Cancel reply")
        }
        .padding(.horizontal)
        .padding(.top, 6)
    }

    /// Deliberately not a colored bubble like a real message -- a plain inline note (small,
    /// secondary-colored, lock icon) reads as "this thread has a gap", not as content from the
    /// sender. Shown per-message rather than hiding it outright: a silently missing message
    /// would look like nothing was ever sent, which is worse than an visible, explained gap.
    private var undecryptableNote: some View {
        Label("Message couldn't be decrypted", systemImage: "lock.slash")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }
}

/// A message picked for one of the panels above; `sheet(item:)` needs something Identifiable.
struct ChatMessageRef: Identifiable, Hashable {
    let id: String
}
