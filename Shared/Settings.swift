import Combine
import Foundation
import SwiftUI
import XKit

/// UserDefaults keys shared by the iPhone and Watch apps.
enum PerchSettings {
    /// Refresh the home timeline when the app opens (default ON).
    static let autoRefreshOnOpen = "autoRefreshOnOpen"
    /// Active home timeline (`HomeKind.rawValue`).
    static let homeKind = "homeKind"
    /// The old four-step text size (builds up to 1.0.0): only read to carry it over.
    private static let oldTextSize = "textSize"
    /// Size of all post text, 1 = the normal 19 pt body.
    static let textScale = "textScale"
    static let boldText = "boldText"
    /// Videos keep playing in the background through Bluetooth audio (default ON).
    static let backgroundVideo = "backgroundVideo"
    /// A video starts again at its end (default OFF). GIFs always do.
    static let loopVideos = "loopVideos"
    /// `AccentChoice.rawValue`.
    static let accent = "accentChoice"
    /// `PhotoStyle.rawValue`: pictures in lists (an opened post always shows them).
    static let photos = "photoStyle"
    static let showActions = "showPostButtons"
    static let showCounts = "showPostCounts"
    static let feedPopup = "feedNamePopup"
    /// `StartFeed.rawValue`.
    static let startFeed = "startFeed"
    static let haptics = "haptics"
    /// Load the pictures of the next posts before they scroll in (default ON).
    static let preload = "preloadPhotos"
    /// Ask X for the unread count at all, on screen or not. OFF = not one request.
    static let checkNotifications = "checkNotifications"
    /// Fetch the feed in the background (complications, instant open).
    static let backgroundFeed = "backgroundFeed"
    /// Minutes between background runs (watchOS decides the exact time).
    static let backgroundMinutes = "backgroundMinutes"

    static let textScaleRange = 0.8...1.6

    /// Call before any view reads `@AppStorage` values.
    static func registerDefaults() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            autoRefreshOnOpen: true,
            homeKind: HomeKind.forYou.rawValue,
            textScale: 1.0,
            boldText: false,
            backgroundVideo: true,
            loopVideos: false,
            accent: AccentChoice.blue.rawValue,
            photos: PhotoStyle.large.rawValue,
            showActions: true,
            showCounts: true,
            feedPopup: true,
            startFeed: StartFeed.forYou.rawValue,
            haptics: true,
            preload: true,
            checkNotifications: true,
            backgroundFeed: true,
            backgroundMinutes: 30,
        ])
        // Keep the size the reader had chosen with the old four steps.
        if let old = defaults.string(forKey: oldTextSize) {
            let scale = ["small": 0.9, "medium": 1.0, "large": 1.15, "extraLarge": 1.3][old] ?? 1.0
            if defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[textScale] == nil {
                defaults.set(scale, forKey: textScale)
            }
            defaults.removeObject(forKey: oldTextSize)
        }
    }

    static func isOn(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static var photoStyle: PhotoStyle {
        PhotoStyle(rawValue: UserDefaults.standard.string(forKey: photos) ?? "") ?? .large
    }
}

/// The app's colour: titles, the chosen button, unread marks.
enum AccentChoice: String, CaseIterable, Identifiable {
    case blue, violet, purple, pink, red, orange, yellow, green, mint, white

    /// For the picker: three a row, a last one alone stands in the middle.
    static let rows: [[AccentChoice]] = stride(from: 0, to: allCases.count, by: 3).map {
        Array(allCases[$0..<min($0 + 3, allCases.count)])
    }

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .blue: return Color(red: 0.114, green: 0.608, blue: 0.941)      // X's own blue
        // The hue of #5D3FD3, lighter: that one is 2.4:1 on a dark card, this is 3.5:1
        // there and 4.6:1 as a title on black.
        case .violet: return Color(red: 0.478, green: 0.353, blue: 0.961)
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .white: return Color(white: 0.85)
        }
    }

    /// Words on a button filled with this colour.
    var textColor: Color {
        switch self {
        // White on orange or green is about 2:1, hard to read at this size.
        case .orange, .yellow, .green, .mint, .white: return .black
        default: return .white
        }
    }

    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: PerchSettings.accent) ?? "") ?? .blue
    }
}

/// How big pictures are in the feeds.
enum PhotoStyle: String, CaseIterable, Identifiable {
    case large, small, hidden

    var id: String { rawValue }
    var label: String {
        switch self {
        case .large: return "Full width"
        case .small: return "Small"
        case .hidden: return "Hidden"
        }
    }

    /// Height cap of a small picture.
    static let smallHeight: CGFloat = 100
}

/// The feed a fresh start opens on.
enum StartFeed: String, CaseIterable, Identifiable {
    case forYou, following, last

    var id: String { rawValue }
    var label: String {
        switch self {
        case .forYou: return "For You"
        case .following: return "Following"
        case .last: return "Last one used"
        }
    }
}

/// Text that failed to send (a reply or a new post), persisted so it survives a
/// relaunch or the row being recycled by the LazyVStack. The system text input
/// cannot be pre-filled, so this is the only draft that exists: the one you already
/// dictated once.
enum DraftStore {
    /// Whose drafts these are (set by `AppModel`): a text dictated as one account must
    /// never be offered, or sent, as another. Senders note it before they start.
    static var account: String?

    private static func key(_ replyTo: String?, _ account: String?) -> String {
        oldKey(replyTo) + "@" + (account ?? "none")
    }
    /// Where drafts were kept before they had an owner.
    private static func oldKey(_ replyTo: String?) -> String {
        replyTo.map { "perch.replyDraft.\($0)" } ?? "perch.postDraft"
    }

    static func failed(replyTo: String?) -> String? {
        let defaults = UserDefaults.standard
        // A draft from before the update goes to the account that finds it, once.
        if account != nil, let old = defaults.string(forKey: oldKey(replyTo)) {
            defaults.removeObject(forKey: oldKey(replyTo))
            if defaults.string(forKey: key(replyTo, account)) == nil {
                defaults.set(old, forKey: key(replyTo, account))
            }
        }
        return defaults.string(forKey: key(replyTo, account))
    }

    static func saveFailed(_ text: String, replyTo: String?, account: String? = DraftStore.account) {
        UserDefaults.standard.set(text, forKey: key(replyTo, account))
        UserDefaults.standard.removeObject(forKey: key(replyTo, account) + ".why")
    }

    /// Why it is still here, kept with the text: "Not sure it was posted" read "Post not sent"
    /// after coming back to the screen. No reason = no answer was ever seen.
    static func reason(replyTo: String?) -> String {
        UserDefaults.standard.string(forKey: key(replyTo, account) + ".why") ?? XError.sendUnknownText
    }

    static func saveReason(_ why: String, replyTo: String?, account: String?) {
        UserDefaults.standard.set(why, forKey: key(replyTo, account) + ".why")
    }

    /// Texts on their way to X right now. The draft is stored before it is sent, so another
    /// row for the same post took it for a failure and offered to send it a second time.
    private static var sending: Set<String> = []
    /// A send ended (the post replied to): rows for that post look at the draft again.
    static let sendEnded = PassthroughSubject<String, Never>()

    static func isSending(replyTo: String?) -> Bool { sending.contains(key(replyTo, account)) }
    static func began(replyTo: String?, account: String?) { sending.insert(key(replyTo, account)) }
    static func ended(replyTo: String?, account: String?) {
        sending.remove(key(replyTo, account))
        if let replyTo { sendEnded.send(replyTo) }
    }

    static func clear(replyTo: String?, account: String? = DraftStore.account) {
        UserDefaults.standard.removeObject(forKey: key(replyTo, account))
        UserDefaults.standard.removeObject(forKey: key(replyTo, account) + ".why")
    }
}

/// X's standard post limit. The watch cannot edit a failed text in place, so it is
/// checked before sending; the message says how far over it is and where to fix it.
enum TweetText {
    /// X's own count: a link is 23, an emoji or CJK character 2.
    static func tooLong(_ text: String) -> String? {
        let length = PostLength.weightedLength(of: text)
        return length > PostLength.limit ? "Too long · \(length)/\(PostLength.limit), not sent" : nil
    }
}
