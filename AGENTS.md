# Perch: guide for agents

Perch is a personal, non-commercial X client. The **Apple Watch app is the product**; the iPhone app connects accounts and hands them to the Watch. One
owner, sideloaded, never on the App Store. This file says how it is built and what was measured. Correct it when the code proves it wrong.

Last checked against the code: 2026-12-23 (`release-1.1`, version 1.1.2).

## Rules
- **Nothing here compiles SwiftUI.** There is no Mac. GitHub Actions (`macos-26`, Xcode 26.6) is the only full compiler, and it stops at the first broken file.
  Look up every signature you call: labels, their order, optionals, actor, availability.
- Deployment targets watchOS 11.0 and iOS 18.0; newer API needs `if #available`. Swift 5 mode, `SWIFT_STRICT_CONCURRENCY: minimal`, UI types `@MainActor`.
- The Xcode project is generated from `project.yml` by XcodeGen on CI. Never commit an `.xcodeproj`.
- `Packages/XKit` stays free of SwiftUI, UIKit and WatchKit and also builds and tests on Linux: `cd Packages/XKit && swift test`. Any file, tests included, that uses
  `URLRequest`, `URLSession` or `HTTPURLResponse` needs `#if canImport(FoundationNetworking)` / `import FoundationNetworking` / `#endif`.
- Cookies and tokens live in the Keychain only. Never log, print or commit them (`Redactor`). This repository is public.
- Behave like one light human user: the rate limiter stays, 429 backs off, background refresh at most every 15 minutes, no automation, no bulk reading.
- No change to how accounts, Keychain items or sync payloads are stored without a migration: the owner must stay logged in after an update.
- Fix causes. No magic delays, no guards sprinkled over call sites.

## Map
```
Packages/XKit/     X client, parsers, request signing, endpoints, accounts, sync payload
PerchWatch/        the Watch app: PerchWatchApp (root, pager, routes), HomeView + HomeFeedSetup (feeds), FeedPostView (rows, media presenter),
                   PostDetailView, MediaViewer + VideoPlayback, PullToRefresh, SwipeBack, ScreenNavigation, SavedStore, Playlist, WatchSettingsView,
                   BackgroundRefresh, UnreadAlerts, WatchSync
PerchWidget/       complications: For You, Following, Notifications, Perch
Shared/            compiled into both apps: AppModel, PagedList, PostStateStore, ImageLoader, LinkBudget, TweetViews, Settings, Glass, AppGroup,
                   ComplicationViews
Perch/             iPhone app: login, accounts, Watch link, debug page. No feeds (docs/IPHONE.md)
*/Debug/           fixture sessions and test hooks, DEBUG only; every file must be named in project.yml's exclusions or the build fails
PerchWatchUITests/ CrownRoutingTests.swift: all Watch scenarios. PerchUITests/: iPhone screens, states, accessibility audits
endpoints.json     query IDs, feature flags, signer indices; identical copy in XKit's Resources (a test compares them)
```

## Watch app
- `WatchRootView` → `NavigationStack(path: Navigator.path)` → `RootPager`, the system `TabView(.page)`: Menu (0), For You (1), Following (2). It opens on the feed chosen in
  Settings. `PagerControl` holds the page; `PagerChrome` holds the leading button, so a push or pop does not rebuild it.
- Feeds are `ScrollView` + `LazyVStack` on black (`List` draws grey platters) and are never rebuilt, which keeps the exact place. `HomeFeedSetup` configures both at launch,
  because the pager builds a page only when it is first shown.
- `PagedList` is the one loader for every list. `PostStateStore` holds optimistic like / repost / bookmark with a worker per post and an offline queue.
- **Media:** photos and GIFs are an overlay (`MediaHost`, at the root and inside the profile sheet), so the feed shows while swiping down; the list underneath is held
  still meanwhile. **Videos are a real `fullScreenCover`**: after closing an overlaid video the crown stayed dead.
- **Loading:** a list calls `.reportsRefresh(list)`, anything else `.reportsLoading(...)`. One fixed light on the rim (`ScreenGlow`, `EdgeGlow`) and one pill at the bottom edge (`StatusLine`,
  `RefreshStatus`) show it for the whole app; the profile sheet has its own pair. Never add a spinner or a second glow. A refused or unsent tap reaches the same pill
  through `PostStateStore.notices`. First loads use `Shimmer` with bars in the shape of what comes; no `ProgressView`.
- With the wrist down (`isLuminanceReduced`) rim, shimmer and arc stand still.
- **Pull to refresh** is custom: watchOS accepts `.refreshable` but draws nothing. Finger and crown have separate thresholds, documented in `PullToRefresh.swift`.
- `BackgroundAudio` owns the long-form session for all videos: ask at every video with sound and never look at the route first, because the Watch borrows headphones from the iPhone only when an app
  activates. A late answer counts; the session is released 20 s after the last video. Settings → Playback log tells what happened.
- **Playlists** (Menu → Playlist; three, 1 2 3): saved videos in the order they were tapped, back to back in an `AVQueuePlayer`, the first one again after the last. `VideoPlayback` keeps three waiting; Now
  Playing names the one that is on. `PlaylistStore` keeps the place of each (written every 10 s and at every switch). The hand double-tap is pause on a video and close on a photo or GIF. **Do not join them into one `AVMutableComposition`:** watchOS draws every clip in the shape of the first, also with a track per shape, and has no `AVVideoComposition` (2026-12-24).
- `SwipeBack` goes back from anywhere on a pushed screen. Button and swipe both use `Navigator.back()`, which calls the page's own `dismiss`: `path.removeLast()` makes the page vanish at once, over black. `SwipeGuard` and `.swipeSafe` stop a tap that ends a swipe.
- Buttons that Perch draws use `Glass`; titles use `ScreenTitle` (watchOS ignores tint on `navigationTitle`). Text follows `PerchSettings.textScale` and `boldText`.
- Settings off means no work: with notifications off nothing may request them, with background refresh off Perch does not ask to be woken.

## Crown and gestures (measured)
1. No focus code on a plain scroll view: no `@FocusState`, `.focusable()`, `.focused()`, `prefersDefaultFocus`, `resetFocus`, `digitalCrownRotation`. watchOS gives the crown to the visible
   scroll view by itself and explicit focus stops that.
2. No `DragGesture` on a feed or list, not even `simultaneousGesture`: the list stopped following the finger (2026-12-20). `PullToRefresh` reads scroll geometry.
3. No several live scroll views side by side in a hand-made pager. The system pager is the fix.
4. A page swipe back to a feed leaves the crown dead in the simulator (S3, SP1). It works on the real Watch.
5. A toolbar attached to the `NavigationStack` itself is not drawn. Hiding the system back button also disables the system edge swipe.
6. watchOS spends the first touch on a decelerating list to stop it, so back controls act on touch-down.
7. The simulator reports a crown turn as scroll phase `.interacting`, the same as a finger.

## watchOS traps
- **WidgetKit:** `configurationDisplayName` and `description` take fixed text only. An interpolated one crashes the whole extension and every complication goes black.
- Not available: `UIViewRepresentable`, `MagnifyGesture`, `AVAssetImageGenerator`, transparent full-screen covers, opening the keyboard from code (use `TextFieldLink`).
- `ProgressView` in a capsule draws a big grey disc. `.badge` is iOS only.
- Never put a container that is empty over the content at the top of a `LazyVStack`: after a relaunch it built no rows and the feed stayed black (2026-12-23). A bare `switch` that ends in
  `EmptyView` is fine. Fade the scroll view (`appearsSoftly`), not something inside it. SHOT10 checks this.
- A repeat-forever animation of a gradient did not move; `Shimmer` computes its position from the clock.
- `.scrollPosition(id:)` is rewritten on every scroll and re-applied on list updates; the feed jumped. Use offsets or `ScrollViewReader`.
- Do not clip the pager or let it ignore the safe area.
- The network often runs over the phone's Bluetooth. An app cannot choose Wi-Fi (Apple TN3135). `LinkBudget` decides how far to load ahead.

## X's private web API
- Perch uses the legacy GraphQL endpoints, `https://x.com/i/api/graphql/<queryId>/<Operation>`, with the owner's cookies (`auth_token`, `ct0`), the public web bearer and
  `x-csrf-token`. Home timelines are POST, other reads GET, writes POST. XKit sets the `Cookie` header itself, only for `x.com` over https.
- **Query IDs change** (9 of 22 between 17 November and 20 December 2026). `python3 scripts/update_endpoints.py` rebuilds `endpoints.json` without an account; commit both copies. The iPhone also
  checks by itself.
- **Request signature** (`x-client-transaction-id`): computed from the page's verification key, its animation frames and four indices hidden in the signer script. X moves that script
  without notice. On 2026-12-20 it was a lazily called chunk behind `startup-dynamic-*.js`, found by the markers in `Discovery.swift`. Remembered indices are a last resort
  and carry the source suffix `-fallback`.
- **X checks the signature for bookmarks and search, not for likes.** So "like works, bookmark is undone" means the signer was not found. The Build workflow's step "Signer on the live
  site" reports whether it still is; it never fails the build, so read it.
- An empty 404 means a refused signature or an old query ID: retry with a new ID, then refresh the material, then blame the endpoint. A 404 with a body is real.
- 403 with code 353: `ct0` changed, retry once with the new one. Code 32: session ended. 88 or 429: rate limit. 336, 422: X changed the API. A 2xx answer that is not JSON
  is an error, not an empty list.
- Posts and users may arrive without `legacy`; the parser fills a flat shape from both. A broken shape must surface as an error.
- X Chat (encrypted) cannot be read.

## Login and sync
The iPhone logs in through x.com in a non-persistent web view, or from pasted cookies. `PhoneSync` sends accounts, endpoints and signing material over WatchConnectivity; payloads carry
`origin` and a rising `seq`, and `WatchSync` applies only newer ones and acknowledges them. After that the Watch talks to X alone. Logging out travels both ways and must survive a closed link.

Saved videos load on the Watch in 1 MB ranges into `PerchPartial/partial-<name>` (Application Support; `tmp` may be emptied), which survives a broken link, a suspended app and a relaunch. Only an answer from X may discard it (another length, 416, a full Watch), never a missing
answer. Progress lives in `SavedProgress`, not in `SavedStore`: it changes with every megabyte. Below 2,176 kbit/s an MP4 has poorer sound, `SoundTrack` puts the playlist's in.

With the wrist down `SavedBackground` hands the rest to a background `URLSession` in pieces of 16 MB or more (`VideoPiece`, XKit, tested; the file name
holds place and size). The 1 MB loop takes arrived pieces from `PerchPartial/` and loads itself whatever the system has not begun or lets stand. A piece whose
answer is not exactly the range asked for is thrown away. `SavedAlerts` tells when a video ended while Perch was not on screen. Only a real Watch shows how
fast watchOS does this: the notes begin with "background:" in the request log.

Saved posts are copied one way, Watch to iPhone: `SavedSender` sends its list as a file (only when its digest changed), `SavedDownloads` then loads the pictures
and videos from X itself (videos on Wi-Fi only), and `SavedCopyStore` asks the Watch only for the files X no longer has. The rules are in `SavedCopies` (XKit, tested): a post leaves the iPhone only when it was removed by hand, because a reinstalled Watch has an empty list. Simulators
do not deliver files between the two, so the transfer itself can only be tested on real devices.

## CI
| Workflow | Starts | Takes | Notes |
|---|---|---|---|
| `build.yml` | every push except docs | 4 min | tests XKit, makes the unsigned IPA (`Perch-unsigned-ipa`) |
| `crown.yml` | by hand | 10-30 min | Watch scenarios; inputs `variants=["A"]`, `iterations`, `only=S2,S10`. Fails if the complications crash |
| `iphone.yml` | push to `ios/**`, `release-1.0`, or by hand | 11-20 min | screenshots and accessibility audits |
| `screens.yml`, `popcheck.yml` | old branches, or by hand | | older screenshot runs; `crown.yml`'s SHOT scenarios replace them |

A new run on the same branch cancels the one in progress. Runs in parallel need separate branches.

## Watch scenarios
Each has a doc comment in `CrownRoutingTests.swift`. Pick the ones the change can touch.
- SHOT13: a video opened again plays from `VideoStore` (Caches, 200 MB in all, 40 MB each, longest unused goes first)
- S39 the reading place after entering with a photo open; SHOT17 the post page: a reply opens at itself, Delete (`DeletedPosts` keeps it out of every list); SHOT18 the last searches (`-PerchFixtureSearches YES`), a pinned post
- SHOT19 downloads in the Saved list and "Add to playlist" (`-PerchFixtureProgress YES`: one loading, one waiting, one paused; pictures)
- SHOT14 the playlists, going on after a relaunch; SHOT15 next, previous, pause with a hand double-tap; SHOT16 a file that is no video (`-PerchFixtureClips YES` saves three test clips of different
  shapes, `-PerchFixtureBroken YES` breaks the tall one, `-PerchPlaylistStep YES` presses next and previous)
- Crown: S1 cold start, S2-S6 pager and menu button, S7-S11 lists and posts, S12 S14 S21 media, S15 S16 profile sheet, S17-S20 S22 S23 menu lists, SP1-SP3 keeping the place
- Refresh: SR1 crown at the top, SR2 finger, SR3 a spin into the top must not refresh, S38 up and down
- Back and taps: S24-S29, S31. Watch face taps: S32, S33. Feeds after a switch or return: S34-S37
- Pictures only: SHOT4 rim, SHOT5 leading buttons, SHOT6 round buttons, SHOT7 settings and complications, SHOT8 loading light, SHOT9 everything 1.1.3 changed,
  SHOT10 the feed after a relaunch (asserts), SHOT11 following, removing a saved post, a GIF
- The workflow says "success" when tests failed. Read the test log, not the run's colour.

Harness: `-PerchFixtures YES` starts the fixture session, `-PerchScreen <name>` opens a screen, `-PerchFixtureFirst <post id>` puts a post on top, `-PerchFixtureDelay`, `-PerchSecondAccount`,
`-PerchStaleAfter`, `-PerchLink`, `-PerchFixtureRefuse refused|offline`, `-PerchFixtureBanner` for the states their names say. `-PerchPullDemo` moves the pull by itself and skips touch handling: it proves the drawing, not the gesture.

Long scrolls under XCUITest can stop with "main thread busy": SwiftUI keeps re-estimating the lazy list's height. It did not happen in 10 of 10 runs without the tool attached.

## Other documents
`docs/IPHONE.md` is current. `docs/crown/PHASE2-REPORT.md` has the crown measurements; the feed rebuild it describes was removed on 2026-11-20. `docs/PLAN.md`, `docs/REDESIGN*.md`, `docs/SIDELOADING.md`
(free Apple ID) and the rest of `docs/crown/` are history.
