import SwiftUI

/// Shown above every screen while the app acts as a group or page (`LinkedAccountsStore`).
struct ActingAsBanner: View {
    let account: LinkedAccount
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            RemoteImage(url: URL(string: account.avatar))
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text("Acting as **\(account.displayName)**")
                .font(.footnote)
                .lineLimit(1)
            Spacer()
            Button("Back to me", action: onBack)
                .font(.footnote.bold())
                .accessibilityIdentifier("acting-back-to-me")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LarpnetTheme.navBar.ignoresSafeArea(edges: .top))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("acting-as-banner")
    }
}
