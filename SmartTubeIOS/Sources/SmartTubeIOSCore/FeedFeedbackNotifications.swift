import Foundation

// MARK: - Feed feedback notification names
//
// Posted by VideoCardView when the user selects a feed feedback action
// (Not Interested, Don't Like, Don't Recommend Channel).
// Defined here in SmartTubeIOSCore so ViewModels can observe without
// importing the SmartTubeIOS UI module.

public extension Notification.Name {
    /// Posted when a specific video should be removed from the current feed.
    /// userInfo key: "videoId" (String)
    static let hideVideoFromFeed = Notification.Name("com.smarttube.hideVideoFromFeed")
    /// Posted when all videos from a channel should be removed from the current feed.
    /// userInfo key: "channelId" (String)
    static let hideChannelFromFeed = Notification.Name("com.smarttube.hideChannelFromFeed")
    /// Posted by WatchLaterMembershipStore when this app adds or removes a Watch Later video,
    /// so an open Watch Later list updates without a refresh (#157).
    /// userInfo keys: "videoId" (String), "added" (Bool)
    static let watchLaterDidChange = Notification.Name("com.smarttube.watchLaterDidChange")
    /// Posted by AuthService when the user switches to another channel (Brand Account),
    /// so signed-in feeds reload under the new identity.
    static let activeChannelDidChange = Notification.Name("com.smarttube.activeChannelDidChange")
    /// Posted by AuthService when the active Google account changes (switch,
    /// sign-in completion for an added account, sign-out fallback). AppEntry
    /// syncs the API token/SAPISID, Spotlight, widget and feed reloads.
    static let activeAccountDidChange = Notification.Name("com.smarttube.activeAccountDidChange")
    /// Posted (on `NotificationCenter.default`) when network connectivity
    /// returns after being unavailable (PL-01). The poster lives in the
    /// network-monitoring layer; playback (AVPlayer + TOS) consumes it to
    /// make one bounded reconnect attempt per return to connectivity via
    /// `PlaybackReconnectPolicy` — see `PlaybackReconnectPolicy.swift`.
    /// The literal name is the contract: posters that cannot import this
    /// module's constants must post exactly this string.
    static let networkDidBecomeAvailable = Notification.Name("com.tufein.networkDidBecomeAvailable")
}
