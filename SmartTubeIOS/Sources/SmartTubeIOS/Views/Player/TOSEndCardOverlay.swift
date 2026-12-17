#if !os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TOSEndCardOverlay
//
// Minimal, dismissible native end-card overlay for the TOS embed surface (YT-04).
// Reuses `EndCardOverlay`'s positioned card buttons, but gates visibility through
// the pure `EndCardGating` helper and observes `vm.currentTime` only inside this
// small subview so the 4 Hz tick does not re-render the whole TOSPlayerView.
// Limitation: the WKWebView embed may draw its own YouTube end screen underneath;
// this layer is additive and never tries to suppress the embed's own chrome.

struct TOSEndCardOverlay: View {
    let vm: TOSPlayerViewModel
    let onSelect: (EndCard) -> Void

    private var visibleCards: [EndCard] {
        EndCardGating.visibleCards(
            vm.endCards,
            currentTime: vm.currentTime,
            duration: vm.duration,
            isLive: vm.isLivePlayback,
            isDismissed: vm.endCardsDismissed)
    }

    var body: some View {
        let cards = visibleCards
        if !cards.isEmpty {
            ZStack(alignment: .topTrailing) {
                EndCardOverlay(cards: cards, currentTime: vm.currentTime, onSelect: onSelect)
                Button {
                    vm.dismissEndCards()
                } label: {
                    Image(systemName: AppSymbol.xmark)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.black.opacity(0.68), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("Dismiss end cards")
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.endCardsDismissButton)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.endCardsOverlay)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: cards.map(\.id))
        }
    }
}
#endif  // !os(tvOS)
