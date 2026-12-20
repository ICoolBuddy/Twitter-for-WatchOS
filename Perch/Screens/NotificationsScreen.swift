import SwiftUI
import XKit

/// The Notifications tab: All / Mentions, grouped avatars, the symbol for each kind,
/// unread tint, and a row that opens its post or the person behind it.
struct NotificationsScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @StateObject private var list = PagedList<XNotification>(maxItems: 300, fetch: { _ in ([], nil, nil) })

    @State private var kind: NotificationKind = .all
    @State private var configuredFor: String?
    /// The first page of All marked everything seen: stop drawing "unread".
    @State private var markedRead = false

    private static var topID: String { "perch-notifications-top" }

    private var taskKey: String {
        "\(app.isLoggedIn)-\(app.activeAccountId ?? "none")-\(kind.rawValue)"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topID)
                    kindPicker
                    rows
                }
            }
            .refreshable { await list.refresh() }
            .onChange(of: router.scrollToTop[.notifications] ?? 0) { _, _ in
                withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: taskKey) {
            configure()
            // Read the badge before the page marks it seen, so an older in-flight badge
            // answer cannot put the count back after this list was read.
            await app.refreshBadge()
            await list.loadIfNeeded()
        }
    }

    private var kindPicker: some View {
        Picker("Show", selection: $kind) {
            ForEach(NotificationKind.allCases, id: \.self) { k in
                Text(k.rawValue).tag(k)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var rows: some View {
        switch list.phase {
        case .idle, .loading:
            ForEach(0..<5, id: \.self) { _ in
                NotificationSkeleton()
                Divider()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading notifications")
        case .failed(let error):
            ErrorState(error: error) { await list.refresh() }
        case .empty:
            MessageState(mood: .happy, title: "Nothing yet",
                         message: kind == .all
                            ? "Likes, replies and new followers show up here."
                            : "Mentions of you show up here.")
        case .content, .paging:
            if let error = list.error {
                ErrorState(error: error, compact: true) { list.retryMore() }
                Divider()
            }
            ForEach(list.items) { n in
                NotificationRowView(notification: n, read: markedRead)
                    .onAppear { list.loadMoreIfNeeded(current: n) }
                Divider()
            }
            PostFeedFooter(list: list)
        }
    }

    private func configure() {
        guard configuredFor != taskKey else { return }
        configuredFor = taskKey
        markedRead = false
        list.reset()
        let client = app.client
        let kind = self.kind
        list.fetch = { cursor in
            let page = try await client.notifications(kind, cursor: cursor)
            return (page.notifications, page.bottomCursor, page.topCursor)
        }
        list.onFirstPage = { items, top in
            // New rows may be unread: the previous page being read says nothing about them.
            markedRead = false
            // Only the All timeline may mark anything seen: its cursor belongs to the
            // notifications timeline. A Mentions cursor sent to `last_seen_cursor`
            // marked the other timeline read and zeroed the badge on X.
            guard kind == .all, !items.isEmpty, let top, !top.isEmpty else { return }
            Task {
                await app.clearNotificationBadge(topCursor: top)
                if app.badge.notifications == 0 { markedRead = true }
            }
        }
    }
}

/// One notification: symbol, grouped avatars, the text and a snippet of the post it
/// refers to. The text opens the post (or the person for a digest) and each avatar
/// opens that profile.
private struct NotificationRowView: View {
    let notification: XNotification
    /// The page was marked seen: hide the unread tint.
    var read = false
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var typeSize

    private var unread: Bool { notification.isUnread && !read }

    var body: some View {
        // The symbol has a column of its own, so a page of notifications can be scanned by
        // kind. Very large text needs the whole width: there it joins the avatars.
        HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize { symbolView.frame(width: 26, height: 44) }
            details
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(unread ? Theme.accent.opacity(0.08) : Color.clear)
    }

    private var symbolView: some View {
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            topLine
            Button { open() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(notification.text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let t = notification.tweet { tweetSnippet(t) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint(openHint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var topLine: some View {
        HStack(alignment: .center, spacing: 8) {
            if typeSize.isAccessibilitySize { symbolView }
            avatars
            Spacer(minLength: 0)
            if let date = notification.date {
                RelativeTimeText(date: date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            if unread {
                Circle().fill(Theme.accent).frame(width: 8, height: 8)
                    .accessibilityElement()
                    .accessibilityLabel("Unread")
            }
        }
    }

    @ViewBuilder private var avatars: some View {
        if let first = notification.users.first {
            // One 44 pt target for the group: the first person is the one X shows.
            Button {
                router.open(first)
            } label: {
                HStack(spacing: -8) {
                    ForEach(Array(notification.users.prefix(3))) { u in
                        Avatar(user: u, size: 28)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    }
                    if notification.users.count > 3 {
                        Text("+\(notification.users.count - 3)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 12)
                    }
                }
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(first.name)'s profile")
        }
    }

    private func tweetSnippet(_ t: XTweet) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // "liked your post" already says whose post it is.
            if t.author.id != app.viewer?.id, t.author.id != app.activeAccount?.user?.id {
                Text("\(t.author.name) @\(t.author.screenName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !t.text.isEmpty {
                Text(t.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var openHint: String {
        notification.tweet == nil ? "Opens the profile" : "Opens the post"
    }

    private var accessibilityText: String {
        var parts = [notification.text]
        if let t = notification.tweet { parts.append(t.text) }
        return parts.joined(separator: ". ")
    }

    private func open() {
        if let t = notification.tweet {
            router.open(t)
        } else if let u = notification.users.first {
            router.open(u)
        }
    }

    private var symbol: String {
        let icon = (notification.icon ?? "").lowercased()
        if icon.contains("heart") || icon.contains("like") { return "heart.fill" }
        if icon.contains("reply") || icon.contains("mention") { return "bubble.left.fill" }
        if icon.contains("retweet") || icon.contains("repost") { return "arrow.2.squarepath" }
        if icon.contains("follow") || icon.contains("person") || icon.contains("user") { return "person.badge.plus" }
        if icon.contains("star") { return "star.fill" }
        return "bell.fill"
    }

    private var color: Color {
        let icon = (notification.icon ?? "").lowercased()
        if icon.contains("heart") || icon.contains("like") { return Theme.like }
        if icon.contains("reply") || icon.contains("mention") { return Theme.accent }
        if icon.contains("retweet") || icon.contains("repost") { return Theme.repost }
        if icon.contains("follow") || icon.contains("person") || icon.contains("user") { return Theme.accent }
        if icon.contains("star") { return .orange }
        return .secondary
    }
}

private struct NotificationSkeleton: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Skeleton(corner: 12).frame(width: 24, height: 24).padding(.horizontal, 1).padding(.top, 10)
            VStack(alignment: .leading, spacing: 8) {
                Skeleton(corner: 14).frame(width: 28, height: 28).frame(height: 44)
                Skeleton(corner: 4).frame(height: 14).padding(.trailing, 60)
                Skeleton(corner: 10).frame(height: 44)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .accessibilityHidden(true)
    }
}
