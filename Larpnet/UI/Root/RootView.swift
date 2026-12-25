import SwiftUI

/// SwiftUI idiomatic equivalent of Android's `NavGraph.kt`: a `TabView` whose tabs are whatever
/// `AppDestination`s the user has assigned to the bottom bar (`NavigationLayoutStore`), each
/// wrapping its own `NavigationStack` so push navigation stays scoped per tab. A top-left "more"
/// menu (a `Menu`, this app's first use of one) lists whatever destinations live there instead,
/// pushing the same content onto the *current* tab's stack rather than switching tabs. Compose
/// is a `.sheet`, not a pushed route (see `AppRoute.swift`). Each destination's own `@State`
/// path binding is fixed to that destination, not to a display position, so reordering or
/// reassigning between the bar and the menu never scrambles which stack shows where.
struct RootView: View {
    let appContainer: AppContainer
    let onLoggedOut: () -> Void

    @State private var homePath: [AppRoute] = []
    @State private var localPath: [AppRoute] = []
    @State private var directoryPath: [AppRoute] = []
    @State private var notificationsPath: [AppRoute] = []
    @State private var settingsPath: [AppRoute] = []
    @State private var profilePath: [AppRoute] = []
    @State private var albumsPath: [AppRoute] = []
    @State private var mediaPath: [AppRoute] = []
    @State private var contactsPath: [AppRoute] = []
    @State private var chatPath: [AppRoute] = []
    @State private var morePath: [AppRoute] = []
    /// Back stack inside the sheet a tapped like/comment notification opens.
    @State private var pushedThreadPath: [AppRoute] = []
    /// Back stack inside the sheet an opened link (LinkStore) shows.
    @State private var linkPath: [AppRoute] = []
    @State private var composeContext: ComposeContext?
    /// Reply opens the small `ReplySheetView`; its draft survives closing the sheet, for the
    /// same post. "Full editor" parks the draft in `expandReplyTo`, which opens `ComposeView`
    /// once the reply sheet has finished dismissing.
    @State private var replyTarget: Status?
    @State private var replyDraft = ""
    @State private var replyDraftFor: String?
    @State private var expandReplyTo: ComposeContext?
    @State private var showClassicPushPrompt = false

    /// The tab shown; nil until the person picks one, which means Larpnet (the main
    /// feed) or the first tab when Larpnet isn't in the bar.
    @State private var selectedTab: AnyHashable?

    private var tabSelection: Binding<AnyHashable> {
        Binding(
            get: {
                if let selectedTab { return selectedTab }
                let bar = appContainer.navigationLayoutStore.bottomBar
                return AnyHashable(bar.contains(.local) ? AppDestination.local : (bar.first ?? .local))
            },
            set: { selectedTab = $0 }
        )
    }

    var body: some View {
        tabs
        .tint(LarpnetTheme.accent)
        // Links tapped anywhere below (post bodies, profile bios): fediverse posts and
        // profiles open natively, the rest in Safari. StatusCard hands non-hashtag links here.
        .environment(\.openURL, OpenURLAction { url in
            appContainer.linkStore.open(url, fromOutside: false)
            return .handled
        })
        // Right after hiding a post: undo, and where to find it later.
        .overlay(alignment: .bottom) {
            if let hidden = appContainer.hiddenPostsStore.justAdded {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Post hidden").font(.subheadline.weight(.semibold))
                        Text("Settings → Hidden posts").font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button("Undo") {
                        appContainer.hiddenPostsStore.remove(hidden)
                        appContainer.hiddenPostsStore.justAdded = nil
                    }
                    .bold()
                    .foregroundStyle(Color(red: 0.94, green: 0.75, blue: 1))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.bottom, 90)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: hidden) {
                    try? await Task.sleep(for: .seconds(8))
                    if appContainer.hiddenPostsStore.justAdded == hidden {
                        withAnimation { appContainer.hiddenPostsStore.justAdded = nil }
                    }
                }
            }
        }
        .animation(.default, value: appContainer.hiddenPostsStore.justAdded)
        .overlay(alignment: .top) {
            if appContainer.linkStore.isResolving {
                ProgressView()
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .alert(
            appContainer.linkStore.failureMessage ?? "",
            isPresented: Binding(
                get: { appContainer.linkStore.failureMessage != nil },
                set: { if !$0 { appContainer.linkStore.failureMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        }
        .onChange(of: appContainer.linkStore.pendingShareText) { _, text in
            guard let text else { return }
            composeContext = ComposeContext(replyToId: nil, initialText: text)
            appContainer.linkStore.pendingShareText = nil
        }
        // An opened link's post, profile or hashtag, over whatever tab is showing (like a
        // tapped notification below).
        .sheet(item: Binding(
            get: { appContainer.linkStore.pending },
            set: { appContainer.linkStore.pending = $0 }
        ), onDismiss: { linkPath = [] }) { destination in
            tabStack(path: $linkPath) {
                linkRoot(destination.route, path: $linkPath)
                    .id(destination.id)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") { appContainer.linkStore.pending = nil }
                        }
                    }
            }
        }
        // Once per login: an older login lacks the `push` scope (see `ClassicPushStore`).
        // Settings keeps offering the same button afterwards.
        .onChange(of: appContainer.classicPushStore.needsSignIn, initial: true) { _, needsSignIn in
            guard needsSignIn, appContainer.tokenStore.pushEnabled,
                  !appContainer.tokenStore.classicPushPromptShown else { return }
            appContainer.tokenStore.classicPushPromptShown = true
            showClassicPushPrompt = true
        }
        .alert("Turn on notifications", isPresented: $showClassicPushPrompt) {
            Button("Sign in") { Task { try? await appContainer.classicPushStore.signIn() } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("To get notifications about likes, comments and follows, sign in once more to give the app permission. You can also do this later in Settings.")
        }
        // Not while a tapped notification's thread is up -- that sheet presents compose itself.
        .sheet(item: Binding(
            get: { appContainer.classicPushStore.pendingStatusId == nil ? composeContext : nil },
            set: { composeContext = $0 }
        )) { context in
            ComposeView(context: context, appContainer: appContainer, onPosted: {})
        }
        .sheet(item: Binding(
            get: { appContainer.classicPushStore.pendingStatusId == nil ? replyTarget : nil },
            set: { replyTarget = $0 }
        ), onDismiss: openExpandedReply) { status in
            replySheet(for: status)
        }
        // A tapped chat notification -- presented over whatever tab is showing, so it works
        // wherever (or whether) Chat sits in the user's navigation layout.
        .sheet(item: Binding(
            get: { appContainer.chatBadgeStore.pendingRoomId.map(PendingChatRoom.init) },
            set: { appContainer.chatBadgeStore.pendingRoomId = $0?.id }
        )) { pending in
            NavigationStack {
                ChatThreadView(
                    target: .room(id: pending.id, name: ""), appContainer: appContainer,
                    onOpenInfo: { _ in }
                )
                .larpnetNavigationBarStyle()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { appContainer.chatBadgeStore.pendingRoomId = nil }
                    }
                }
            }
        }
        // A tapped like/comment/mention notification: its post or comment, focused and
        // highlighted like opening it from the Notifications list -- also presented over
        // whatever tab is showing. A full tab stack, so links in the thread still push.
        .sheet(item: Binding(
            get: { appContainer.classicPushStore.pendingStatusId.map(PendingStatus.init) },
            set: { appContainer.classicPushStore.pendingStatusId = $0?.id }
        ), onDismiss: { pushedThreadPath = []; composeContext = nil }) { pending in
            tabStack(path: $pushedThreadPath) {
                ThreadView(
                    statusId: pending.id, appContainer: appContainer,
                    onOpenThread: { pushedThreadPath.append(.thread(statusId: $0.id)) },
                    onOpenProfile: { pushedThreadPath.append(.profile(accountId: $0)) },
                    onReply: { startReply($0) },
                    onOpenHashtag: { pushedThreadPath.append(.hashtag($0)) }
                )
                .id(pending.id)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { appContainer.classicPushStore.pendingStatusId = nil }
                    }
                }
            }
            // RootView's own compose sheet can't show while this one is up.
            .sheet(item: $composeContext) { context in
                ComposeView(context: context, appContainer: appContainer, onPosted: {})
            }
            .sheet(item: $replyTarget, onDismiss: openExpandedReply) { status in
                replySheet(for: status)
            }
        }
    }

    private func startReply(_ status: Status) {
        if replyDraftFor != status.id {
            replyDraftFor = status.id
            replyDraft = ""
        }
        replyTarget = status
    }

    private func replySheet(for status: Status) -> some View {
        ReplySheetView(
            replyTo: status, appContainer: appContainer, draft: $replyDraft,
            onExpand: {
                expandReplyTo = ComposeContext(replyToId: status.id, initialText: replyDraft.isEmpty ? nil : replyDraft)
                clearReplyDraft()
                replyTarget = nil
            },
            onPosted: {
                clearReplyDraft()
                replyTarget = nil
            }
        )
    }

    private func clearReplyDraft() {
        replyDraft = ""
        replyDraftFor = nil
    }

    private func openExpandedReply() {
        guard let context = expandReplyTo else { return }
        expandReplyTo = nil
        composeContext = context
    }

    /// The tab bar. On an iPad the same tabs can also open as a sidebar (`sidebarAdaptable`):
    /// iPadOS shows them at the top or as a sidebar on the left, and the person can switch
    /// between the two. iPhones keep the classic bottom tab bar, built the pre-iOS 18 way so
    /// nothing changes there.
    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            TabView(selection: tabSelection) {
                ForEach(appContainer.navigationLayoutStore.bottomBar) { destination in
                    Tab(destination.label, systemImage: destination.systemImage, value: AnyHashable(destination)) {
                        tabContent(for: destination)
                    }
                    .badge(destination == .chat ? appContainer.chatBadgeStore.totalUnreadCount : 0)
                }
                Tab("More", systemImage: "ellipsis.circle", value: AnyHashable("more")) {
                    tabStack(path: $morePath) { moreContent }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: tabSelection) {
                ForEach(appContainer.navigationLayoutStore.bottomBar) { destination in
                    tabContent(for: destination)
                        .tabItem { Label(destination.label, systemImage: destination.systemImage) }
                        .tag(AnyHashable(destination))
                        .badge(destination == .chat ? appContainer.chatBadgeStore.totalUnreadCount : 0)
                }
                // Fixed last tab, bottom-right -- not itself reassignable to another zone, always
                // the catch-all for whatever destinations aren't in the bottom bar or top bar.
                tabStack(path: $morePath) { moreContent }
                    .tabItem { Label("More", systemImage: "ellipsis.circle") }
                    .tag(AnyHashable("more"))
            }
        }
    }

    /// Maps a destination living in the bottom bar to *its own* dedicated path binding -- fixed
    /// per destination regardless of bar position, same rationale as the tab-path binding this
    /// replaces.
    @ViewBuilder
    private func tabContent(for destination: AppDestination) -> some View {
        switch destination {
        case .home: tabStack(path: $homePath) { destinationContent(for: .home, path: $homePath) }
        case .local: tabStack(path: $localPath) { destinationContent(for: .local, path: $localPath) }
        case .directory: tabStack(path: $directoryPath) { destinationContent(for: .directory, path: $directoryPath) }
        case .notifications: tabStack(path: $notificationsPath) { destinationContent(for: .notifications, path: $notificationsPath) }
        case .settings: tabStack(path: $settingsPath) { destinationContent(for: .settings, path: $settingsPath) }
        case .profile: tabStack(path: $profilePath) { destinationContent(for: .profile, path: $profilePath) }
        case .albums: tabStack(path: $albumsPath) { destinationContent(for: .albums, path: $albumsPath) }
        case .media: tabStack(path: $mediaPath, fullWidth: true) { destinationContent(for: .media, path: $mediaPath) }
        case .contacts: tabStack(path: $contactsPath) { destinationContent(for: .contacts, path: $contactsPath) }
        case .chat: tabStack(path: $chatPath) { destinationContent(for: .chat, path: $chatPath) }
        }
    }

    /// The actual screen content for one destination, identical whether it's mounted as a tab
    /// root (via `tabContent(for:)`) or pushed onto the current stack from the top-left menu
    /// (via `AppRoute.destination` below) -- both mount points hand this the stack's own `path`
    /// binding so pushes from within (e.g. opening a thread from Home) land on the right stack
    /// either way. Every case gets the same top-left menu button; per-destination extras
    /// (Home's search, Notifications' messages shortcut) add their own trailing items on top.
    @ViewBuilder
    private func destinationContent(for destination: AppDestination, path: Binding<[AppRoute]>) -> some View {
        Group {
            switch destination {
            case .home:
                TimelineView(
                    kind: .home, appContainer: appContainer,
                    onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                    onReply: { startReply($0) },
                    onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
                )
                .navigationTitle("Home")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { path.wrappedValue.append(.search) } label: {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { composeContext = ComposeContext(replyToId: nil) } label: {
                            Image(systemName: "square.and.pencil")
                        }
                    }
                }
            case .local:
                TimelineView(
                    kind: .local, appContainer: appContainer,
                    onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                    onReply: { startReply($0) },
                    onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
                )
                .navigationTitle("Larpnet")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { composeContext = ComposeContext(replyToId: nil) } label: {
                            Image(systemName: "square.and.pencil")
                        }
                    }
                }
            case .directory:
                // People: everyone, your follows/followers, friends of friends, requests.
                ContactsView(
                    appContainer: appContainer, filters: ContactsViewModel.Filter.people,
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                )
                .navigationTitle("Directory")
                .navigationBarTitleDisplayMode(.inline)
            case .notifications:
                NotificationsView(
                    appContainer: appContainer,
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                )
                    .navigationTitle("Notifications")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { path.wrappedValue.append(.chat) } label: {
                                Image(systemName: "bubble.left.and.bubble.right")
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { path.wrappedValue.append(.messages) } label: {
                                Image(systemName: "envelope")
                            }
                        }
                    }
            case .settings:
                SettingsView(appContainer: appContainer, onLoggedOut: onLoggedOut)
            case .profile:
                ProfileView(
                    accountId: nil, appContainer: appContainer,
                    onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                    onReply: { startReply($0) },
                    onEditProfile: { path.wrappedValue.append(.editProfile) },
                    onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) },
                    onOpenAlbums: { path.wrappedValue.append(.destination(.albums)) },
                    onOpenContacts: { path.wrappedValue.append(.profileContacts(accountId: $0, tab: $1)) }
                )
            case .albums:
                AlbumsView(
                    appContainer: appContainer,
                    onOpenAlbum: { path.wrappedValue.append(.album($0)) }
                )
            case .media:
                MediaGridView(
                    appContainer: appContainer,
                    onOpenThread: { path.wrappedValue.append(.thread(statusId: $0)) }
                )
            case .contacts:
                ContactsView(
                    appContainer: appContainer,
                    onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                )
                .navigationTitle("Contacts")
                .navigationBarTitleDisplayMode(.inline)
            case .chat:
                ChatView(
                    appContainer: appContainer,
                    onOpenRoom: { room in
                        path.wrappedValue.append(.chatThread(.room(id: room.id, name: room.name)))
                    },
                    onNewChat: { path.wrappedValue.append(.newChat) }
                )
            }
        }
        .toolbar {
            if !appContainer.navigationLayoutStore.topBar.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(appContainer.navigationLayoutStore.topBar) { d in
                            Button(d.label, systemImage: d.systemImage) {
                                path.wrappedValue.append(.destination(d))
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    // Explicit, not left to `.toolbarColorScheme(.dark)`'s automatic tinting --
                    // confirmed live that a *lone* toolbar button (nothing else sharing its
                    // placement) renders with a low-contrast glass fill under the global
                    // `.tint(LarpnetTheme.accent)` (`RootView.body`'s `TabView`), while a
                    // placement with 2+ grouped buttons renders crisp white. Since which
                    // screens have a second trailing button varies per destination, pinning
                    // white here keeps every screen legible instead of only the ones that
                    // happen to have company.
                    .tint(.white)
                }
            }
            // Fixed, not customizable -- Notifications is frequent/time-sensitive enough to
            // deserve a guaranteed spot on every screen rather than competing for bar space
            // (see `AppDestination.customizableCases`). Suppressed on Notifications itself --
            // no point pushing a second copy of the screen you're already on.
            if destination != .notifications {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { path.wrappedValue.append(.destination(.notifications)) } label: {
                        Image(systemName: "bell")
                    }
                    .tint(.white)
                }
            }
        }
    }

    /// The bottom-right "More" tab's root -- everything not currently in the bottom bar or the
    /// top-left bar, reached the same way the old top-left menu reached its items (pushing
    /// `.destination(d)` onto this tab's own stack).
    @ViewBuilder
    private var moreContent: some View {
        List(appContainer.navigationLayoutStore.more) { destination in
            Button {
                morePath.append(.destination(destination))
            } label: {
                Label(destination.label, systemImage: destination.systemImage)
            }
        }
        .navigationTitle("More")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Same shared toolbar as every other tab root (`destinationContent`'s trailing
            // `.toolbar` below) -- duplicated here rather than routed through that function
            // since this tab's root is a plain list, not one of `AppDestination`'s cases.
            if !appContainer.navigationLayoutStore.topBar.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(appContainer.navigationLayoutStore.topBar) { d in
                            Button(d.label, systemImage: d.systemImage) {
                                morePath.append(.destination(d))
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .tint(.white)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { morePath.append(.destination(.notifications)) } label: {
                    Image(systemName: "bell")
                }
                .tint(.white)
            }
        }
    }

    /// Chat only knows a person's Friendica nickname (Matrix localpart), not their API account
    /// id -- resolve it, then push the regular profile screen.
    private func openProfile(nickname: String, path: Binding<[AppRoute]>) {
        Task {
            guard let account = try? await appContainer.friendicaAPI().lookupLocalAccount(nickname: nickname) else { return }
            path.wrappedValue.append(.profile(accountId: account.id))
        }
    }

    /// The first screen of the link sheet -- the same views the tab stacks push.
    @ViewBuilder
    private func linkRoot(_ route: AppRoute, path: Binding<[AppRoute]>) -> some View {
        switch route {
        case .thread(let statusId):
            ThreadView(
                statusId: statusId, appContainer: appContainer,
                onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                onReply: { startReply($0) },
                onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
            )
        case .profile(let accountId):
            ProfileView(
                accountId: accountId, appContainer: appContainer,
                onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                onReply: { startReply($0) },
                onEditProfile: { path.wrappedValue.append(.editProfile) },
                onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) },
                onOpenAlbums: { path.wrappedValue.append(.destination(.albums)) },
                onOpenChat: { path.wrappedValue.append(.chatThread(.nickname($0))) },
                onOpenContacts: { path.wrappedValue.append(.profileContacts(accountId: $0, tab: $1)) }
            )
        case .hashtag(let tag):
            TimelineView(
                kind: .hashtag(tag), appContainer: appContainer,
                onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                onReply: { startReply($0) },
                onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
            )
            .navigationTitle("#\(tag)")
            .navigationBarTitleDisplayMode(.inline)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func tabStack<Content: View>(
        path: Binding<[AppRoute]>, fullWidth: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        // Typed up front: an inline closure in the big route switch below pushed the type
        // checker over its time limit.
        let openProfileByNickname: (String) -> Void = { openProfile(nickname: $0, path: path) }
        NavigationStack(path: path) {
            content()
                // iPad: every screen in a readable centred column, except photo grids.
                .readableWidth(!fullWidth)
                .larpnetNavigationBarStyle()
                .navigationDestination(for: AppRoute.self) { route in
                    Group {
                    switch route {
                    case .thread(let statusId):
                        ThreadView(
                            statusId: statusId, appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                            onReply: { startReply($0) },
                            onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
                        )
                    case .profile(let accountId):
                        ProfileView(
                            accountId: accountId, appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                            onReply: { startReply($0) },
                            onEditProfile: { path.wrappedValue.append(.editProfile) },
                            onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) },
                            onOpenAlbums: { path.wrappedValue.append(.destination(.albums)) },
                            onOpenChat: { path.wrappedValue.append(.chatThread(.nickname($0))) },
                            onOpenContacts: { path.wrappedValue.append(.profileContacts(accountId: $0, tab: $1)) }
                        )
                    case .profileContacts(let accountId, let tab):
                        ProfileContactsView(
                            accountId: accountId, tab: tab, appContainer: appContainer,
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                        )
                    case .editProfile:
                        EditProfileView(appContainer: appContainer, onSaved: {})
                    case .search:
                        SearchView(
                            appContainer: appContainer,
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                        )
                    case .messages:
                        ConversationsView(
                            appContainer: appContainer,
                            onOpenConversation: { conversation in
                                guard let accountId = conversation.accounts.first?.id else { return }
                                path.wrappedValue.append(.messageThread(accountId: accountId, conversationId: conversation.id))
                            },
                            onNewMessage: { path.wrappedValue.append(.newMessage) }
                        )
                    case .newMessage:
                        SearchView(
                            appContainer: appContainer,
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                            onSelectAccount: { account in
                                path.wrappedValue.removeLast()
                                path.wrappedValue.append(.messageThread(accountId: account.id, conversationId: nil))
                            }
                        )
                    case .messageThread(let accountId, let conversationId):
                        ConversationThreadView(accountId: accountId, conversationId: conversationId, appContainer: appContainer)
                    case .chat:
                        ChatView(
                            appContainer: appContainer,
                            onOpenRoom: { room in
                                path.wrappedValue.append(.chatThread(.room(id: room.id, name: room.name)))
                            },
                            onNewChat: { path.wrappedValue.append(.newChat) }
                        )
                    case .newChat:
                        NewChatView(
                            appContainer: appContainer,
                            onSelectAccount: { account in
                                path.wrappedValue.removeLast()
                                // `username`, not `acct`, is the Friendica nickname; the picker
                                // only offers local accounts, which all have a Matrix identity.
                                path.wrappedValue.append(.chatThread(.nickname(account.username)))
                            },
                            onEnterMatrixAddress: { address in
                                path.wrappedValue.removeLast()
                                path.wrappedValue.append(.chatThread(.matrixId(address)))
                            },
                            onCreateGroup: { name, accounts in
                                let roomId = try await appContainer.matrixClientStore.createGroupRoom(
                                    name: name, nicknames: accounts.map(\.username)
                                )
                                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                                let title = trimmed.isEmpty ? accounts.map(\.displayName).joined(separator: ", ") : trimmed
                                path.wrappedValue.removeLast()
                                path.wrappedValue.append(.chatThread(.room(id: roomId, name: title)))
                            }
                        )
                    case .chatThread(let target):
                        ChatThreadView(
                            target: target, appContainer: appContainer,
                            onOpenInfo: { path.wrappedValue.append(.chatRoomInfo(roomId: $0)) },
                            onOpenProfile: openProfileByNickname
                        )
                    case .chatRoomInfo(let roomId):
                        ChatRoomInfoView(
                            roomId: roomId, appContainer: appContainer,
                            onAddMember: { path.wrappedValue.append(.addChatMember(roomId: roomId)) },
                            onLeft: { path.wrappedValue.removeLast(min(2, path.wrappedValue.count)) },
                            onOpenProfile: openProfileByNickname
                        )
                    case .addChatMember(let roomId):
                        NewChatView(
                            appContainer: appContainer,
                            title: String(localized: "Add person"),
                            onSelectAccount: { account in
                                Task {
                                    try? await appContainer.matrixClientStore.inviteMember(
                                        roomId: roomId, nickname: account.username
                                    )
                                    await MainActor.run { path.wrappedValue.removeLast() }
                                }
                            }
                        )
                    case .blockedAccounts:
                        BlockedAccountsView(appContainer: appContainer)
                    case .hiddenPosts:
                        LocalPostListView(
                            title: String(localized: "Hidden posts"), removeActionLabel: String(localized: "Unhide"),
                            store: appContainer.hiddenPostsStore, appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                        )
                    case .blockedPosts:
                        LocalPostListView(
                            title: String(localized: "Blocked posts"), removeActionLabel: String(localized: "Unblock"),
                            store: appContainer.blockedPostsStore, appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) }
                        )
                    case .followedThreads:
                        FollowedThreadsView(
                            appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0)) }
                        )
                    case .deleteAccount:
                        DeleteAccountView(appContainer: appContainer)
                    case .linkedAccounts:
                        LinkedAccountsView(appContainer: appContainer)
                    case .termsOfUse:
                        TermsOfUseView()
                    case .hashtag(let tag):
                        TimelineView(
                            kind: .hashtag(tag), appContainer: appContainer,
                            onOpenThread: { path.wrappedValue.append(.thread(statusId: $0.id)) },
                            onOpenProfile: { path.wrappedValue.append(.profile(accountId: $0)) },
                            onReply: { startReply($0) },
                            onOpenHashtag: { path.wrappedValue.append(.hashtag($0)) }
                        )
                        .navigationTitle("#\(tag)")
                        .navigationBarTitleDisplayMode(.inline)
                    case .albums:
                        AlbumsView(
                            appContainer: appContainer,
                            onOpenAlbum: { path.wrappedValue.append(.album($0)) }
                        )
                    case .album(let name):
                        AlbumDetailView(albumName: name, appContainer: appContainer)
                    case .destination(let d):
                        destinationContent(for: d, path: path)
                    }
                    }
                    .readableWidth(!route.isPhotoGrid)
                }
        }
    }
}

private extension AppRoute {
    /// Photo grids use the whole width of an iPad rather than the readable column.
    var isPhotoGrid: Bool {
        switch self {
        case .album, .destination(.media): true
        default: false
        }
    }
}

/// `Identifiable` wrapper for `ChatBadgeStore.pendingRoomId`, for `.sheet(item:)`.
private struct PendingChatRoom: Identifiable {
    let id: String
}

private struct PendingStatus: Identifiable {
    let id: String
}
