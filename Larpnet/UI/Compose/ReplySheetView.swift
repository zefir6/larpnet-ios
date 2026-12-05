import SwiftUI

extension Notification.Name {
    /// A status this app posted successfully (`object` is the `Status`), from either composer --
    /// an open thread reloads when it's a reply to one of its posts.
    static let larpnetStatusPosted = Notification.Name("larpnetStatusPosted")
}

/// The quick way to answer a post: a half-height sheet with the post being answered, one text
/// field and Send. "Full editor" hands the draft over to `ComposeView` (visibility, pictures,
/// tags, polls), which used to be the only way to reply. Same as Android's `ReplySheet.kt`.
///
/// Posts like `ComposeView` does for a reply with no options touched (default visibility; the
/// server gives a comment its thread's audience anyway).
struct ReplySheetView: View {
    let replyTo: Status
    let appContainer: AppContainer
    @Binding var draft: String
    let onExpand: () -> Void
    let onPosted: () -> Void

    @State private var isPosting = false
    @State private var failed = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var author: String {
        replyTo.account.displayName.isEmpty ? replyTo.account.acct : replyTo.account.displayName
    }

    private var excerpt: String {
        let text = HTMLParser.plainText(replyTo.content)
        return text.isEmpty ? replyTo.spoilerText : text
    }

    private var canSend: Bool {
        !isPosting && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Replying to \(author)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { dismiss() }
                    .disabled(isPosting)
            }
            if !excerpt.isEmpty {
                Text(excerpt)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            TextField("Write a reply…", text: $draft, axis: .vertical)
                .lineLimit(3...8)
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                .focused($focused)
                .disabled(isPosting)
                .accessibilityIdentifier("reply_sheet_text")
            if failed {
                Text("Couldn't publish the post")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            HStack {
                Button {
                    onExpand()
                } label: {
                    Label("Full editor", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .disabled(isPosting)
                .accessibilityIdentifier("reply_sheet_full_editor")
                Spacer()
                Button {
                    Task { await send() }
                } label: {
                    if isPosting {
                        ProgressView()
                    } else {
                        Label("Send", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSend)
                .accessibilityIdentifier("reply_sheet_send")
            }
            Spacer(minLength: 0)
        }
        .padding()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // No swipe-away while a send is in flight: the reply could still land with the sheet
        // gone.
        .interactiveDismissDisabled(isPosting)
        .onAppear { focused = true }
    }

    private func send() async {
        guard canSend else { return }
        isPosting = true
        failed = false
        defer { isPosting = false }
        do {
            let posted = try await appContainer.friendicaAPI().postStatus(status: draft, inReplyToId: replyTo.id)
            NotificationCenter.default.post(name: .larpnetStatusPosted, object: posted)
            onPosted()
        } catch {
            failed = true
        }
    }
}
