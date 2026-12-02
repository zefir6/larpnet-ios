import PhotosUI
import SwiftUI

struct ChatRoomInfoView: View {
    @State private var viewModel: ChatRoomInfoViewModel
    @State private var pickedPhoto: PhotosPickerItem?
    let onAddMember: () -> Void
    let onLeft: () -> Void
    let onOpenProfile: (String) -> Void
    private let appContainer: AppContainer

    init(
        roomId: String, appContainer: AppContainer,
        onAddMember: @escaping () -> Void, onLeft: @escaping () -> Void,
        onOpenProfile: @escaping (String) -> Void
    ) {
        self.onOpenProfile = onOpenProfile
        _viewModel = State(initialValue: ChatRoomInfoViewModel(roomId: roomId, appContainer: appContainer))
        self.onAddMember = onAddMember
        self.onLeft = onLeft
        self.appContainer = appContainer
    }

    var body: some View {
        List {
            if viewModel.isGroup {
                Section {
                    HStack(spacing: 12) {
                        MatrixAvatarView(
                            avatarUrl: viewModel.avatarUrl, name: viewModel.rawName.isEmpty ? "?" : viewModel.rawName,
                            size: 56, userId: nil, appContainer: appContainer
                        )
                        PhotosPicker(selection: $pickedPhoto, matching: .images) {
                            Text(viewModel.avatarUrl == nil ? "Add group photo" : "Change group photo")
                        }
                        .disabled(viewModel.isBusy)
                    }
                    .onChange(of: pickedPhoto) { _, item in
                        guard let item else { return }
                        pickedPhoto = nil
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                await viewModel.setPhoto(data)
                            }
                        }
                    }
                    TextField("Chat name", text: $viewModel.nameInput)
                    Button("Save") { Task { await viewModel.rename() } }
                        .disabled(
                            viewModel.isBusy
                                || viewModel.nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || viewModel.nameInput == viewModel.rawName
                        )
                }
            }
            Section("Notifications") {
                HStack {
                    Text(viewModel.muted ? ChatMute.label(until: viewModel.mutedUntil) : String(localized: "Notifications on"))
                    Spacer()
                    Menu(viewModel.muted ? String(localized: "Unmute") : String(localized: "Mute")) {
                        ChatMuteMenuItems(
                            muted: viewModel.muted,
                            onMute: { duration in Task { await viewModel.mute(for: duration) } },
                            onUnmute: { Task { await viewModel.unmute() } }
                        )
                    }
                    .disabled(viewModel.isBusy)
                }
            }
            Section("Participants") {
                // Tap the person to open their profile, link icon copies the profile URL (web:
                // the info panel's member rows). Remove only in groups -- in a 1:1 it would just
                // end the chat for the other person, which "Leave chat" covers (same as web).
                ForEach(viewModel.members) { member in
                    let store = appContainer.matrixClientStore
                    HStack(spacing: 10) {
                        let person = HStack(spacing: 10) {
                            MatrixAvatarView(
                                avatarUrl: member.avatarUrl, name: member.displayName, size: 36,
                                userId: member.userId, appContainer: appContainer
                            )
                            Text(member.displayName).lineLimit(1)
                        }
                        if let nickname = store.friendicaNickname(userId: member.userId) {
                            Button { onOpenProfile(nickname) } label: { person }
                                .buttonStyle(.plain)
                                .accessibilityHint("View profile")
                        } else {
                            person
                        }
                        Spacer()
                        if let profileURL = store.friendicaProfileURL(userId: member.userId) {
                            CopyLinkButton(url: profileURL, compact: true)
                                .buttonStyle(.borderless)
                        }
                        if viewModel.isGroup {
                            Button("Remove", role: .destructive) {
                                Task { await viewModel.remove(userId: member.userId) }
                            }
                            .buttonStyle(.borderless)
                            .disabled(viewModel.isBusy)
                        }
                    }
                }
                Button("+ Add person", action: onAddMember)
            }
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            Section {
                Button("Leave chat", role: .destructive) { Task { await viewModel.leave() } }
                    .disabled(viewModel.isBusy)
            }
        }
        .navigationTitle("Chat info")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if viewModel.isLoading, viewModel.members.isEmpty { ProgressView() }
        }
        .task { await viewModel.load() }
        .onChange(of: viewModel.didLeave) { _, didLeave in
            if didLeave { onLeft() }
        }
    }
}
