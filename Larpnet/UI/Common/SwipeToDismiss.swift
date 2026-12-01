import SwiftUI

/// Full-screen photo viewers (post gallery, chat image): swipe the photo up (or down) to close.
/// The photo follows the finger and the black backdrop fades; letting go past the threshold, or
/// with a quick flick, closes the viewer, otherwise it springs back.
///
/// Only vertical drags count -- the direction is fixed on the first movement, so the gallery's
/// horizontal paging keeps working -- and nothing happens while `isEnabled` is false (a zoomed-in
/// photo, where dragging pans instead). Draws its own black backdrop behind the content; put
/// `.presentationBackground(.clear)` on the presented view so what's underneath shows through
/// while the backdrop fades.
private struct SwipeToDismiss: ViewModifier {
    let isEnabled: Bool
    let onDismiss: () -> Void

    @State private var offset: CGFloat = 0
    @State private var axis: Axis?
    @State private var closing = false

    private static let distance: CGFloat = 120
    private static let flick: CGFloat = 450

    func body(content: Content) -> some View {
        let progress = min(abs(offset) / 400, 1)
        ZStack {
            Color.black.opacity(1 - progress * 0.8).ignoresSafeArea()
            content
                .offset(y: offset)
                .scaleEffect(1 - progress * 0.15)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard isEnabled, !closing else { return }
                    if axis == nil {
                        axis = abs(value.translation.height) > abs(value.translation.width) ? .vertical : .horizontal
                    }
                    if axis == .vertical { offset = value.translation.height }
                }
                .onEnded { value in
                    defer { axis = nil }
                    guard isEnabled, axis == .vertical, !closing else { return }
                    let dy = value.translation.height
                    let predicted = value.predictedEndTranslation.height
                    if abs(dy) > Self.distance || abs(predicted) > Self.flick {
                        closing = true
                        let height = UIScreen.main.bounds.height
                        withAnimation(.easeOut(duration: 0.2)) { offset = (dy == 0 ? predicted : dy) < 0 ? -height : height }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            // The photo is already off screen: close without the cover's own slide.
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { onDismiss() }
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
                    }
                }
        )
        .accessibilityAction(.escape, onDismiss)
    }
}

extension View {
    func swipeToDismiss(isEnabled: Bool = true, onDismiss: @escaping () -> Void) -> some View {
        modifier(SwipeToDismiss(isEnabled: isEnabled, onDismiss: onDismiss))
    }
}
