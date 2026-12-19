#if !os(tvOS)
import Foundation

/// Embed URL / wrapper-page construction for the TOS player.
///
/// Extracted verbatim from `TOSPlayerViewModel.loadEmbed` (and the TV
/// user-agent assignment in its `init`): every query item, parameter
/// value and the HTML wrapper template are unchanged.
enum TOSPlayerEmbedFactory {

    /// Origin of the wrapper page loaded around the cross-origin embed
    /// `<iframe>`. Used as the embed URL's `origin` query item and as the
    /// `baseURL` for `loadHTMLString`. Must not be youtube.com — that
    /// would trigger YouTube's self-embed detection.
    static let wrapperOrigin = "https://www.example.com"

    static let wrapperBaseURL = URL(string: wrapperOrigin)!

    /// TV user agent so YouTube serves the TV player variant of the embed.
    static let userAgent =
        "Mozilla/5.0 (SMART-TV; Linux; Tizen 5.0) " + "AppleWebKit/537.36 (KHTML, like Gecko) "
        + "SamsungBrowser/2.1 Chrome/56.0.2924.0 TV Safari/537.36"

    static func embedURL(videoId: String, startTime: Double) -> URL {
        var comps = URLComponents(string: "https://www.youtube.com/embed/\(videoId)")!
        comps.queryItems = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "mute", value: "1"),
            URLQueryItem(name: "controls", value: "1"),
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "iv_load_policy", value: "3"),
            URLQueryItem(name: "start", value: "\(Int(startTime))"),
            URLQueryItem(name: "origin", value: wrapperOrigin),
        ]
        return comps.url!
    }

    static func htmlWrapper(embedURL: URL) -> String {
        return """
            <!DOCTYPE html>
            <html>
            <head>
                <meta name="viewport" content="width=device-width,initial-scale=1">
                <style>
                    html,body,iframe{margin:0;padding:0;border:0;width:100%;height:100%;background:#000}
                    iframe{position:absolute;top:0;left:0}
                </style>
            </head>
            <body>
                <iframe id="yt"
                    src="\(embedURL.absoluteString)"
                    frameborder="0"
                    allow="autoplay; encrypted-media; fullscreen; picture-in-picture"
                    allowfullscreen>
                </iframe>
            </body>
            </html>
            """
    }
}
#endif
