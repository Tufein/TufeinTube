import SmartTubeIOSCore
import SwiftUI

// MARK: - Regular-width video grid (UX-07)

/// Pure layout decision for the two-column regular-width video grids in
/// Search and Library (shared by both views; defined once here).
///
/// `VideoGridSection` picks its column count from the `isLandscapeLayout`
/// environment value (window wider than tall, set by `RootView`) and the
/// user's portrait/landscape column settings. Window aspect is the wrong
/// signal on iPad: in portrait — or in a wide Stage Manager / split-view
/// slice of a portrait window — the container is regular-width with room
/// for two columns, yet the window is not landscape, so the grid fell back
/// to the portrait column count (1 by default).
///
/// - Regular width (`horizontalSizeClass == .regular`): always use the
///   landscape column count (2 by default), whatever the window aspect.
/// - Compact width: pass the ambient landscape flag through unchanged, so
///   iPhone layout is exactly the pre-existing behaviour (portrait window →
///   portrait columns; landscape window → landscape columns).
///
/// Compact-thumbnail list mode is unaffected: `VideoGridSection` ignores
/// the flag there and keeps its single-column list (an explicit user
/// setting). The grid keeps its existing identity-reset behaviour on
/// column changes (see `VideoGridSection`, issue #82), so rotation and
/// Stage Manager resizes recreate the grid with the correct hit-testing.
enum RegularWidthLayout {
    static func usesLandscapeVideoGrid(isRegularWidth: Bool, isLandscapeLayout: Bool) -> Bool {
        isRegularWidth || isLandscapeLayout
    }
}

// MARK: - SearchView
//
// Search interface with live suggestions and paginated results.
// Mirrors the Android `SearchTagsActivity`.

public struct SearchView: View {
    @Environment(SearchViewModel.self) private var vm
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @Environment(\.appTheme) private var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var voiceController = VoiceSearchController()
    @State private var micPulse = false
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: PlaylistInfo?
    @State private var channelDestination: ChannelDestination?
    @State private var showFilterSheet = false
    @State private var networkMonitor = NetworkStatusMonitor.shared
    @State private var reconnectRetryPolicy = ReconnectRetryPolicy()
    @FocusState private var isSearchFocused: Bool
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            NetworkStatusBanner(monitor: networkMonitor)
            if !vm.query.isEmpty {
                filterChipsRow
            }
            Group {
                #if os(tvOS)
                if vm.isLoading || hasResultsContent {
                    resultsView
                } else if vm.query.isEmpty {
                    suggestionsListView
                } else if let error = vm.error {
                    errorStateView(error)
                } else {
                    noResultsView
                }
                #else
                if isSearchFocused {
                    suggestionsListView
                } else if vm.isLoading || hasResultsContent {
                    resultsView
                } else if vm.query.isEmpty {
                    suggestionsListView
                } else if let error = vm.error {
                    errorStateView(error)
                } else {
                    noResultsView
                }
                #endif
            }
        }
        #if os(tvOS)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #elseif os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationDestination(item: $selectedPlaylist) { playlist in
            PlaylistView(playlistId: playlist.id, playlistTitle: playlist.title, api: api)
        }
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        .sheet(isPresented: $showFilterSheet) {
            SearchFilterSheet(current: vm.filter) { newFilter in
                vm.applyFilter(newFilter)
            }
        }
        .task(id: vm.query) { await vm.updateSuggestions(for: vm.query) }
        .onChange(of: isSearchFocused) { _, focused in
            if focused { Task { await vm.updateSuggestions(for: vm.query) } }
        }
        .onChange(of: vm.query) { _, _ in
            if vm.error != nil { vm.error = nil }
        }
        .onChange(of: voiceController.isListening) { _, listening in
            micPulse = listening
        }
        .alert("Voice Search Unavailable", isPresented: voiceErrorBinding) {
            #if os(iOS)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            #endif
            Button("Cancel", role: .cancel) {
                voiceController.dismissError()
            }
        } message: {
            Text(voiceErrorMessage, bundle: .module)
        }
        .onAppear {
            networkMonitor.start()
        }
        .onDisappear {
            networkMonitor.stop()
            // Never leave the microphone running after leaving Search.
            voiceController.stop()
        }
        .onChange(of: networkMonitor.isOnline) { wasOnline, isOnline in
            guard !wasOnline, isOnline else { return }
            retrySearchAfterReconnect()
        }
    }

    // MARK: - Search bar

    private var searchBar: some View {
        @Bindable var vm = vm
        return HStack(spacing: 8) {
            Image(systemName: AppSymbol.search)
                .foregroundStyle(.secondary)
            TextField("Search YouTube", text: $vm.query)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .searchAccessibilityID(AccessibilityID.Search.bar)
                #if os(iOS)
            .textInputAutocapitalization(.never)
                #endif
                .onSubmit {
                    vm.search()
                    isSearchFocused = false
                }
            #if os(iOS)
            micButton
            #endif
            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                } label: {
                    Image(systemName: AppSymbol.xmarkCircle)
                        .foregroundStyle(.secondary)
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search", bundle: .module))
                .searchAccessibilityID(AccessibilityID.Search.clearButton)
            }
            Button {
                showFilterSheet = true
            } label: {
                Image(
                    systemName: vm.filter.isDefault
                        ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                )
                .foregroundStyle(vm.filter.isDefault ? .secondary : appTheme.brandAccent)
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Search filters", bundle: .module))
            .searchAccessibilityID(AccessibilityID.Search.filterButton)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.9)
        )
        .shadow(color: DesignTokens.Overlay.mediaScrim(opacity: 0.28), radius: 8, y: 3)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: - Results

    private var hasResultsContent: Bool {
        !vm.results.isEmpty || !vm.channels.isEmpty || !vm.playlists.isEmpty
    }

    /// UX-07: in regular width the results grid uses the landscape column
    /// count (two columns by default) even in a portrait window; in compact
    /// width this is the ambient flag, so iPhone layout is unchanged.
    private var usesLandscapeVideoGrid: Bool {
        RegularWidthLayout.usesLandscapeVideoGrid(
            isRegularWidth: horizontalSizeClass == .regular,
            isLandscapeLayout: isLandscapeLayout
        )
    }

    private var resultsView: some View {
        let hideShorts = store.settings.hideShorts
        let hideLiveShorts = store.settings.hideLiveShorts
        let hideVideoPremieres = store.settings.hideVideoPremieres
        let filterPolicy = ContentFilterPolicy(settings: store.settings)
        let displayResults = vm.results
            .filter { !hideShorts || !$0.isShort }
            .filter { !hideLiveShorts || !($0.isLive && $0.isShort) }
            .filter { !hideVideoPremieres || !$0.isUpcoming }
            .filter { !filterPolicy.shouldHide($0) }
        let displayChannels = vm.channels
        let displayPlaylists = vm.playlists
        let hasLoadedContent = !displayResults.isEmpty || !displayChannels.isEmpty || !displayPlaylists.isEmpty
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error = vm.error, hasResultsContent {
                    InlineErrorView(
                        title: "Couldn't Load More Results",
                        message: error.localizedDescription,
                        onRetry: { vm.retry() },
                        onDismiss: { vm.error = nil },
                        accessibilityID: AccessibilityID.Search.errorBanner
                    )
                    .padding(.horizontal, DesignTokens.Spacing.lg)
                    .padding(.top, DesignTokens.Spacing.sm)
                }
                if let suggestion = vm.didYouMean, !suggestion.isEmpty {
                    didYouMeanBanner(suggestion)
                }
                if vm.isLoading && !hasLoadedContent {
                    inlineLoadingIndicator
                }
                if !displayResults.isEmpty {
                    VideoGridSection(
                        videos: displayResults,
                        onSelect: { video in
                            let captured = displayResults
                            Task { @MainActor in
                                await CurrentQueueStore.shared.replaceAll(with: captured)
                                let startIdx = captured.firstIndex(where: { $0.id == video.id }) ?? 0
                                let toPlay = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                #if os(iOS)
                                playerRouter.open(video: toPlay, api: api)
                                #else
                                selectedVideo = toPlay
                                #endif
                            }
                        },
                        loadMore: vm.loadMore
                    )
                    .environment(\.isLandscapeLayout, usesLandscapeVideoGrid)
                }
                if !displayChannels.isEmpty {
                    sectionHeader("Channels", accessibilityID: AccessibilityID.Search.channelsSection)
                    ForEach(displayChannels) { channel in
                        Button {
                            channelDestination = ChannelDestination(channelId: channel.id)
                        } label: {
                            SearchChannelRow(channel: channel)
                        }
                        .buttonStyle(.plain)
                        .pointerHoverHighlight()
                        .searchAccessibilityID(AccessibilityID.Search.channel(channel.id))
                        Divider().padding(.leading, 76)
                    }
                    if !displayResults.isEmpty {
                        Divider().padding(.top, 6)
                    }
                }
                if !displayPlaylists.isEmpty {
                    sectionHeader("Playlists", accessibilityID: AccessibilityID.Search.playlistsSection)
                    ForEach(displayPlaylists) { playlist in
                        Button {
                            selectedPlaylist = playlist
                        } label: {
                            SearchPlaylistRow(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .pointerHoverHighlight()
                        .searchAccessibilityID(AccessibilityID.Search.playlist(playlist.id))
                        Divider().padding(.leading, 108)
                    }
                    if !displayResults.isEmpty {
                        Divider().padding(.top, 6)
                    }
                }
                if vm.isLoading && hasLoadedContent {
                    inlineLoadingIndicator
                } else if !vm.isLoading && vm.hasMore && displayResults.isEmpty {
                    Color.clear
                        .frame(height: 1)
                        .onAppear { vm.loadMore() }
                }
            }
        }
        .searchAccessibilityID(AccessibilityID.Search.results)
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
        #endif
    }

    // MARK: - Suggestions list (history + recommended/live)

    private var suggestionsListView: some View {
        let suggestionsHeader = vm.query.isEmpty ? "Recommended" : "Suggestions"
        return List {
            // History section — only shown when there are matching entries
            if !vm.filteredHistory.isEmpty {
                Section(header: Text("Recent").font(DesignTokens.Typography.caption).foregroundStyle(.secondary)) {
                    ForEach(vm.filteredHistory) { entry in
                        Button {
                            vm.query = entry.query
                            vm.search()
                            isSearchFocused = false
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                Text(entry.query)
                                    .foregroundStyle(.primary)
                                Spacer()
                                #if os(iOS)
                                Image(systemName: AppSymbol.xmark)
                                    .foregroundStyle(.secondary)
                                    .font(DesignTokens.Typography.caption)
                                    .frame(
                                        width: DesignTokens.Layout.minTapTarget,
                                        height: DesignTokens.Layout.minTapTarget
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        vm.removeHistoryEntry(entry.query)
                                    }
                                    .accessibilityLabel(
                                        Text("Remove \(entry.query) from history", bundle: .module)
                                    )
                                    .accessibilityAddTraits(.isButton)
                                #endif
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .searchAccessibilityID(AccessibilityID.Search.historyRow(entry.query))
                    }
                    Button(role: .destructive) {
                        vm.clearHistory()
                    } label: {
                        Text("Clear History")
                            .font(DesignTokens.Typography.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .searchAccessibilityID(AccessibilityID.Search.historyClearAll)
                }
            }

            // Suggestions / Recommended section (existing behaviour)
            Section(header: Text(suggestionsHeader).font(DesignTokens.Typography.caption).foregroundStyle(.secondary)) {
                ForEach(vm.suggestions, id: \.self) { suggestion in
                    Button {
                        vm.query = suggestion
                        vm.search()
                        isSearchFocused = false
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: AppSymbol.search)
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            Text(suggestion)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .foregroundStyle(.secondary)
                                .font(DesignTokens.Typography.caption)
                                .frame(
                                    width: DesignTokens.Layout.minTapTarget,
                                    height: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    vm.query = suggestion
                                }
                                .accessibilityLabel(Text("Use suggestion", bundle: .module))
                                .accessibilityAddTraits(.isButton)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
        .searchAccessibilityID(AccessibilityID.Search.suggestionsContainer)
        // Tapping empty list space (outside a row) must dismiss the keyboard.
        // Task #202: the resultsView and noResultsView already had this gesture
        // but suggestionsListView (shown while keyboard is open) was missing it.
        // .contentShape(Rectangle()) makes the transparent empty space tappable.
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
    }

}

// MARK: - SearchView accessibility helper

private extension View {
    func searchAccessibilityID(_ identifier: String) -> some View {
        accessibilityIdentifier(identifier)
    }
}

// MARK: - SearchView state helpers

extension SearchView {
    var inlineLoadingIndicator: some View {
        ProgressView {
            Text("Loading…", bundle: .module)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(DesignTokens.Spacing.lg)
        .accessibilityIdentifier(AccessibilityID.Search.loadingIndicator)
    }

    func errorStateView(_ error: Error) -> some View {
        LoadStateView(
            title: "Couldn't Load Results",
            systemImage: AppSymbol.warning,
            message: error.localizedDescription,
            onRetry: { vm.retry() },
            accessibilityID: AccessibilityID.Search.errorState
        )
    }

    func sectionHeader(_ title: LocalizedStringKey, accessibilityID: String) -> some View {
        Text(title)
            .font(DesignTokens.Typography.headline)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityIdentifier(accessibilityID)
    }

    func didYouMeanBanner(_ suggestion: String) -> some View {
        Button {
            vm.applyDidYouMean()
            isSearchFocused = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: AppSymbol.search)
                    .foregroundStyle(.tint)
                (Text("Did you mean: ") + Text(suggestion).bold())
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .searchAccessibilityID(AccessibilityID.Search.didYouMean)
    }

    var noResultsView: some View {
        VStack(spacing: 0) {
            if let suggestion = vm.didYouMean, !suggestion.isEmpty {
                didYouMeanBanner(suggestion)
            }
            LoadStateView(
                title: "No results for \"\(vm.query)\"",
                systemImage: AppSymbol.questionCircle,
                tone: .neutral,
                accessibilityID: AccessibilityID.Search.noResults
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical)
        #if os(iOS)
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
        #endif
    }
    /// Auto-retry the current search exactly once per offline → online
    /// transition, and only when there is a query whose last attempt errored
    /// (and no search is already in flight). Successful results are never
    /// re-run just because connectivity flapped.
    private func retrySearchAfterReconnect() {
        let hasQuery = !vm.query.trimmingCharacters(in: .whitespaces).isEmpty
        let canRetry = hasQuery && vm.error != nil && !vm.isLoading
        guard
            reconnectRetryPolicy.consume(
                transitionID: networkMonitor.onlineTransitionCount,
                canRetry: canRetry
            )
        else { return }
        vm.retry()
    }

    // MARK: - Active filter chips

    @ViewBuilder
    private var filterChipsRow: some View {
        if !vm.filter.isDefault {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if vm.filter.sortOrder != .relevance {
                        FilterChip(label: LocalizedStringKey(vm.filter.sortOrder.label)) {
                            var updatedFilter = vm.filter
                            updatedFilter.sortOrder = .relevance
                            vm.applyFilter(updatedFilter)
                        }
                    }
                    if vm.filter.uploadDate != .anytime {
                        FilterChip(label: LocalizedStringKey(vm.filter.uploadDate.label)) {
                            var updatedFilter = vm.filter
                            updatedFilter.uploadDate = .anytime
                            vm.applyFilter(updatedFilter)
                        }
                    }
                    if vm.filter.type != .any {
                        FilterChip(label: LocalizedStringKey(vm.filter.type.label)) {
                            var updatedFilter = vm.filter
                            updatedFilter.type = .any
                            vm.applyFilter(updatedFilter)
                        }
                    }
                    if vm.filter.duration != .any {
                        FilterChip(label: LocalizedStringKey(vm.filter.duration.label)) {
                            var updatedFilter = vm.filter
                            updatedFilter.duration = .any
                            vm.applyFilter(updatedFilter)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            Divider()
        }
    }

    // MARK: - Voice search (W11)

    /// Alert presentation for voice-search errors, following the
    /// `DownloadsView` binding pattern: shown while the controller carries
    /// an error, dismissed back to `.idle` on Cancel.
    private var voiceErrorBinding: Binding<Bool> {
        Binding(
            get: { voiceController.currentError != nil },
            set: { if !$0 { voiceController.dismissError() } }
        )
    }

    /// Per-error guidance copy. Permission cases point at Settings; every
    /// other case honestly falls back to typing.
    private var voiceErrorMessage: LocalizedStringKey {
        switch voiceController.currentError {
        case .speechRecognitionDenied:
            return
                "Speech recognition is turned off for TufeinTube. Enable it in Settings to dictate your search, or type it instead."
        case .microphoneDenied:
            return
                "Microphone access is turned off for TufeinTube. Enable it in Settings to dictate your search, or type it instead."
        case .permissionRestricted:
            return "Voice search is restricted on this device. Type your search instead."
        case .unsupportedPlatform:
            return "Voice search isn't available on this device. Type your search instead."
        case .recognizerUnavailable:
            return "Speech recognition is currently unavailable. Type your search instead."
        case .recognitionFailed, .audioSessionFailed:
            return
                "Voice search didn't work. Check that nothing else is using the microphone, or type your search instead."
        case nil:
            return ""
        }
    }

    /// Toggles dictation from the mic button.
    ///
    /// Transcript flow mirrors typed input exactly: interim results stream
    /// into `vm.query`, which drives the existing debounced suggestions
    /// (`.task(id: vm.query)`) — but no full search runs while dictating.
    /// The search runs once, on stop or on the final transcript, mirroring
    /// `TextField.onSubmit`. This avoids a search-per-interim-result storm
    /// and never double-searches. Dictation replaces any existing query
    /// text (the transcript *is* the new query).
    private func toggleVoiceDictation() {
        if voiceController.isListening {
            voiceController.stop()
            commitDictatedSearch()
        } else {
            wireTranscriptCallback()
            Task { await voiceController.start() }
        }
    }

    private func wireTranscriptCallback() {
        let vm = vm
        let focus = $isSearchFocused
        voiceController.onTranscript = { text, isFinal in
            vm.query = text
            if isFinal {
                commitDictatedSearch(vm: vm, focus: focus)
            }
        }
    }

    private func commitDictatedSearch() {
        commitDictatedSearch(vm: vm, focus: $isSearchFocused)
    }

    private func commitDictatedSearch(vm: SearchViewModel, focus: FocusState<Bool>.Binding) {
        guard !vm.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        vm.search()
        focus.wrappedValue = false
    }

    #if os(iOS)
    /// Microphone toggle in the search bar, between the text field and the
    /// clear/filter buttons. While listening the glyph turns red and pulses;
    /// the pulse is fully disabled under Reduce Motion (static red glyph).
    private var micButton: some View {
        let listening = voiceController.isListening
        return Button {
            toggleVoiceDictation()
        } label: {
            Image(systemName: listening ? "mic.fill" : "mic")
                .foregroundStyle(listening ? Color.red : Color.secondary)
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
                .scaleEffect(listening && micPulse && !reduceMotion ? 1.22 : 1.0)
                .animation(
                    listening && !reduceMotion
                        ? .easeInOut(duration: 0.55).repeatForever(autoreverses: true) : nil,
                    value: micPulse
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(listening ? "Stop voice search" : "Voice search", bundle: .module))
        // No AccessibilityID.Search constant exists for the mic button yet
        // (AccessibilityID.swift is owned by another W11 agent this wave);
        // use the literal in the established "search.<name>Button" form until
        // the integrator hoists it to `AccessibilityID.Search.voiceButton`.
        // swiftlint:disable:next raw_accessibility_identifier
        .accessibilityIdentifier("search.voiceButton")
    }
    #endif

}
