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

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                ComplicationHeader(title: item?.title ?? title, symbol: symbol, date: item?.date)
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

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                ComplicationHeader(title: header, symbol: symbol, date: nil)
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
        return off ? "Checks are off in Settings." : "You're all caught up."
    }
}

private struct ComplicationHeader: View {
    let title: String
    let symbol: String
    let date: Date?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            if let date {
                Spacer(minLength: 2)
                // The post's own time, so an old one does not pass for a new one.
                Text(date, style: .time).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(1).layoutPriority(1)
            }
        }
        .widgetAccentable()
    }
}
#endif
