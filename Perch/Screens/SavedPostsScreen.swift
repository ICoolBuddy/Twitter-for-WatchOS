import SwiftUI
import XKit

struct SavedPostsScreen: View {
    enum Kind { case bookmarks, likes }
    let kind: Kind
    var body: some View { Text(kind == .likes ? "Likes" : "Bookmarks") }
}
