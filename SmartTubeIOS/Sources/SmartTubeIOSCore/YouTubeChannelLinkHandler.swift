import Foundation

// MARK: - YouTubeChannelLinkHandler
//
// Normalizes the channel references accepted by App Intents (and shared URLs)
// into the channel identifier ChannelViewModel understands: either a `UC…`
// channel ID or a `@handle`.

public enum YouTubeChannelLinkHandler {

    /// Accepts a full YouTube channel URL, a bare `@handle`, or a `UC…` channel ID.
    public static func channelID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = normalizedIdentifier(trimmed) {
            return direct
        }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate), let channel = channelID(from: url) else { return nil }
        return channel
    }

    /// Extracts a channel reference from a YouTube URL.
    public static func channelID(from url: URL) -> String? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "youtube" || scheme == "vnd.youtube" {
            let parts = url.pathComponents.filter { $0 != "/" }
            if url.host?.lowercased() == "channel", let first = parts.first {
                return normalizedIdentifier(first)
            }
            if let first = parts.first, first.hasPrefix("@") || first.hasPrefix("UC") {
                return normalizedIdentifier(first)
            }
            return nil
        }

        guard scheme == "https" || scheme == "http" else { return nil }
        guard let host = url.host?.lowercased() else { return nil }
        let allowedHosts: Set<String> = [
            "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
            "youtube-nocookie.com", "www.youtube-nocookie.com",
        ]
        guard allowedHosts.contains(host) else { return nil }

        let parts = url.pathComponents.filter { $0 != "/" }
        guard let first = parts.first, !first.isEmpty else { return nil }

        // /@handle, /@handle/videos
        if first.hasPrefix("@") {
            return normalizedIdentifier(first)
        }

        // /channel/UC…, /c/name, /user/name
        let segment = first.lowercased()
        if segment == "channel" || segment == "c" || segment == "user", parts.count >= 2 {
            let value = parts[1].removingPercentEncoding ?? parts[1]
            if segment == "channel" {
                return normalizedIdentifier(value)
            }
            let handle = value.hasPrefix("@") ? value : "@\(value)"
            return normalizedIdentifier(handle)
        }

        return nil
    }

    private static func normalizedIdentifier(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if value.hasPrefix("@") {
            let handle = String(value.dropFirst())
            guard !handle.isEmpty,
                handle.unicodeScalars.allSatisfy({ allowedHandleCharacters.contains($0) })
            else { return nil }
            return value
        }

        if value.hasPrefix("UC") {
            guard value.count >= 3,
                value.unicodeScalars.allSatisfy({ allowedIDCharacters.contains($0) })
            else { return nil }
            return value
        }

        return nil
    }

    private static let allowedHandleCharacters = CharacterSet.alphanumerics.union(
        CharacterSet(charactersIn: "._-"))
    private static let allowedIDCharacters = CharacterSet.alphanumerics.union(
        CharacterSet(charactersIn: "_-"))
}
