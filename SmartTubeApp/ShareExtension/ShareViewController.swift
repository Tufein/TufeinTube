import SmartTubeIOSCore
import UIKit
import UniformTypeIdentifiers
import os

private let shareLog = Logger(subsystem: "com.void.smarttube.app.shareextension", category: "Share")

// MARK: - ShareViewController
//
// Presents a compact sheet with an "Open in SmartTube" button. The button tap
// is user-initiated, which is required for `extensionContext?.open(_:)` to
// reliably launch the containing app from a Share Extension in modern iOS —
// programmatic (non-user-initiated) calls are not honoured when the host is a
// third-party app such as the YouTube app.
//
// Handoff uses `smarttube://` URL routes so opening/actions work even when the optional
// App Group container is unavailable. The shared App Group UserDefaults keys are still
// written as a fallback when the URL handoff cannot be opened, so older app builds and
// manual-open flows keep working.

final class ShareViewController: UIViewController {

    private static let appGroup = SharedAppGroup.identifier
    private static let pendingKey = SharedAppGroup.PendingKey.videoID
    private static let pendingWatchLaterKey = SharedAppGroup.PendingKey.watchLaterVideoID
    private static let pendingQueueKey = SharedAppGroup.PendingKey.queueVideoID
    private static let pendingRSSFeedKey = SharedAppGroup.PendingKey.rssFeedURL

    // Set after successful URL extraction; nil means extraction failed or pending.
    private var deeplink: URL?
    private var resolvedVideoID: String?
    private var resolvedFeedURL: URL?

    // MARK: - UI

    private let spinner: UIActivityIndicatorView = {
        let v = UIActivityIndicatorView(style: .medium)
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let openButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "Open in SmartTube"
        config.cornerStyle = .large
        config.baseBackgroundColor = UIColor(red: 0.40, green: 0.20, blue: 0.80, alpha: 1)
        let b = UIButton(configuration: config)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let watchLaterButton: UIButton = {
        var config = UIButton.Configuration.bordered()
        config.title = "Add to Watch Later"
        config.cornerStyle = .large
        config.baseForegroundColor = UIColor(red: 0.40, green: 0.20, blue: 0.80, alpha: 1)
        config.image = UIImage(
            systemName: "clock.badge.plus",
            withConfiguration: UIImage.SymbolConfiguration(scale: .small)
        )
        config.imagePadding = 6
        let b = UIButton(configuration: config)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let addToQueueButton: UIButton = {
        var config = UIButton.Configuration.bordered()
        config.title = "Add to Queue"
        config.cornerStyle = .large
        config.baseForegroundColor = UIColor(red: 0.40, green: 0.20, blue: 0.80, alpha: 1)
        config.image = UIImage(
            systemName: "list.bullet.indent",
            withConfiguration: UIImage.SymbolConfiguration(scale: .small)
        )
        config.imagePadding = 6
        let b = UIButton(configuration: config)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let addToRSSButton: UIButton = {
        var config = UIButton.Configuration.bordered()
        config.title = "Add to RSS Feeds"
        config.cornerStyle = .large
        config.baseForegroundColor = UIColor(red: 0.20, green: 0.50, blue: 0.20, alpha: 1)
        config.image = UIImage(
            systemName: "dot.radiowaves.left.and.right",
            withConfiguration: UIImage.SymbolConfiguration(scale: .small)
        )
        config.imagePadding = 6
        let b = UIButton(configuration: config)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.isHidden = true
        return b
    }()

    private let buttonStack: UIStackView = {
        let sv = UIStackView()
        sv.axis = .vertical
        sv.spacing = 12
        sv.translatesAutoresizingMaskIntoConstraints = false
        sv.isHidden = true
        return sv
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.text = "Looking for video\u{2026}"
        l.textColor = .secondaryLabel
        l.font = .systemFont(ofSize: 15)
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "SmartTube"
        l.font = .systemFont(ofSize: 17, weight: .semibold)
        l.textColor = .label
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let closeButton: UIButton = {
        // Apple-style close button: black SF xmark on a white filled circle
        // with a subtle border — matches the system share sheet dismiss button.
        let symCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        let xmark = UIImage(systemName: "xmark", withConfiguration: symCfg)
        var cfg = UIButton.Configuration.plain()
        cfg.image = xmark
        cfg.baseForegroundColor = UIColor(white: 0.40, alpha: 1)
        cfg.background.backgroundColor = UIColor(white: 0.92, alpha: 1)
        cfg.background.cornerRadius = 15  // half of the 30 pt button size → perfect circle
        cfg.contentInsets = .zero
        let b = UIButton(configuration: cfg)
        b.accessibilityLabel = "Close"
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let headerDivider: UIView = {
        let v = UIView()
        v.backgroundColor = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let logDivider: UIView = {
        let v = UIView()
        v.backgroundColor = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let logLabel: UILabel = {
        let l = UILabel()
        l.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        l.textColor = .tertiaryLabel
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private var logLines: [String] = []

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: view.bounds.width, height: 372)

        buttonStack.addArrangedSubview(openButton)
        buttonStack.addArrangedSubview(watchLaterButton)
        buttonStack.addArrangedSubview(addToQueueButton)
        buttonStack.addArrangedSubview(addToRSSButton)

        view.addSubview(titleLabel)
        view.addSubview(closeButton)
        view.addSubview(headerDivider)
        view.addSubview(spinner)
        view.addSubview(statusLabel)
        view.addSubview(buttonStack)
        view.addSubview(logDivider)
        view.addSubview(logLabel)

        let dividerH = 1.0 / UIScreen.main.scale
        NSLayoutConstraint.activate([
            // Title bar
            titleLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 30),
            closeButton.heightAnchor.constraint(equalToConstant: 30),

            // Header divider
            headerDivider.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            headerDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: dividerH),

            // Spinner — centred in the first-button zone while resolving
            spinner.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 52),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            // Status label (shown during resolution)
            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            // Button stack (shown after resolution)
            buttonStack.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 24),
            buttonStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            buttonStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            openButton.heightAnchor.constraint(equalToConstant: 50),
            watchLaterButton.heightAnchor.constraint(equalToConstant: 50),
            addToQueueButton.heightAnchor.constraint(equalToConstant: 50),
            addToRSSButton.heightAnchor.constraint(equalToConstant: 50),

            // Log section divider
            logDivider.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 220),
            logDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            logDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            logDivider.heightAnchor.constraint(equalToConstant: dividerH),

            // Log label
            logLabel.topAnchor.constraint(equalTo: logDivider.bottomAnchor, constant: 8),
            logLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            logLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            logLabel.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8),
        ])

        spinner.startAnimating()
        openButton.addTarget(self, action: #selector(openButtonTapped), for: .touchUpInside)
        watchLaterButton.addTarget(self, action: #selector(watchLaterButtonTapped), for: .touchUpInside)
        addToQueueButton.addTarget(self, action: #selector(addToQueueButtonTapped), for: .touchUpInside)
        addToRSSButton.addTarget(self, action: #selector(addToRSSButtonTapped), for: .touchUpInside)
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        shareLog.notice("viewDidAppear — starting extraction")
        logEntry("Looking for video\u{2026}")
        Task { @MainActor in await extractAndPrepare() }
    }

    // MARK: - Close

    @objc private func closeButtonTapped() {
        shareLog.notice("closeButtonTapped")
        cancel()
    }

    // MARK: - Log

    private func logEntry(_ message: String) {
        logLines.append(message)
        if logLines.count > 6 { logLines.removeFirst() }
        logLabel.text = logLines.joined(separator: "\n")
    }

    // MARK: - Watch Later

    @objc private func watchLaterButtonTapped() {
        guard let videoID = resolvedVideoID else {
            logEntry("⚠️ no video ID — cannot queue")
            return
        }
        openHandoff(
            route: .addToWatchLater(id: videoID),
            fallbackKey: Self.pendingWatchLaterKey,
            fallbackValue: videoID,
            button: watchLaterButton,
            successTitle: "Added to Watch Later")
    }

    // MARK: - Add to Queue

    @objc private func addToQueueButtonTapped() {
        guard let videoID = resolvedVideoID else {
            logEntry("⚠️ no video ID — cannot add to queue")
            return
        }
        openHandoff(
            route: .addToQueue(id: videoID),
            fallbackKey: Self.pendingQueueKey,
            fallbackValue: videoID,
            button: addToQueueButton,
            successTitle: "Added to Queue")
    }

    // MARK: - User action

    @objc private func openButtonTapped() {
        guard let deeplink else {
            shareLog.error("openButtonTapped — deeplink is nil")
            logEntry("⚠️ deeplink is nil — nothing to open")
            return
        }
        logEntry("Tap → \(deeplink.absoluteString)")
        shareLog.notice("openButtonTapped — \(deeplink.absoluteString, privacy: .public)")

        // Strategy 1: extensionContext?.open() — completion is called on main thread.
        if let ctx = extensionContext {
            logEntry("Trying extensionContext.open…")
            ctx.open(deeplink) { [weak self] success in
                if success {
                    self?.logEntry("✅ extensionContext.open succeeded")
                } else {
                    self?.logEntry("❌ extensionContext.open returned false")
                    guard let self else { return }
                    self.openViaResponderChain(deeplink) { [weak self] opened in
                        if !opened { self?.storePendingVideoFallback() }
                    }
                }
            }
            return
        }

        logEntry("No extensionContext — trying responder chain")
        openViaResponderChain(deeplink) { [weak self] opened in
            if !opened { self?.storePendingVideoFallback() }
        }
    }

    private func openViaResponderChain(_ deeplink: URL, completion: ((Bool) -> Void)? = nil) {
        var responder: UIResponder? = self
        var depth = 0
        while let r = responder {
            depth += 1
            if let app = r as? UIApplication {
                logEntry("UIApplication at depth \(depth), opening…")
                shareLog.notice("dispatching via UIApplication responder chain")
                // Completion is called on main thread per Apple docs.
                app.open(deeplink, options: [:]) { [weak self] success in
                    if success {
                        self?.logEntry("✅ UIApplication.open succeeded")
                    } else {
                        self?.logEntry("❌ UIApplication.open returned false")
                    }
                    completion?(success)
                    self?.extensionContext?.completeRequest(returningItems: nil)
                }
                return
            }
            responder = r.next
        }

        logEntry("❌ No UIApplication in chain (depth \(depth))")
        shareLog.error("no UIApplication found after \(depth) hops")
        completion?(false)
        extensionContext?.completeRequest(returningItems: nil)
    }

    // MARK: - URL-route handoff actions

    /// Opens an action route in the containing app; only writes the legacy App Group
    /// pending key if the URL cannot be opened, so the action is never applied twice.
    private func openHandoff(
        route: SmartTubeRoute,
        fallbackKey: String,
        fallbackValue: String,
        button: UIButton,
        successTitle: String
    ) {
        let routeURL = route.url
        shareLog.notice("handoff route \(routeURL.absoluteString, privacy: .public)")
        let finish: (Bool) -> Void = { [weak self] opened in
            self?.finishHandoff(
                opened: opened,
                fallbackKey: fallbackKey,
                fallbackValue: fallbackValue,
                button: button,
                successTitle: successTitle)
        }
        if let ctx = extensionContext {
            ctx.open(routeURL) { [weak self] success in
                if success {
                    finish(true)
                } else {
                    self?.logEntry("❌ extensionContext.open returned false")
                    self?.openViaResponderChain(routeURL, completion: finish)
                }
            }
            return
        }
        openViaResponderChain(routeURL, completion: finish)
    }

    private func finishHandoff(
        opened: Bool,
        fallbackKey: String,
        fallbackValue: String,
        button: UIButton,
        successTitle: String
    ) {
        if opened {
            logEntry("✅ Opened SmartTube")
            markSubmitted(button, title: successTitle)
        } else if writePendingFallback(fallbackValue, key: fallbackKey) {
            logEntry("✅ Queued — open SmartTube to apply")
            markSubmitted(button, title: successTitle)
        } else {
            logEntry("❌ Could not open SmartTube")
        }
    }

    private func markSubmitted(_ button: UIButton, title: String) {
        button.isEnabled = false
        var cfg = button.configuration
        cfg?.title = title
        button.configuration = cfg
    }

    @discardableResult
    private func writePendingFallback(_ value: String, key: String) -> Bool {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return false }
        defaults.set(value, forKey: key)
        defaults.synchronize()
        return true
    }

    private func storePendingVideoFallback() {
        guard let videoID = resolvedVideoID else { return }
        if writePendingFallback(videoID, key: Self.pendingKey) {
            logEntry("App Group written — open SmartTube manually")
        } else {
            logEntry("❌ Could not open SmartTube")
        }
    }

    // MARK: - Extraction

    @MainActor
    private func extractAndPrepare() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            shareLog.error("No inputItems — cancelling")
            cancel()
            return
        }

        shareLog.notice("inputItems count: \(items.count, privacy: .public)")

        guard let videoID = await resolveVideoID(from: items) else {
            // Not a video URL — check if it's a YouTube RSS feed URL.
            if let rssURL = await resolveRSSFeedURL(from: items) {
                showRSSFeedUI(url: rssURL)
                return
            }
            shareLog.error("No YouTube URL found")
            spinner.stopAnimating()
            spinner.isHidden = true
            statusLabel.text = "Cannot find a YouTube video URL."
            statusLabel.textColor = .secondaryLabel
            try? await Task.sleep(for: .seconds(2))
            cancel()
            return
        }

        shareLog.notice("videoID: \(videoID, privacy: .public)")
        resolvedVideoID = videoID
        // Primary handoff is the `smarttube://video/<id>` URL route; the App Group pending
        // key is only written as a fallback if opening the URL fails (see openButtonTapped).
        deeplink = SmartTubeRoute.video(id: videoID).url

        // Show both action buttons — user tap required for extensionContext.open
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.isHidden = true
        buttonStack.isHidden = false
    }

    // MARK: - RSS Feed detection

    /// Returns the first YouTube RSS feed URL found in the extension items, or nil.
    private func resolveRSSFeedURL(from items: [NSExtensionItem]) async -> URL? {
        for item in items {
            for provider in item.attachments ?? [] {
                guard let url = await loadURL(from: provider, index: 0) else { continue }
                if RSSFeedInfo.isYouTubeRSSFeed(url) { return url }
                // Also accept channel page URLs: https://www.youtube.com/channel/CHANNEL_ID
                if url.host?.lowercased() == "www.youtube.com",
                    url.pathComponents.count >= 3,
                    url.pathComponents[1] == "channel",
                    let channelId = url.pathComponents.dropFirst(2).first,
                    !channelId.isEmpty,
                    let rssURL = RSSFeedInfo.feedURL(for: channelId)
                {
                    return rssURL
                }
            }
        }
        return nil
    }

    @MainActor
    private func showRSSFeedUI(url: URL) {
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.isHidden = true
        // Show only the RSS button; hide video-specific buttons.
        openButton.isHidden = true
        watchLaterButton.isHidden = true
        addToQueueButton.isHidden = true
        addToRSSButton.isHidden = false
        resolvedFeedURL = url
        deeplink = nil
        buttonStack.isHidden = false
        logEntry("RSS feed detected — tap to subscribe")
        shareLog.notice("RSS feed URL: \(url.absoluteString, privacy: .public)")
    }

    // MARK: - Add to RSS Feeds

    @objc private func addToRSSButtonTapped() {
        guard let feedURL = resolvedFeedURL else {
            logEntry("⚠️ no feed URL")
            return
        }
        openHandoff(
            route: .addRSSFeed(url: feedURL),
            fallbackKey: Self.pendingRSSFeedKey,
            fallbackValue: feedURL.absoluteString,
            button: addToRSSButton,
            successTitle: "Added to RSS Feeds")
    }

    // MARK: - URL resolution

    /// Extracts all candidate URLs from the NSExtensionItem list, then runs each
    /// through `URLVideoResolver` (direct parse → redirect chain → scrape).
    /// Returns the first video ID found, or `nil`.
    private func resolveVideoID(from items: [NSExtensionItem]) async -> String? {
        let resolver = URLVideoResolver()
        for (i, item) in items.enumerated() {
            let attachments = item.attachments ?? []
            shareLog.notice("item[\(i, privacy: .public)] attachments: \(attachments.count, privacy: .public)")
            for (j, provider) in attachments.enumerated() {
                shareLog.notice(
                    "  provider[\(j, privacy: .public)] types: \(provider.registeredTypeIdentifiers.joined(separator: ", "), privacy: .public)"
                )
                guard let url = await loadURL(from: provider, index: j) else { continue }
                logEntry("Checking: \(url.host ?? url.absoluteString)\u{2026}")
                let progress: @Sendable (String) -> Void = { [weak self] message in
                    Task { @MainActor [weak self] in self?.logEntry(message) }
                }
                if let id = await resolver.resolve(url: url, onProgress: progress) {
                    return id
                }
            }
        }
        return nil
    }

    /// Tries `public.url` first, then `public.plain-text` as a fallback.
    private func loadURL(from provider: NSItemProvider, index j: Int) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier)
            shareLog.notice(
                "  provider[\(j, privacy: .public)] url loaded: \(String(describing: loaded), privacy: .public)")
            if let u = loaded as? URL { return u }
            if let s = loaded as? String { return URL(string: s) }
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
            if let s = loaded as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                shareLog.notice("  provider[\(j, privacy: .public)] text fallback: \(trimmed, privacy: .public)")
                return URL(string: trimmed)
            }
        }
        return nil
    }

    // MARK: - Cancel

    private func cancel() {
        shareLog.notice("cancel() called")
        extensionContext?.cancelRequest(
            withError: NSError(domain: "com.void.smarttube.share", code: 0, userInfo: nil)
        )
    }
}
