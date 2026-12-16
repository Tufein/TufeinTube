import SmartTubeIOSCore
import SwiftUI

// MARK: - SearchView
//
// Search interface with live suggestions and paginated results.
// Mirrors the Android `SearchTagsActivity`.

public struct SearchView: View {
    @Environment(SearchViewModel.self) private var vm
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: PlaylistInfo?
    @State private var channelDestination: ChannelDestination?
    @State private var showFilterSheet = false
    @FocusState private var isSearchFocused: Bool
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if !vm.query.isEmpty {
                filterChipsRow
            }
            Group {
                #if os(tvOS)
                if vm.isLoading || hasResultsContent {
                    resultsView
                } else if vm.query.isEmpty {
                    suggestionsListView
                } else {
                    noResultsView
                }
                #else
                if isSearchFocused {
                    suggestionsListView
                } else if vm.isLoading || hasResultsContent {
                    resultsView
                } else if !vm.query.isEmpty {
                    noResultsView
                } else {
                    suggestionsListView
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
                .searchAccessibilityID("search.bar")
                #if os(iOS)
            .textInputAutocapitalization(.never)
                #endif
                .onSubmit {
                    vm.search()
                    isSearchFocused = false
                }
            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                } label: {
                    Image(systemName: AppSymbol.xmarkCircle)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .searchAccessibilityID("search.clearButton")
            }
            Button {
                showFilterSheet = true
            } label: {
                Image(
                    systemName: vm.filter.isDefault
                        ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                )
                .foregroundStyle(vm.filter.isDefault ? .secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .searchAccessibilityID("search.filterButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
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

    // MARK: - Results

    private var hasResultsContent: Bool {
        !vm.results.isEmpty || !vm.channels.isEmpty || !vm.playlists.isEmpty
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
                if let suggestion = vm.didYouMean, !suggestion.isEmpty {
                    didYouMeanBanner(suggestion)
                }
                if vm.isLoading && !hasLoadedContent {
                    ProgressView().frame(maxWidth: .infinity).padding()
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
                }
                if !displayChannels.isEmpty {
                    sectionHeader("Channels", accessibilityID: "search.channelsSection")
                    ForEach(displayChannels) { channel in
                        Button {
                            channelDestination = ChannelDestination(channelId: channel.id)
                        } label: {
                            SearchChannelRow(channel: channel)
                        }
                        .buttonStyle(.plain)
                        .searchAccessibilityID("search.channel.\(channel.id)")
                        Divider().padding(.leading, 76)
                    }
                    if !displayResults.isEmpty {
                        Divider().padding(.top, 6)
                    }
                }
                if !displayPlaylists.isEmpty {
                    sectionHeader("Playlists", accessibilityID: "search.playlistsSection")
                    ForEach(displayPlaylists) { playlist in
                        Button {
                            selectedPlaylist = playlist
                        } label: {
                            SearchPlaylistRow(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .searchAccessibilityID("search.playlist.\(playlist.id)")
                        Divider().padding(.leading, 108)
                    }
                    if !displayResults.isEmpty {
                        Divider().padding(.top, 6)
                    }
                }
                if vm.isLoading && hasLoadedContent {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if !vm.isLoading && vm.hasMore && displayResults.isEmpty {
                    Color.clear
                        .frame(height: 1)
                        .onAppear { vm.loadMore() }
                }
            }
        }
        .searchAccessibilityID("search.results")
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
        #endif
    }

    private func sectionHeader(_ title: LocalizedStringKey, accessibilityID: String) -> some View {
        Text(title)
            .font(.headline)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityIdentifier(accessibilityID)
    }

    private func didYouMeanBanner(_ suggestion: String) -> some View {
        Button {
            vm.applyDidYouMean()
            isSearchFocused = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: AppSymbol.search)
                    .foregroundStyle(.tint)
                (Text("Did you mean: ") + Text(suggestion).bold())
                    .font(.subheadline)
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
        .searchAccessibilityID("search.didYouMean")
    }

    // MARK: - Suggestions list (history + recommended/live)

    private var suggestionsListView: some View {
        let suggestionsHeader = vm.query.isEmpty ? "Recommended" : "Suggestions"
        return List {
            // History section — only shown when there are matching entries
            if !vm.filteredHistory.isEmpty {
                Section(header: Text("Recent").font(.caption).foregroundStyle(.secondary)) {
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
                                    .font(.caption)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        vm.removeHistoryEntry(entry.query)
                                    }
                                    .accessibilityLabel("Remove \(entry.query) from history")
                                    .accessibilityAddTraits(.isButton)
                                #endif
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .searchAccessibilityID("search.history.\(entry.query)")
                    }
                    Button(role: .destructive) {
                        vm.clearHistory()
                    } label: {
                        Text("Clear History")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .searchAccessibilityID("search.history.clearAll")
                }
            }

            // Suggestions / Recommended section (existing behaviour)
            Section(header: Text(suggestionsHeader).font(.caption).foregroundStyle(.secondary)) {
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
                                .font(.caption)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    vm.query = suggestion
                                }
                                .accessibilityAddTraits(.isButton)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
        .searchAccessibilityID("search.suggestionsContainer")
        // Tapping empty list space (outside a row) must dismiss the keyboard.
        // Task #202: the resultsView and noResultsView already had this gesture
        // but suggestionsListView (shown while keyboard is open) was missing it.
        // .contentShape(Rectangle()) makes the transparent empty space tappable.
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
    }

    private var noResultsView: some View {
        VStack(spacing: 16) {
            if let suggestion = vm.didYouMean, !suggestion.isEmpty {
                didYouMeanBanner(suggestion)
            }
            Image(systemName: AppSymbol.questionCircle)
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("No results for \"\(vm.query)\"")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical)
        .searchAccessibilityID("search.noResults")
        #if os(iOS)
        .contentShape(Rectangle())
        .onTapGesture { isSearchFocused = false }
        #endif
    }
}

// MARK: - Search result rows (channels + playlists)

private struct SearchChannelRow: View {
    let channel: Channel

    private var subtitle: String {
        [channel.handle, channel.statsLine, channel.description]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.title.isEmpty ? "Unknown channel" : channel.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var avatar: some View {
        if let url = channel.thumbnailURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                default:
                    avatarPlaceholder
                }
            }
            .frame(width: 48, height: 48)
        } else {
            avatarPlaceholder
        }
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(Color.secondary.opacity(0.2))
            .frame(width: 48, height: 48)
            .overlay(
                Image(systemName: AppSymbol.personCircle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            )
    }
}

private struct SearchPlaylistRow: View {
    let playlist: PlaylistInfo

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title.isEmpty ? "Untitled playlist" : playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let count = playlist.videoCount {
                    Text("\(count) videos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let url = playlist.thumbnailURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable()
                        .scaledToFill()
                        .frame(width: 80, height: 45)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                default:
                    thumbnailPlaceholder
                }
            }
            .frame(width: 80, height: 45)
        } else {
            thumbnailPlaceholder
        }
    }

    private var thumbnailPlaceholder: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.secondary.opacity(0.2))
            .frame(width: 80, height: 45)
            .overlay(
                Image(systemName: AppSymbol.stackLayers)
                    .foregroundStyle(.secondary)
            )
    }
}

// MARK: - SearchView accessibility helper

private extension View {
    func searchAccessibilityID(_ identifier: String) -> some View {
        accessibilityIdentifier(identifier)
    }
}

// MARK: - FilterChip

private struct FilterChip: View {
    let label: LocalizedStringKey
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
            Button(action: onRemove) {
                Image(systemName: AppSymbol.xmark)
                    .font(.caption2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.tint.opacity(0.15), in: Capsule())
        .foregroundStyle(.tint)
    }
}

// MARK: - SearchFilterSheet

struct SearchFilterSheet: View {
    let current: SearchFilter
    let onApply: (SearchFilter) -> Void

    @State private var draft: SearchFilter
    @Environment(\.dismiss) private var dismiss

    init(current: SearchFilter, onApply: @escaping (SearchFilter) -> Void) {
        self.current = current
        self.onApply = onApply
        _draft = State(initialValue: current)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort by") {
                    Picker("Sort", selection: $draft.sortOrder) {
                        ForEach(SearchFilter.SortOrder.allCases, id: \.self) { order in
                            Text(LocalizedStringKey(order.label)).tag(order)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Upload date") {
                    Picker("Upload date", selection: $draft.uploadDate) {
                        ForEach(SearchFilter.UploadDate.allCases, id: \.self) { date in
                            Text(LocalizedStringKey(date.label)).tag(date)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section(String(localized: "search.filter.type", bundle: .module)) {
                    Picker(String(localized: "search.filter.type", bundle: .module), selection: $draft.type) {
                        ForEach(SearchFilter.VideoType.allCases, id: \.self) { type in
                            Text(LocalizedStringKey(type.label)).tag(type)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Duration") {
                    Picker("Duration", selection: $draft.duration) {
                        ForEach(SearchFilter.Duration.allCases, id: \.self) { dur in
                            Text(LocalizedStringKey(dur.label)).tag(dur)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("Search filters")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(draft)
                        dismiss()
                    }
                }
                #if os(iOS)
                ToolbarItem(placement: .bottomBar) {
                    Button("Reset") { draft = .default }
                        .disabled(draft.isDefault)
                }
                #endif
            }
        }
        .presentationDetents([.medium, .large])
        .searchAccessibilityID("search.filterSheet")
    }
}
