# Perch for iPhone: design spec (release 1.0)

A friendly, calm X client that is also the home of the Watch app. Someone who has never seen a cookie, a query ID or a
signing key must be able to use every screen except Diagnostics.

## Principles
1. **Plain words.** Posts, reposts, likes, bookmarks. Never: endpoint, query ID, material, token, payload, sync sequence, 403.
   Those words are allowed only on the Diagnostics screen.
2. **Say what is true.** Never claim success that was not confirmed. "Sent to your Watch" and "Your Watch is up to date" differ.
3. **One main action per screen** (`.perchPrimary`), at most one secondary.
4. **System first.** System text styles (Dynamic Type), system backgrounds, SF Symbols, NavigationStack, sheets, swipe actions,
   context menus. No fixed font sizes for text. Light and dark both matter. The tab bar and toolbars get Liquid Glass from the
   SDK on iOS 26+: do not draw custom bars or backgrounds behind them.
5. **The bird** (`BirdView`, `BirdBadge`, `MessageState`) appears at moments: welcome, empty, problem, Watch hero. Never in feeds.
6. Every destructive action asks first and names what will be lost. Undo beats a dialog when it is possible.
7. 44 pt targets, a VoiceOver label on every icon-only control, Reduce Motion respected.
8. Sentence case everywhere. Short sentences. No exclamation marks, no "Oops", no "please" spam.

## Building blocks (already written; use them, do not copy them)
`Theme`, `Card`, `.perchPrimary/.perchSecondary`, `BirdView/BirdBadge`, `ToastCenter.show`, `MessageState`, `ErrorState`, `FriendlyError`,
`LinkedText`, `MediaGrid`, `PostCell`, `AuthorLine`, `QuotedPost`, `PostActions`, `PostMenu`, `PostFeed`, `TimelineRows`, `PersonRow`,
`AppRouter` (`push`, `open`, `show`, `search`, `sheet`, `scrollToTop`). Shared: `AppModel`, `PostStateStore`, `PagedList`, `Avatar`, `RemoteImage`,
`Skeleton`, `RelativeTimeText`, `TimelineDiskCache`, `PerchSettings`, `ProvisioningInfo`.

## Screens
- **Welcome** (no account): sky gradient, bird on its branch, "X on your wrist" idea in one line, 2-3 short value rows, "Log in with X", and a
  quiet "How Perch keeps your login" link to a plain privacy explanation (session stays in the Keychain of iPhone and Watch; no Perch server;
  Perch is an independent app, not made by X). "Other ways to log in" hides the cookie paste.
- **Log in**: the x.com page in a sheet with a thin friendly status line; success closes it with a toast.
- **Home**: For You / Following switch (segmented, principal toolbar item, remembered), own avatar left (opens You), compose right. Cached posts at
  once, refresh on open when the setting says so, refresh on return after 2+ minutes if the reader is at the top, otherwise a "New posts" pill.
- **Post**: ancestors, the focal post larger with full date and counts, reply field button, replies, paging.
- **Gallery**: black, paged, pinch and double-tap zoom, drag down to close, video with system controls, save to Photos, share, ALT text.
- **Notifications**: All / Mentions, grouped avatars, symbol per kind, unread tint, opens the right post or profile.
- **Search**: `.searchable`, recent searches (removable), Top / Latest / People; empty state suggests what to try.
- **Profile**: banner, avatar, bio with links, counts, joined date, Follow with confirmation for unfollow, Posts / Replies.
- **Watch**: the reason Perch exists. A hero with a drawn watch and the bird that shows the real link state (no Watch, app missing, waiting, up to
  date), the one fitting action, what the Watch can do, complication how-to, "Start over with the Watch" (reset) explained.
- **You**: profile header, Bookmarks, Likes, Accounts, Settings, About.
- **Accounts**: switch, add, remove one, log out everywhere, with honest confirmations.
- **Settings**: reading (refresh on open), videos, storage (image cache size + clear), about, version, Diagnostics link.
- **Diagnostics**: everything technical from the old screen (post-list refresh, security key refresh, update link, request log, app signature).
- **Compose**: new post or reply, the post being answered on top, weighted 280 counter, draft kept, disabled while sending, honest failure.
