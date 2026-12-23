#if DEBUG
import UIKit
import XKit

/// Saved posts for the simulator, where files from a Watch never arrive: a photo, four
/// photos, and a video that is still on its way.
enum SavedFixtures {
    @MainActor
    static func install(_ library: PhoneFixtureLibrary) {
        guard !UserDefaults.standard.bool(forKey: "PerchSavedEmpty") else { return }
        var files: [String: Data] = [:]
        var posts: [SavedPost] = []
        let now = Date()
        func add(_ tweet: XTweet, video: String? = nil) {
            let id = tweet.id
            let colour = UIColor(hue: CGFloat(posts.count) * 0.27 + 0.08, saturation: 0.5, brightness: 0.7, alpha: 1)
            files["avatar-\(id).jpg"] = picture(colour, 200, 200)
            let names = tweet.displayed.media.enumerated().map { index, media -> String in
                guard media.type == .photo else { return "" }
                let name = "img-\(id)-\(index).jpg"
                files[name] = picture(colour, media.width, media.height)
                return name
            }
            if video != nil { files["poster-\(id).jpg"] = picture(colour, 1280, 720) }
            posts.append(SavedPost(tweet: tweet, savedAt: now.addingTimeInterval(-3600 * Double(posts.count)),
                                   avatarFile: "avatar-\(id).jpg", mediaFiles: names, videoFile: video,
                                   posterFile: video == nil ? nil : "poster-\(id).jpg"))
        }
        let own = library.allTweets.filter { $0.retweetedTweet == nil }
        for count in [1, 4, 0] {
            if let tweet = own.first(where: { t in t.media.count == count && t.media.allSatisfy { $0.type == .photo } }) { add(tweet) }
        }
        if let clip = own.first(where: { $0.media.first?.type == .video }) { add(clip, video: "video-\(clip.id).mp4") }
        SavedCopyStore.shared.debugShow(SavedIndex(posts: posts, removed: [], sentAt: now), files: files)
    }

    private static func picture(_ colour: UIColor, _ width: Int, _ height: Int) -> Data {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            colour.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.withAlphaComponent(0.35).setFill()
            let side = min(size.width, size.height) * 0.6
            context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.55, y: size.height * 0.3, width: side, height: side))
        }
    }
}
#endif
