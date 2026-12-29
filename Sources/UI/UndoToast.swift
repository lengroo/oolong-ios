import SwiftUI

/// A deletion that can still be put back: what was deleted, said plainly,
/// and the way back. The token keeps an older offer's timer from clearing
/// a newer one.
struct UndoOffer {
    let token = UUID()
    let text: String
    let undo: () -> Void
}

/// The floating note over a list after a deletion, with its 撤销 button —
/// the iOS side of upstream's undo snackbar. It sits above the tab bar so
/// it is reachable wherever the list has scrolled to.
struct UndoToastView: View {
    let offer: UndoOffer
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(offer.text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(OolongTheme.emphasis)
            Spacer()
            Button("撤销", action: onUndo)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OolongTheme.accentText)
                .buttonStyle(PressButtonStyle(scale: 0.95))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(OolongTheme.emphasisSoft, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        .padding(.horizontal, OolongTheme.padding)
        .padding(.bottom, 100)
        .transition(OolongMotion.swap)
    }
}

extension View {
    /// Shows the undo offer over this page and clears it after six seconds
    /// — long enough to read and reach the button — unless a newer offer
    /// has taken its place. With VoiceOver running it stays until the next
    /// offer or a navigation, so it can always be re-read.
    func undoToast(_ offer: Binding<UndoOffer?>, voiceOverEnabled: Bool) -> some View {
        overlay(alignment: .bottom) {
            if let current = offer.wrappedValue {
                UndoToastView(offer: current) {
                    offer.wrappedValue = nil
                    current.undo()
                }
            }
        }
        .animation(OolongMotion.settle, value: offer.wrappedValue?.token)
        .onChange(of: offer.wrappedValue?.token) { token in
            guard let token, !voiceOverEnabled else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if offer.wrappedValue?.token == token {
                    withAnimation(OolongMotion.fadeOut) { offer.wrappedValue = nil }
                }
            }
        }
    }
}
