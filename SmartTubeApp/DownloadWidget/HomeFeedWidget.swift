import SmartTubeIOSCore
import SwiftUI
import UIKit
import WidgetKit

// MARK: - HomeFeedWidget (task #353)
//
// Home Screen, Lock Screen and StandBy widget showing thumbnails from the app's Home page.
// Tapping a video opens smarttube://watch?v=ID, which the app plays
// (AppEntry.handleOpenURL).
//
// The widget only reads the snapshot the app writes into the App Group container
// (HomeWidgetSnapshot.swift / HomeWidgetPublisher.swift); it never calls YouTube. When the
// optional App Group container is unavailable the provider returns the empty state, whose
// deep link opens the Home section instead of doing nothing.
//
// small:  1 video, the whole widget is the link
// medium: 1 video, full width
// large:  2×3 grid
// extraLarge (iPad): 3×2 grid
// accessoryRectangular: first video + channel/up-next, whole widget taps first video
// accessoryInline: first video title, whole widget taps first video
// accessoryCircular: progress ring for the first resumable Continue Watching item
//   (falling back to the featured video), whole widget taps that video

struct HomeFeedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeWidgetStore.widgetKind, provider: HomeFeedProvider()) { entry in
            HomeFeedWidgetView(entry: entry)
        }
        .configurationDisplayName("TufeinTube Home")
        .description("Videos from your Home page. Tap one to play it.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
            .accessoryRectangular, .accessoryInline, .accessoryCircular,
        ])
        .contentMarginsDisabled()
    }
}

// MARK: - Timeline

struct HomeFeedEntry: TimelineEntry {
    struct Item: Identifiable {
        let video: HomeWidgetSnapshot.Item
        let thumbnail: UIImage?
        var id: String { video.id }
    }

    let date: Date
    let items: [Item]
    /// Item for the circular accessory family: a resumable Continue Watching entry when
    /// one exists, otherwise the featured video. Nil only in the empty state.
    let circularItem: Item?
    let openHomeURL: URL

    init(
        date: Date,
        items: [Item],
        circularItem: Item? = nil,
        openHomeURL: URL = HomeWidgetRenderData.empty.openHomeURL
    ) {
        self.date = date
        self.items = items
        self.circularItem = circularItem
        self.openHomeURL = openHomeURL
    }

    static let empty = HomeFeedEntry(date: Date(), items: [])
}

struct HomeFeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeFeedEntry {
        let sample = HomeWidgetSnapshot.Item(
            id: "placeholder", title: "Video title", channelTitle: "Channel", duration: 600, isLive: false,
            progress: 0.4)
        let items = Array(repeating: HomeFeedEntry.Item(video: sample, thumbnail: nil), count: 6)
        return HomeFeedEntry(date: Date(), items: items, circularItem: items.first)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeFeedEntry) -> Void) {
        let entry = loadEntry()
        completion(context.isPreview && entry.items.isEmpty ? placeholder(in: context) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeFeedEntry>) -> Void) {
        // The app reloads the widget whenever Home changes; the fallback only re-reads
        // the snapshot in case a reload was missed.
        let next = Calendar.current.date(byAdding: .hour, value: 4, to: Date()) ?? Date()
        completion(Timeline(entries: [loadEntry()], policy: .after(next)))
    }

    private func loadEntry() -> HomeFeedEntry {
        guard let store = HomeWidgetStore.shared, let snapshot = store.load() else { return .empty }
        let renderData = HomeWidgetRenderData(snapshot: snapshot)
        let renderedItems = renderData.homeItems.isEmpty ? renderData.continueWatching : renderData.homeItems
        func entryItem(_ item: HomeWidgetSnapshot.Item) -> HomeFeedEntry.Item {
            HomeFeedEntry.Item(video: item, thumbnail: UIImage(contentsOfFile: store.thumbnailURL(for: item.id).path))
        }
        // The circular family shows Continue Watching progress even when Home items exist,
        // so it resolves its item from the render data rather than the main list.
        let circularItem = renderData.circularItem.map(entryItem)
        return HomeFeedEntry(
            date: snapshot.updatedAt, items: renderedItems.map(entryItem), circularItem: circularItem,
            openHomeURL: renderData.openHomeURL)
    }
}

// MARK: - Views

struct HomeFeedWidgetView: View {
    let entry: HomeFeedEntry
    @Environment(\.widgetFamily) private var family

    private var isAccessoryFamily: Bool {
        family == .accessoryRectangular || family == .accessoryInline || family == .accessoryCircular
    }

    var body: some View {
        Group {
            if entry.items.isEmpty && entry.circularItem == nil {
                switch family {
                case .accessoryInline:
                    accessoryInlineEmptyState
                case .accessoryRectangular:
                    accessoryRectangularEmptyState
                case .accessoryCircular:
                    accessoryCircularEmptyState
                default:
                    emptyState
                }
            } else {
                switch family {
                case .systemSmall, .systemMedium:
                    // Full-bleed: one video is the whole widget (the wide one too).
                    VideoTile(item: entry.items[0], size: .large)
                        .widgetURL(entry.items[0].video.watchURL)
                case .systemExtraLarge:
                    grid(columns: 3, rows: 2, size: .small)
                case .accessoryRectangular:
                    accessoryRectangular(entry.items)
                case .accessoryInline:
                    accessoryInline(entry.items[0])
                case .accessoryCircular:
                    accessoryCircular(entry.circularItem ?? entry.items.first)
                default:
                    grid(columns: 2, rows: 3, size: .small)
                }
            }
        }
        .containerBackground(isAccessoryFamily ? Color.clear : Color.black, for: .widget)
    }

    private func grid(columns: Int, rows: Int, size: VideoTile.Size) -> some View {
        let items = Array(entry.items.prefix(columns * rows))
        return Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < items.count {
                            Link(destination: items[index].video.watchURL) {
                                VideoTile(item: items[index], size: size)
                                    .clipShape(ContainerRelativeShape())
                            }
                        } else {
                            Color.clear
                        }
                    }
                }
            }
        }
        .padding(4)
    }

    // MARK: - Lock Screen / StandBy accessory families

    private func accessoryRectangular(_ items: [HomeFeedEntry.Item]) -> some View {
        let first = items[0]
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "play.rectangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text(first.video.title)
                    .font(.headline)
                    .lineLimit(2)
            }
            Text(first.video.channelTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if items.count > 1 {
                Text("Up next: \(items[1].video.title)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if first.video.isResumable, let progress = first.video.progress {
                Text("\(Int((progress * 100).rounded()))% watched")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if first.video.isLive {
                Text("LIVE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.red)
            } else if let duration = first.video.duration, duration > 0 {
                Text(VideoTile.format(duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(first.video.watchURL)
    }

    private func accessoryInline(_ item: HomeFeedEntry.Item) -> some View {
        Label(
            item.video.title,
            systemImage: item.video.isLive ? "dot.radiowaves.left.and.right" : "play.rectangle.fill"
        )
        .widgetURL(item.video.watchURL)
    }

    /// Circular accessory: a progress ring around a play glyph for resumable items, or a
    /// plain play ring for the featured (not yet started) video. Both tap through to the
    /// video's `smarttube://watch?v=` route, which resumes from the saved position.
    @ViewBuilder private func accessoryCircular(_ item: HomeFeedEntry.Item?) -> some View {
        if let item {
            if item.video.isResumable, let progress = item.video.progress {
                Gauge(value: progress) {
                    Image(systemName: "play.fill")
                } currentValueLabel: {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                } minValueLabel: {
                    EmptyView()
                } maxValueLabel: {
                    EmptyView()
                }
                .gaugeStyle(.accessoryCircular)
                .accessibilityLabel(Text(item.video.title))
                .widgetURL(item.video.watchURL)
            } else {
                Gauge(value: 0) {
                    Image(systemName: "play.fill")
                } currentValueLabel: {
                    Image(systemName: "play.fill")
                } minValueLabel: {
                    EmptyView()
                } maxValueLabel: {
                    EmptyView()
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .accessibilityLabel(Text(item.video.title))
                .widgetURL(item.video.watchURL)
            }
        } else {
            accessoryCircularEmptyState
        }
    }

    private var accessoryCircularEmptyState: some View {
        Gauge(value: 0) {
            Image(systemName: "play.fill")
        } currentValueLabel: {
            Image(systemName: "play.fill")
        } minValueLabel: {
            EmptyView()
        } maxValueLabel: {
            EmptyView()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel(Text("Open TufeinTube"))
        .widgetURL(entry.openHomeURL)
    }

    private var accessoryRectangularEmptyState: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "play.rectangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text("TufeinTube")
                    .font(.headline)
            }
            Text("No videos loaded")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Open the app to refresh Home")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(entry.openHomeURL)
    }

    private var accessoryInlineEmptyState: some View {
        Label("Open TufeinTube", systemImage: "play.rectangle.fill")
            .widgetURL(entry.openHomeURL)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "play.rectangle.fill")
                .font(.title)
                .foregroundStyle(.red)
            Text("Open TufeinTube to load your Home feed")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding()
        .widgetURL(entry.openHomeURL)
    }
}

/// A thumbnail filling the whole tile, with the title and channel on a dark gradient at the
/// bottom (photo-widget style).
private struct VideoTile: View {
    enum Size { case large, small }

    let item: HomeFeedEntry.Item
    let size: Size

    var body: some View {
        Color.black
            .overlay { thumbnail }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.35),
                        .init(color: .black.opacity(0.8), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { caption }
            .overlay(alignment: .topTrailing) { badge }
            .overlay(alignment: .bottom) { resumeProgress }
            .clipped()
    }

    @ViewBuilder private var resumeProgress: some View {
        if item.video.isResumable, let progress = item.video.progress {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.25))
                    Rectangle().fill(.red).frame(width: geometry.size.width * progress)
                }
            }
            .frame(height: 3)
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: size == .small ? 0 : 2) {
            Text(item.video.title)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(item.video.channelTitle)
                .font(channelFont)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
        }
        .shadow(color: .black.opacity(0.5), radius: 2)
        .padding(.horizontal, size == .large ? 14 : 8)
        .padding(.bottom, size == .large ? 14 : 7)
    }

    private var titleFont: Font {
        switch size {
        case .large: return .system(size: 17, weight: .bold)
        case .small: return .system(size: 12, weight: .bold)
        }
    }

    private var channelFont: Font {
        switch size {
        case .large: return .system(size: 15)
        case .small: return .system(size: 10)
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let image = item.thumbnail {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Rectangle().fill(.white.opacity(0.12))
        }
    }

    @ViewBuilder private var badge: some View {
        if item.video.isLive {
            label("LIVE", background: .red)
        } else if let duration = item.video.duration, duration > 0 {
            label(Self.format(duration), background: .black.opacity(0.75))
        }
    }

    private func label(_ text: String, background: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(background, in: RoundedRectangle(cornerRadius: 3))
            .padding(size == .large ? 10 : 6)
    }

    static func format(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}
