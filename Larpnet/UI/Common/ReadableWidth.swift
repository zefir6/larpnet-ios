import SwiftUI

/// iPad layout: how wide a column of posts, messages or settings gets. Past this, lines of text
/// get too long to read comfortably, so on an iPad the column is centred with the page
/// background either side. Same value as Android's `ReadableMaxWidth`.
enum ReadableLayout {
    static let maxWidth: CGFloat = 720
    /// Narrower cap for the login and sign-up forms.
    static let formMaxWidth: CGFloat = 480
}

extension View {
    /// Keeps this screen's content at most `maxWidth` wide, centred, with the page background
    /// filling the space either side. On an iPhone (always narrower) it changes nothing. The
    /// navigation bar and tab bar stay full width; they belong to the stack, not the screen.
    func readableWidth(_ enabled: Bool = true, maxWidth: CGFloat = ReadableLayout.maxWidth) -> some View {
        modifier(ReadableWidth(enabled: enabled, maxWidth: maxWidth))
    }
}

private struct ReadableWidth: ViewModifier {
    let enabled: Bool
    let maxWidth: CGFloat
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        // Same view structure whatever the width, only the values change: switching branches
        // when the size class flips (Split View, Stage Manager) would rebuild the screen and lose
        // its state, e.g. the scroll position.
        let wide = enabled && sizeClass == .regular
        content
            // A list's own grouped background would stop at the column's edge, a seam against
            // the page background either side; show the page background through it instead (as
            // the screens that already hide it do).
            .scrollContentBackground(wide ? .hidden : .automatic)
            .frame(maxWidth: wide ? maxWidth : .infinity)
            .frame(maxWidth: .infinity)
            .background(wide ? LarpnetTheme.pageBackground.ignoresSafeArea() : nil)
    }
}
