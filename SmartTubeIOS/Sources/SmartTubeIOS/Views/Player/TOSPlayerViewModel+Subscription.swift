#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let subscriptionLog = Logger(subsystem: "com.void.smarttube.app", category: "TOSPlayer")

// MARK: - Channel subscription

extension TOSPlayerViewModel {

    /// Toggles the subscription for the playing video's channel (optimistic UI, rollback
    /// on failure). Requires the authenticated InnerTube session; the caller only shows
    /// the button when `AuthService.isSignedIn`.
    func toggleChannelSubscription() {
        guard let channelId, !channelId.isEmpty, !isUpdatingChannelSubscription else { return }
        let target = !channelSubscribed
        channelSubscribed = target
        isUpdatingChannelSubscription = true
        Task { [weak self] in
            guard let self else { return }
            do {
                if target {
                    try await self.api.subscribe(channelId: channelId)
                } else {
                    try await self.api.unsubscribe(channelId: channelId)
                }
                subscriptionLog.notice(
                    "[subscription] channelId=\(channelId, privacy: .public) subscribed=\(target, privacy: .public)")
            } catch {
                self.channelSubscribed = !target
                subscriptionLog.notice(
                    "[subscription] failed channelId=\(channelId, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
            self.isUpdatingChannelSubscription = false
        }
    }

}
#endif
