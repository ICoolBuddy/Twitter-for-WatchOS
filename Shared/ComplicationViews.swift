#if os(watchOS)
import SwiftUI
import WidgetKit

/// What the watch-face complications look like. Compiled into the widget and, for the
/// screenshot tests, into the app; `family` is passed in because only a real widget has it
/// in its environment.

/// For You / Following: the newest posts, one at a time.
struct FeedComplicationView: View {
    let title: String
    let symbol: String
    let item: ComplicationItem?
    let signedOut: Bool
    let family: WidgetFamily
    /// When this is on the face: timelines are drawn ahead of time.
    var now = Date()

    /// Always On can hide it (Settings > Display & Brightness on the Watch).
    var body: some View { content.privacySensitive() }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                ComplicationHeader(title: item?.title ?? title, symbol: symbol, time: ComplicationTime.text(item?.date, now: now))
                Text(line).font(.system(size: 14)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .accessoryInline:
            Label(item.map { "\($0.title): \($0.text)" } ?? title, systemImage: symbol)
        case .accessoryCorner:
            Image(systemName: symbol).font(.title3).widgetLabel { Text(item?.title ?? title) }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).widgetAccentable()
            }
        }
    }

    private var line: String {
        if signedOut { return "Log in on your iPhone" }
        return item?.text ?? "Open Perch once to see posts here."
    }
}

/// The unread count, and the newest notifications where there is room.
struct NotificationsComplicationView: View {
    let snapshot: ComplicationSnapshot
    let family: WidgetFamily

    var body: some View { content.privacySensitive() }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                ComplicationHeader(title: header, symbol: symbol, time: nil)
                if notes.isEmpty {
                    Text(empty).font(.system(size: 14)).lineLimit(2)
                } else {
                    ForEach(notes, id: \.id) { Text($0.text).font(.system(size: 14)).lineLimit(1) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .accessoryInline:
            Label(header, systemImage: symbol)
        case .accessoryCorner:
            Image(systemName: symbol).font(.title3).widgetLabel { Text(header) }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).widgetAccentable()
                    if snapshot.unread > 0, !off {
                        Text(snapshot.unread > 99 ? "99+" : "\(snapshot.unread)")
                            .font(.system(size: 14, weight: .bold))
                            .minimumScaleFactor(0.6)
                    }
                }
            }
        }
    }

    private var off: Bool { snapshot.checksOff == true }
    private var symbol: String { off ? "bell.slash.fill" : "bell.fill" }
    private var notes: [ComplicationItem] {
        off || snapshot.isSignedOut ? [] : Array((snapshot.notes ?? []).prefix(2))
    }
    private var header: String {
        if off || snapshot.isSignedOut { return "Notifications" }
        return snapshot.unread > 0 ? "\(snapshot.unread) new" : "Nothing new"
    }
    private var empty: String {
        if snapshot.isSignedOut { return "Log in on your iPhone" }
        if off { return "Checks are off in Settings." }
        // The count and the list arrive separately: never "caught up" under "3 new".
        return snapshot.unread > 0 ? "Tap to see them." : "You're all caught up."
    }
}

/// The post's own time, or its day once that is over, so an old one does not pass for new.
enum ComplicationTime {
    static func text(_ date: Date?, now: Date) -> String? {
        guard let date, date > .distantPast else { return nil }
        return Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated))
    }
    /// Midnight, when "14:32" has to become a day.
    static func nextDay(after date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date.addingTimeInterval(86_400)
    }
}

private struct ComplicationHeader: View {
    let title: String
    let symbol: String
    let time: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            if let time {
                Spacer(minLength: 2)
                Text(time).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(1).layoutPriority(1)
            }
        }
        .widgetAccentable()
    }
}
#endif
