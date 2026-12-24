import SwiftUI
import WidgetKit

/// Watch-face complications for Perch.
///
/// The Watch app writes `ComplicationSnapshot` into the App Group from its
/// background refresh and calls `WidgetCenter.reloadAllTimelines()`; the
/// timeline policy is `.never` because only the app knows when the data is new.
@main
struct PerchWidgetBundle: WidgetBundle {
    var body: some Widget {
        ForYouComplication()
        FollowingComplication()
        NotificationsComplication()
        PerchComplication()
    }
}

// MARK: For You / Following

struct FeedEntry: TimelineEntry {
    let date: Date
    let item: ComplicationItem?
    let signedOut: Bool
}

struct FeedProvider: TimelineProvider {
    let feed: String

    private var sample: ComplicationItem {
        ComplicationItem(id: "", title: "Perch", text: "The newest posts, right on your watch face.", date: Date())
    }

    func placeholder(in context: Context) -> FeedEntry { FeedEntry(date: Date(), item: sample, signedOut: false) }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entries()[0])
    }

    /// Takes turns between the newest three, a quarter of an hour each, and ends on the
    /// newest. Costs nothing: the entries are known now, nobody is woken for them.
    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        completion(Timeline(entries: entries(), policy: .never))
    }

    private func entries() -> [FeedEntry] {
        let snapshot = AppGroup.loadSnapshot() ?? .empty
        let items = (feed == "forYou" ? snapshot.forYou : snapshot.following) ?? []
        let now = Date()
        guard !items.isEmpty, !snapshot.isSignedOut else {
            return [FeedEntry(date: now, item: nil, signedOut: snapshot.isSignedOut)]
        }
        let turns = items.count == 1 ? 1 : items.count * 4 + 1
        var entries = (0..<turns).map {
            FeedEntry(date: now.addingTimeInterval(Double($0) * 15 * 60), item: items[$0 % items.count], signedOut: false)
        }
        // Drawn again at midnight, when the time turns into a day.
        let midnight = ComplicationTime.nextDay(after: now)
        if entries[entries.count - 1].date < midnight {
            entries.append(FeedEntry(date: midnight, item: items[0], signedOut: false))
        }
        return entries
    }
}

/// Two plain widgets on purpose. WidgetKit accepts only fixed text as a name or description:
/// one shared widget with "… from \(title)" stopped the whole extension while watchOS asked
/// what it offers, and every Perch complication went black (1.1.0, crash of 2026-12-20).
struct ForYouComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ComplicationKind.forYou, provider: FeedProvider(feed: "forYou")) { entry in
            FeedEntryView(entry: entry, feed: "forYou", title: "For You", symbol: "sparkles")
        }
        .configurationDisplayName("For You")
        .description("The newest posts from For You. Tap one to open it.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .accessoryCorner])
    }
}

struct FollowingComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ComplicationKind.following, provider: FeedProvider(feed: "following")) { entry in
            FeedEntryView(entry: entry, feed: "following", title: "Following", symbol: "person.2.fill")
        }
        .configurationDisplayName("Following")
        .description("The newest posts from Following. Tap one to open it.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .accessoryCorner])
    }
}

private struct FeedEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FeedEntry
    let feed: String
    let title: String
    let symbol: String

    var body: some View {
        FeedComplicationView(title: title, symbol: symbol, item: entry.item, signedOut: entry.signedOut, family: family, now: entry.date)
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(URL(string: "perch://feed/\(feed)" + postPath))
    }

    /// Only a complication that shows the post opens it; the icon opens the feed.
    private var postPath: String {
        guard family == .accessoryRectangular || family == .accessoryInline, let id = entry.item?.id, !id.isEmpty
        else { return "" }
        return "/" + id
    }
}

// MARK: Notifications

struct NotificationsComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ComplicationKind.notifications, provider: NotificationsProvider()) { entry in
            NotificationsEntryView(entry: entry)
        }
        .configurationDisplayName("Notifications")
        .description("How many are new, and the latest ones.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct NotificationsProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry {
        var sample = ComplicationSnapshot(unread: 2)
        sample.notes = [ComplicationItem(id: "1", title: "", text: "Ada liked your post", date: Date()),
                        ComplicationItem(id: "2", title: "", text: "Grace followed you", date: Date())]
        return ComplicationEntry(date: Date(), snapshot: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        completion(ComplicationEntry(date: Date(), snapshot: AppGroup.loadSnapshot() ?? .empty))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        completion(Timeline(entries: [ComplicationEntry(date: Date(), snapshot: AppGroup.loadSnapshot() ?? .empty)],
                            policy: .never))
    }
}

private struct NotificationsEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ComplicationEntry

    var body: some View {
        NotificationsComplicationView(snapshot: entry.snapshot, family: family)
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(URL(string: "perch://notifications"))
    }
}

// MARK: Perch (the original: bird, unread count, newest post)

struct ComplicationEntry: TimelineEntry {
    let date: Date
    let snapshot: ComplicationSnapshot
}

struct PerchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry {
        ComplicationEntry(
            date: Date(),
            snapshot: ComplicationSnapshot(
                unread: 3,
                author: "Perch",
                text: "Your timeline, on your wrist.",
                updated: Date()
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        // The gallery shows what it can look like, not an empty bird.
        if context.isPreview { completion(placeholder(in: context)); return }
        completion(ComplicationEntry(date: Date(), snapshot: AppGroup.loadSnapshot() ?? .empty))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        let snapshot = AppGroup.loadSnapshot() ?? .empty
        let now = Date()
        completion(Timeline(entries: [now, ComplicationTime.nextDay(after: now)].map {
            ComplicationEntry(date: $0, snapshot: snapshot)
        }, policy: .never))
    }
}

struct PerchComplication: Widget {
    static let kind = ComplicationKind.overview

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PerchComplicationProvider()) { entry in
            ComplicationView(entry: entry)
        }
        .configurationDisplayName("Perch")
        .description("Unread notifications and the newest post from your timeline.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ComplicationEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            case .accessoryCorner: corner
            default: circular
            }
        }
        .privacySensitive()
        .containerBackground(for: .widget) { Color.clear }
        // The number on the face is what was tapped: open on it. Nothing unread = the feed.
        .widgetURL(link)
    }

    /// Without a link Perch came back on whatever screen it was left on.
    private var link: URL? {
        if entry.snapshot.unread > 0 { return URL(string: "perch://notifications") }
        let text = entry.snapshot.text
        let fromFollowing = entry.snapshot.following?.first?.text == text && entry.snapshot.forYou?.first?.text != text
        return URL(string: fromFollowing ? "perch://feed/following" : "perch://feed/forYou")
    }

    // MARK: Circular — bird + unread count

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "bird.fill")
                    .font(.system(size: 13, weight: .semibold))
                if entry.snapshot.unread > 0 {
                    Text("\(entry.snapshot.unread)")
                        .font(.system(size: 12, weight: .bold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            }
            .padding(2)
        }
        .widgetAccentable()
    }

    // MARK: Rectangular — newest post: author + two lines

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: "bird.fill")
                Text(entry.snapshot.author ?? "Perch")
                    .font(.headline)
                    .lineLimit(1)
                // When this post arrived, so an old one does not pass for a new one.
                if !trimmedText.isEmpty, let time = ComplicationTime.text(entry.snapshot.updated, now: entry.date) {
                    Spacer(minLength: 2)
                    Text(time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            Text(bodyText)
                .font(.caption2)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Inline — single line of text

    private var inline: some View {
        Text("Perch" + inlineSuffix)
    }

    // MARK: Corner — bird with a curved label

    private var corner: some View {
        Image(systemName: "bird.fill")
            .font(.title3)
            .widgetLabel {
                Text(entry.snapshot.isSignedOut ? "Not logged in"
                     : entry.snapshot.unread > 0 ? "\(entry.snapshot.unread) unread" : "Perch")
            }
    }

    // MARK: Text helpers

    private var trimmedText: String {
        entry.snapshot.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var bodyText: String {
        if entry.snapshot.isSignedOut { return "Log in on your iPhone" }
        if !trimmedText.isEmpty { return trimmedText }
        if entry.snapshot.checksOff == true { return "Checks are off in Settings." }
        // `unread` is the notification badge, not a count of new posts.
        let n = entry.snapshot.unread
        return n > 0 ? "\(n) unread notification\(n == 1 ? "" : "s")" : "No new notifications"
    }

    private var inlineSuffix: String {
        if entry.snapshot.isSignedOut { return ": not logged in" }
        if entry.snapshot.unread > 0 { return ": \(entry.snapshot.unread) unread" }
        if let author = entry.snapshot.author, !author.isEmpty { return ": " + author }
        return ""
    }
}
