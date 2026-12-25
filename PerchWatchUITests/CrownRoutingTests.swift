import Foundation
import XCTest

/// crown-lab (2026-11-18): does turning the Digital Crown — with NO touch after the
/// scenario's last navigation step — scroll the list that is on screen?
///
/// Every scenario runs three times from a cold launch and prints one
/// machine-readable line per attempt:
///
///     CROWN S7 1/3 STILL dy=0.0 y0=-0.0 y1=-0.0 h=120 v=248 note=…
///
/// The CI step ("Crown routing table" in `screens.yml`) greps those lines out of the
/// xcodebuild log and writes the k/3 table to `$GITHUB_STEP_SUMMARY`. Verdicts:
///
/// - `MOVED`   the probe's `y` moved by at least 20 pt without a touch: the crown
///             scrolls that list.
/// - `STILL`   the list is there and did not move: the crown is not routed to it.
/// - `BLOCKED` the scenario could not reach its screen (a navigation step failed).
///             Never counted as `STILL`, so a broken tap cannot look like a crown bug.
/// - `NOPROBE` the probe element did not exist: the measurement itself is broken.
/// - `SKIPPED` nothing to test (no GIF in the fixtures).
///
/// Launch arguments are the DEBUG fixture harness' (`-PerchFixtures YES`) plus a
/// pinned `homeKind`: swiping to Following writes it to UserDefaults, and every
/// scenario has to start on For You. `-homeKind forYou` makes the argument domain
/// win for reads (no app change; see `PerchSettings.homeKind`).
///
/// The probe itself is `PerchWatch/Debug/CrownProbe.swift`: `probe.<name>`, value
/// `y=<contentOffset.y> h=<content height> v=<viewport height>`. `h` vs `v` is what
/// separates "there was nothing to scroll" from "the crown did not reach it".
final class CrownRoutingTests: XCTestCase {

    // MARK: Constants

    /// Tweet ids in `PerchWatch/Debug/Fixtures/home_timeline.json`: entry 0 has one
    /// photo, entry 4 has one video (the only media in the fixture timeline).
    private enum FixtureID {
        static let photoPost = "1860000000000000001"
        static let videoPost = "1860000000000000042"
        /// Added for S21: a looping GIF right after the video.
        static let gifPost = "1860000000000000043"
    }

    /// Half-turns per measurement, four times: the brief's `delta: 0.5`, "a few
    /// times". Crown scrolling is non-inertial, so content moves only while rotating.
    private static let rotationDelta: CGFloat = 0.5
    private static let rotations = 4
    /// The pass mark: this many points of content travel means the crown reached it.
    private static let passMark = 20.0
    /// The one fixed wait, allowed by the brief: a settle after every navigation step
    /// (the pager's spring is 0.28 s, the media viewer's fade 0.18 s, sheet and pop
    /// animations are shorter) before the first crown rotation, so the measurement
    /// sees the finished layout. Everything else waits on a real signal.
    private static let settle: TimeInterval = 1.0
    /// `TEST_RUNNER_CROWN_ITERATIONS` (xcodebuild strips the prefix) lowers this for
    /// the variant matrix; the full baseline keeps three cold launches.
    private static let iterations: Int = {
        Int(ProcessInfo.processInfo.environment["CROWN_ITERATIONS"] ?? "") ?? 3
    }()
    /// The crown experiment the app runs (`-crownVariant`, see `CrownLab.swift`), from
    /// `TEST_RUNNER_CROWN_VARIANT`. "A" = the shipped code, unchanged.
    /// `TEST_RUNNER_CROWN_ONLY` = "S2,S5,S12": run only those scenarios (CI time budget).
    private static let only: Set<String>? = {
        let raw = ProcessInfo.processInfo.environment["CROWN_ONLY"] ?? ""
        let ids = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ids.isEmpty ? nil : Set(ids)
    }()

    private static func selected(_ id: String) -> Bool { only?.contains(id) ?? true }

    private static let variant: String = {
        let v = ProcessInfo.processInfo.environment["CROWN_VARIANT"] ?? ""
        return v.isEmpty ? "A" : v
    }()

    // MARK: State

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        // One failed iteration must not hide the rest: every attempt is data.
        continueAfterFailure = true
    }

    // MARK: Scenarios

    /// S1: cold launch, wait for the intro to finish (~3 s at the most), crown on
    /// `feed.forYou`.
    func test01_S1_coldLaunchForYou() {
        scenario("S1", probe: "feed.forYou") {
            guard self.onScreen("feed.forYou") else {
                return .blocked("For You is not the page on screen after the cold launch (\(self.pagerNote()))")
            }
            return .ready("cold launch, intro finished")
        }
    }

    /// S2: swipe left (For You -> Following), crown on `feed.following`.
    func test02_S2_swipeLeftToFollowing() {
        scenario("S2", probe: "feed.following") {
            guard self.onScreen("feed.forYou") else {
                return .blocked("not on For You before the swipe (\(self.pagerNote()))")
            }
            guard self.swipe(to: "feed.following", right: false) else {
                return .blocked("swipe left did not land on Following (\(self.pagerNote()))")
            }
            return .ready("swiped left to Following")
        }
    }

    /// S3: S2 then swipe right back, crown on `feed.forYou`.
    func test03_S3_swipeBackToForYou() {
        scenario("S3", probe: "feed.forYou") {
            guard self.swipe(to: "feed.following", right: false) else {
                return .blocked("swipe left did not land on Following (\(self.pagerNote()))")
            }
            guard self.swipe(to: "feed.forYou", right: true) else {
                return .blocked("swipe right from Following did not return to For You (\(self.pagerNote()))")
            }
            return .ready("Following, then swiped back right")
        }
    }

    /// S4: swipe right to the menu, crown on `menu`.
    func test04_S4_swipeRightToMenu() {
        scenario("S4", probe: "menu") {
            guard self.swipe(to: "menu", right: true) else {
                return .blocked("swipe right from For You did not open the menu (\(self.pagerNote()))")
            }
            return .ready("swiped right to the menu")
        }
    }

    /// S5: S4, then the toolbar button back to the feed, crown on `feed.forYou`.
    func test05_S5_menuToolbarBackToFeed() {
        scenario("S5", probe: "feed.forYou") {
            guard self.swipe(to: "menu", right: true) else {
                return .blocked("swipe right from For You did not open the menu (\(self.pagerNote()))")
            }
            guard self.tap("chrome.menuToggle") else {
                return .blocked("the leading toolbar button was not tappable on the menu")
            }
            self.settle()
            guard self.onScreen("feed.forYou") else {
                return .blocked("the toolbar button did not return to For You (\(self.pagerNote()))")
            }
            return .ready("menu, then the toolbar button back")
        }
    }

    /// S6: hamburger button -> menu, crown on `menu`.
    func test06_S6_hamburgerToMenu() {
        scenario("S6", probe: "menu") {
            guard self.tap("chrome.menuToggle") else {
                return .blocked("the hamburger button was not tappable on the feed")
            }
            self.settle()
            guard self.onScreen("menu") else {
                return .blocked("the hamburger button did not open the menu (\(self.pagerNote()))")
            }
            return .ready("hamburger button")
        }
    }

    /// S7: hamburger -> menu -> tap the Likes row (push), crown on `likes`.
    ///
    /// Note: the fixture Likes timeline is empty (`FixtureXClient.likes` returns no
    /// items), so this measures whether the crown reaches the pushed list at all, not
    /// that a long list scrolls. `S7b` repeats the same push on Notifications, which
    /// has rows, so the mechanism is measured with something that can move.
    func test07_S7_menuLikesPush() {
        scenario("S7", probe: "likes") {
            guard self.pushFromMenu("menu.likes", probe: "likes") else {
                return .blocked("could not push Likes from the menu")
            }
            return .ready("Likes pushed from the menu (fixture list is empty)")
        }
    }

    /// S7b (added): the same push on Notifications, whose fixture list has rows.
    func test08_S7b_menuNotificationsPush() {
        scenario("S7b", probe: "notifications") {
            guard self.pushFromMenu("menu.notifications", probe: "notifications") else {
                return .blocked("could not push Notifications from the menu")
            }
            return .ready("Notifications pushed from the menu")
        }
    }

    /// S8: S7, then the back button -> crown on `menu`.
    func test09_S8_likesBackToMenu() {
        scenario("S8", probe: "menu") {
            guard self.pushFromMenu("menu.likes", probe: "likes") else {
                return .blocked("could not push Likes from the menu")
            }
            let how = self.tapSystemBack()
            self.settle()
            guard !self.probe("likes").exists else {
                return .blocked("the Likes screen is still up (back tried via \(how))")
            }
            guard self.onScreen("menu") else {
                return .blocked("back from Likes landed on the wrong page (\(self.pagerNote()))")
            }
            return .ready("Likes, back via \(how)")
        }
    }

    /// S9: tap a post -> crown on `post`.
    func test10_S9_postDetail() {
        scenario("S9", probe: "post") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            return .ready("first post opened")
        }
    }

    /// S10: S9, then the back button -> `feed.forYou`.
    func test11_S10_postBackToFeedButton() {
        scenario("S10", probe: "feed.forYou") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            let how = self.tapSystemBack()
            self.settle()
            guard !self.probe("post").exists else {
                return .blocked("the post page is still up (back tried via \(how))")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("back from the post landed on the wrong page (\(self.pagerNote()))")
            }
            return .ready("post, back via \(how)")
        }
    }

    /// S11: S9, then swipe right back -> `feed.forYou`. `SwipeBack` needs a start
    /// more than 22 pt from the left edge (closer is the system's own pop) and more
    /// than 55 pt of travel, so the drag starts mid-screen.
    func test12_S11_postBackToFeedSwipe() {
        scenario("S11", probe: "feed.forYou") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62))
            let end = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.62))
            start.press(forDuration: 0.08, thenDragTo: end)
            self.settle()
            guard !self.probe("post").exists else {
                return .blocked("swipe right did not pop the post")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("swipe right popped to the wrong page (\(self.pagerNote()))")
            }
            return .ready("post, popped by a mid-screen swipe right")
        }
    }

    /// S12: tap a photo tile -> crown in the viewer (it zooms: recorded, not
    /// measured, it is a `digitalCrownRotation` page with no scroll probe) -> close
    /// button -> crown on `feed.forYou`.
    func test13_S12_photoViewer() {
        scenario("S12", probe: "feed.forYou") {
            guard self.openViewer(tile: "media.tile." + FixtureID.photoPost + ".0") else {
                return .blocked("the first post's photo tile did not open the viewer")
            }
            let before = self.read("feed.forYou")?.y
            self.rotate()
            self.settle()
            let x = self.coverXNote()
            guard let how = self.closeViewer() else {
                return .blocked("the viewer would not close (swipe down / X), \(x)")
            }
            self.settle()
            guard !self.element("media.viewer").exists else {
                return .blocked("the viewer did not close")
            }
            // The crown belongs to the photo: the feed must be where it was left.
            let after = self.read("feed.forYou")?.y
            guard let before, let after, abs(after - before) < 5 else {
                return .blocked("BUG the feed moved behind the photo: \(before ?? -1) -> \(after ?? -1)")
            }
            return .ready("photo viewer opened, \(x), closed by \(how), feed stayed at \(Int(after))")
        }
    }

    /// S13: the GIF half of S12. The fixture timeline has no GIF, so this is
    /// recorded as skipped rather than failed.
    func test14_S13_gifViewer() {
        guard Self.selected("S13") else { return }
        report("S13", 0, "SKIPPED", note: "measured as S21 (GIF fixture added)")
    }

    /// S14: S12 with the video in the fixture timeline (scrolled into reach first:
    /// a touch before the last navigation step is allowed).
    func test15_S14_videoViewer() {
        scenario("S14", probe: "feed.forYou", first: FixtureID.videoPost) {
            guard self.openViewer(tile: "media.tile." + FixtureID.videoPost + ".0") else {
                return .blocked("the video tile never became tappable")
            }
            self.rotate()
            self.settle()
            let x = self.coverXNote()
            guard let how = self.closeViewer() else {
                return .blocked("the viewer would not close (swipe down / X), \(x)")
            }
            self.settle()
            guard !self.element("media.viewer").exists else {
                return .blocked("the viewer did not close")
            }
            return .ready("video viewer opened, \(x), closed by \(how)")
        }
    }

    /// S15: tap an avatar -> profile sheet -> crown on `profile`.
    func test16_S15_profileSheet() {
        scenario("S15", probe: "profile") {
            guard self.tap("avatar." + FixtureID.photoPost) else {
                return .blocked("the first post's avatar was not tappable")
            }
            guard self.probe("profile").waitForExistence(timeout: 10) else {
                return .blocked("the profile sheet did not open")
            }
            return .ready("profile sheet from the first post's avatar")
        }
    }

    /// S16: S15, then the sheet's Close button -> crown on `feed.forYou`.
    func test17_S16_profileCloseBackToFeed() {
        scenario("S16", probe: "feed.forYou") {
            guard self.tap("avatar." + FixtureID.photoPost) else {
                return .blocked("the first post's avatar was not tappable")
            }
            guard self.probe("profile").waitForExistence(timeout: 10) else {
                return .blocked("the profile sheet did not open")
            }
            guard self.tap("sheet.close") else {
                return .blocked("the sheet's Close button was not tappable")
            }
            self.settle()
            guard !self.probe("profile").exists else {
                return .blocked("the sheet did not close")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("closing the sheet left a different page (\(self.pagerNote()))")
            }
            return .ready("profile sheet, closed with Close")
        }
    }

    /// S17: crown-refresh at the top (rotate a lot, ten half-turns) then crown the
    /// other way, on `feed.forYou`. Whether the big rotation actually tripped the
    /// crown refresh (`PullToRefresh` needs 90 pt of accumulated overscroll) is
    /// recorded in the row, not asserted; the assertion is that the crown still
    /// scrolls afterwards.
    func test18_S17_crownRefreshAtTop() {
        let name = "feed.forYou"
        guard Self.selected("S17") else { return }
        for iteration in 1...Self.iterations {
            launch()
            guard probeExists(name), let start = read(name) else {
                report("S17", iteration, "NOPROBE", note: "probe.\(name) never appeared")
                XCTFail("S17: probe.\(name) never appeared")
                app.terminate()
                continue
            }
            guard onScreen(name) else {
                report("S17", iteration, "BLOCKED", note: "For You is not on screen (\(pagerNote()))")
                app.terminate()
                continue
            }
            settle()
            // A lot, at the top: the refresh path, whichever direction the crown
            // turns the list.
            rotate(times: 10)
            settle()
            let pill = pillVisible
            let middle = read(name) ?? start
            rotate(clockwise: false)
            settle()
            let end = read(name)
            let dy = (end?.y ?? middle.y) - middle.y
            let verdict = abs(dy) >= Self.passMark ? "MOVED" : "STILL"
            report("S17", iteration, verdict, dy: dy, y0: middle.y, y1: end?.y,
                   reading: middle,
                   note: "up x10 then down x4, refresh pill \(pill ? "seen" : "not seen")")
            XCTAssertGreaterThanOrEqual(abs(dy), Self.passMark,
                                        "S17 iteration \(iteration): the crown did not scroll \(name) after rotating at the top")
            app.terminate()
        }
    }

    /// S18 (added): menu -> Bookmarks (push) -> crown on `bookmarks`.
    func test19_S18_menuBookmarksPush() {
        scenario("S18", probe: "bookmarks") {
            guard self.pushFromMenu("menu.bookmarks", probe: "bookmarks") else {
                return .blocked("could not push Bookmarks from the menu")
            }
            return .ready("Bookmarks pushed from the menu")
        }
    }

    /// S19 (added): Bookmarks, then back -> crown on `menu`.
    func test20_S19_bookmarksBackToMenu() {
        scenario("S19", probe: "menu") {
            guard self.pushFromMenu("menu.bookmarks", probe: "bookmarks") else {
                return .blocked("could not push Bookmarks from the menu")
            }
            let how = self.tapSystemBack()
            self.settle()
            guard !self.probe("bookmarks").exists else {
                return .blocked("the Bookmarks screen is still up (back tried via \(how))")
            }
            guard self.onScreen("menu") else {
                return .blocked("back from Bookmarks landed on the wrong page (\(self.pagerNote()))")
            }
            return .ready("Bookmarks, back via \(how)")
        }
    }

    /// S20 (added): Notifications (a list with rows), then back -> crown on `menu`.
    func test21_S20_notificationsBackToMenu() {
        scenario("S20", probe: "menu") {
            guard self.pushFromMenu("menu.notifications", probe: "notifications") else {
                return .blocked("could not push Notifications from the menu")
            }
            let how = self.tapSystemBack()
            self.settle()
            guard !self.probe("notifications").exists else {
                return .blocked("the Notifications screen is still up (back tried via \(how))")
            }
            guard self.onScreen("menu") else {
                return .blocked("back from Notifications landed on the wrong page (\(self.pagerNote()))")
            }
            return .ready("Notifications, back via \(how)")
        }
    }

    /// S21 (added): the GIF half of S12, now that the fixture timeline has one.
    func test22_S21_gifViewer() {
        scenario("S21", probe: "feed.forYou", first: FixtureID.gifPost) {
            guard self.openViewer(tile: "media.tile." + FixtureID.gifPost + ".0") else {
                return .blocked("the GIF tile never became tappable")
            }
            self.rotate()
            self.settle()
            let x = self.coverXNote()
            guard let how = self.closeViewer() else {
                return .blocked("the viewer would not close (swipe down / X), \(x)")
            }
            self.settle()
            guard !self.element("media.viewer").exists else {
                return .blocked("the viewer did not close")
            }
            return .ready("GIF viewer opened, \(x), closed by \(how)")
        }
    }

    /// S22 (added): post page, then back with the button, then the hamburger -> crown on
    /// `menu` (a tapped control after a pop).
    func test23_S22_postBackThenHamburger() {
        scenario("S22", probe: "menu") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            let how = self.tapSystemBack()
            self.settle()
            guard !self.probe("post").exists else {
                return .blocked("the post page is still up (back tried via \(how))")
            }
            guard self.tap("chrome.menuToggle") else {
                return .blocked("the hamburger button was not tappable after the pop")
            }
            self.settle()
            guard self.onScreen("menu") else {
                return .blocked("the hamburger did not open the menu (\(self.pagerNote()))")
            }
            return .ready("post, back via \(how), hamburger")
        }
    }

    /// S24 (device bug 2026-11-18): open a post, open its photo, close the viewer
    /// (swipe down), then ONE back tap must pop the post -> crown on `feed.forYou`.
    /// On the device the first back tap after the viewer did nothing.
    func test25_S24_postMediaThenBack() { postMediaThenBack("S24", preferX: false) }

    /// S24b: S24, closing the viewer with watchOS' X when it has one.
    func test26_S24b_postMediaXThenBack() { postMediaThenBack("S24b", preferX: true) }

    private func postMediaThenBack(_ id: String, preferX: Bool) {
        scenario(id, probe: "feed.forYou") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            self.settle()
            // By crown: a finger swipe here can hang the app under XCUITest (seen since 1.0,
            // never on the Watch), long before the photo this test is about.
            self.crownIntoView("media.tile." + FixtureID.photoPost + ".0")
            guard self.tapHittable("media.tile." + FixtureID.photoPost + ".0", attempts: 1),
                  self.element("media.viewer").waitForExistence(timeout: 10) else {
                return .blocked("the post page's photo did not open the viewer")
            }
            self.settle()
            let before = self.read("post")?.y
            self.rotate()
            self.settle()
            let x = self.coverXNote()
            guard let how = self.closeViewer(preferX: preferX) else {
                return .blocked("the viewer would not close (\(x))")
            }
            self.settle()
            guard self.probe("post").exists else {
                return .blocked("closing the viewer left the post page")
            }
            let after = self.read("post")?.y
            guard let before, let after, abs(after - before) < 5 else {
                return .blocked("BUG the post moved behind the photo: \(before ?? -1) -> \(after ?? -1)")
            }
            let first = self.tapSystemBack()
            self.settle()
            if self.probe("post").exists {
                let second = self.tapSystemBack()
                self.settle()
                let popped = !self.probe("post").exists
                return .blocked("BUG first back tap ignored (\(first)); second tap \(popped ? "popped" : "also ignored") (\(second)); \(x), closed by \(how)")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("back landed on the wrong page (\(self.pagerNote()))")
            }
            return .ready("post, photo, \(x), closed by \(how), one back tap (\(first))")
        }
    }

    /// SP1 (device bug 2026-11-18): read For You a few posts down, swipe to Following
    /// and back -> For You is where it was (not the top), and the crown scrolls it.
    func test27_SP1_placeKeptForYou() {
        placeKept("SP1", feed: "feed.forYou",
                  away: { self.swipe(to: "feed.following", right: false) },
                  back: { self.swipe(to: "feed.forYou", right: true) })
    }

    /// SP2: the same for Following (swipe to For You and back).
    func test28_SP2_placeKeptFollowing() {
        placeKept("SP2", feed: "feed.following",
                  away: { self.swipe(to: "feed.forYou", right: true) },
                  back: { self.swipe(to: "feed.following", right: false) })
    }

    /// SP3: For You a few posts down, hamburger to the menu, toolbar back to the feed.
    func test29_SP3_placeKeptViaMenu() {
        placeKept("SP3", feed: "feed.forYou",
                  away: {
                      guard self.tap("chrome.menuToggle", attempts: 1) else { return false }
                      self.settle()
                      return self.onScreen("menu")
                  },
                  back: {
                      guard self.tap("chrome.menuToggle", attempts: 1) else { return false }
                      self.settle()
                      return self.onScreen("feed.forYou")
                  })
    }

    private func placeKept(_ id: String, feed: String,
                           away: @escaping () -> Bool, back: @escaping () -> Bool) {
        scenario(id, probe: feed) {
            if feed == "feed.following" {
                guard self.swipe(to: "feed.following", right: false) else {
                    return .blocked("swipe left did not land on Following (\(self.pagerNote()))")
                }
            }
            for _ in 0..<3 {
                self.app.swipeUp()
                Thread.sleep(forTimeInterval: 0.4)
            }
            self.settle()
            guard let before = self.read(feed), abs(before.y) > 150 else {
                return .blocked("could not scroll \(feed) down first")
            }
            guard away() else { return .blocked("could not leave \(feed) (\(self.pagerNote()))") }
            guard back() else { return .blocked("could not return to \(feed) (\(self.pagerNote()))") }
            self.settle()
            guard let after = self.read(feed) else {
                return .blocked("probe.\(feed) unreadable after returning")
            }
            // The scroll view is never recreated now: watchOS keeps the offset, so the
            // same post is on top at the same pixel. No restore, no black cover.
            let drift = after.y - before.y
            let key = feed == "feed.forYou" ? "place.forYou" : "place.following"
            let evidence = (self.element(key).value as? String) ?? "no place marker"
            let place = String(format: "y %.0f -> %.0f (drift %.0f)", before.y, after.y, drift)
            guard abs(drift) <= 5 else { return .blocked("BUG place moved: \(place) [\(evidence)]") }
            return .ready("place kept: \(place)")
        }
    }

    /// SR1: crown turned *up* at the top of For You (past the top: the rubber band)
    /// -> a refresh starts once the crown stops (release-to-refresh), and the crown
    /// still scrolls the feed afterwards.
    func test30_SR1_crownRefreshAtTop() { refreshAtTop("SR1", finger: false) }

    /// SR2: finger pull down from the top past the threshold, then let go -> refresh.
    func test31_SR2_fingerPullRelease() { refreshAtTop("SR2", finger: true) }

    /// SR3: one long crown spin from down the feed into the top must not refresh.
    func test32_SR3_spinToTopDoesNotRefresh() {
        scenario("SR3", probe: "feed.forYou") {
            self.rotate(times: 4)
            guard let down = self.read("feed.forYou"), down.y > 150 else {
                return .blocked("could not scroll down first")
            }
            self.rotate(clockwise: false, times: 1, delta: 5)
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                if self.pillVisible {
                    return .blocked("BUG refreshed after spinning up to the top")
                }
            }
            guard let top = self.read("feed.forYou"), top.y < 0 else {
                return .blocked("the spin did not reach the top")
            }
            return .ready("no refresh, y \(Int(down.y)) -> \(Int(top.y)) [\(top.raw.prefix(300))]")
        }
    }

    private func refreshAtTop(_ id: String, finger: Bool) {
        scenario(id, probe: "feed.forYou") {
            guard self.onScreen("feed.forYou") else {
                return .blocked("For You is not on screen (\(self.pagerNote()))")
            }
            var crownNote = ""
            // The status line says the refresh ran ("Refreshing", then its result for
            // 1.5 s). It is polled *between* crown turns too: the refresh can fire
            // mid-rotation, long before the rotation finishes.
            var seen = false
            func poll() {
                if !seen { seen = self.pillVisible }
                // The app's own count: the fixture refresh is over before a crown turn ends.
                if !seen, let raw = self.read("feed.forYou")?.raw,
                   let fires = raw.range(of: "fires[1-9]", options: .regularExpression) {
                    seen = !fires.isEmpty
                }
            }
            if finger {
                let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                let end = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
                // The plain variant (the velocity/hold overload may not exist on watchOS).
                start.press(forDuration: 0.1, thenDragTo: end)
            } else {
                // Which crown direction scrolls up is not ours to assume: the one that
                // leaves the probe at (or above) the top is the refresh direction.
                let before = self.read("feed.forYou")?.y ?? 0
                // Two light turns make one refresh. Looked for after each pair: "Updated"
                // is only up for 1.5 s, less than one turn takes here.
                for _ in 0..<5 where !seen {
                    self.rotate(clockwise: false, times: 2)
                    poll()
                }
                let after = self.read("feed.forYou")?.y ?? 0
                if after > before + 20 {
                    // That scrolled down: go back to the top and turn the other way.
                    self.rotate(clockwise: true, times: 20)
                }
                poll()
                // `os` = the overscroll travel the crown actually produced. 0 means the
                // crown never rubber-bands at the top, so no threshold can fire.
                if let r = self.read("feed.forYou") {
                    crownNote = String(format: " (crown os=%.1f mx=%.1f mn=%.1f fresh=%.1f dip=%.0f) [%@]",
                                       r.os, r.mx, r.mn, r.fr, r.dip, String(r.raw.prefix(400)))
                }
            }
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline, !seen {
                poll()
                if !seen { Thread.sleep(forTimeInterval: 0.2) }
            }
            guard seen else { return .blocked("BUG no refresh after \(finger ? "the pull + release" : "the crown at the top")\(crownNote)") }
            let trace = self.read("feed.forYou").map { String($0.raw.prefix(300)) } ?? "-"
            return .ready("refresh ran after \(finger ? "pull + release" : "crown at the top")\(crownNote) {\(trace)}")
        }
    }

    /// S23 (added): Bookmarks pushed from the menu, popped by a mid-screen swipe right ->
    /// crown on `menu`. A page-style TabView once left a black screen exactly here; the
    /// menu probe being on screen is the check that the pager is still drawn.
    func test24_S23_bookmarksSwipeBackToMenu() {
        scenario("S23", probe: "menu") {
            guard self.pushFromMenu("menu.bookmarks", probe: "bookmarks") else {
                return .blocked("could not push Bookmarks from the menu")
            }
            let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62))
            let end = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.62))
            start.press(forDuration: 0.08, thenDragTo: end)
            self.settle()
            guard !self.probe("bookmarks").exists else {
                return .blocked("swipe right did not pop Bookmarks")
            }
            guard self.onScreen("menu") else {
                return .blocked("after the swipe pop the menu is not on screen — black screen? (\(self.pagerNote()))")
            }
            return .ready("Bookmarks, popped by a mid-screen swipe right")
        }
    }

    /// SHOT (diagnostic, 2026-11-20): screenshots while switching timelines, to see
    /// what "a rectangle box appears when going from For You to Following" is.
    func test40_switchShots() {
        guard Self.selected("SHOT") else { return }
        launch()
        shot("0-launch")
        guard swipe(to: "feed.following", right: false) else {
            XCTFail("SHOT: could not reach Following"); return
        }
        app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
        app.swipeUp(); Thread.sleep(forTimeInterval: 0.6)
        shot("1-following-scrolled")
        guard swipe(to: "feed.forYou", right: true) else {
            XCTFail("SHOT: could not return to For You"); return
        }
        Thread.sleep(forTimeInterval: 0.6)
        shot("2-forYou")
        // Return to Following with raw swipes so the first moments are captured.
        app.swipeLeft()
        shot("3-return-immediate")
        Thread.sleep(forTimeInterval: 0.3)
        shot("4-return-300ms")
        Thread.sleep(forTimeInterval: 0.7)
        shot("5-return-1s")
        Thread.sleep(forTimeInterval: 1.0)
        shot("6-return-2s")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// S25 (device report 2026-11-20): the system back chevron was ignored while the
    /// list was still decelerating. Tap it right after a swipe, with no settle.
    func test41_S25_backWhileDecelerating() {
        scenario("S25", probe: "feed.forYou", first: FixtureID.photoPost) {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            self.settle()
            self.app.swipeUp()                       // still decelerating below
            // A plain coordinate tap in the back corner: no accessibility query, which
            // itself timed out while the main thread was busy (the symptom under test).
            self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
            Thread.sleep(forTimeInterval: 1.2)
            let how = "coordinate (0.10, 0.11)"
            guard !self.probe("post").exists else {
                return .blocked("BUG back ignored while decelerating (tapped via \(how))")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("back popped to the wrong page (\(self.pagerNote()))")
            }
            return .ready("back while decelerating, one tap (\(how))")
        }
    }

    /// S26: the root toolbar button (back to the feed) right after scrolling the menu.
    func test42_S26_menuBackWhileDecelerating() {
        scenario("S26", probe: "feed.forYou") {
            guard self.tap("chrome.menuToggle") else { return .blocked("hamburger not tappable") }
            self.settle()
            guard self.onScreen("menu") else { return .blocked("menu did not open") }
            self.app.swipeUp()                       // menu list decelerating
            guard self.tap("chrome.menuToggle", attempts: 1) else {
                return .blocked("toolbar button not tappable on the menu")
            }
            Thread.sleep(forTimeInterval: 1.2)
            guard self.onScreen("feed.forYou") else {
                return .blocked("BUG toolbar back ignored while the menu was scrolling (\(self.pagerNote()))")
            }
            return .ready("menu toolbar back while decelerating")
        }
    }

    /// S27 (device report 2026-11-20): the system edge swipe no longer pops a post.
    func test43_S27_postEdgeSwipe() {
        scenario("S27", probe: "feed.forYou") {
            guard self.tap("post.open." + FixtureID.photoPost) else {
                return .blocked("the first post's text link was not tappable")
            }
            guard self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            self.settle()
            let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
            let end = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
            self.settle()
            guard !self.probe("post").exists else {
                return .blocked("BUG the system edge swipe did not pop the post")
            }
            guard self.onScreen("feed.forYou") else {
                return .blocked("edge swipe popped to the wrong page (\(self.pagerNote()))")
            }
            return .ready("system edge swipe popped the post")
        }
    }

    /// S28 (review 2026-12-20, SH-1): the corner back on a saved post must return to the
    /// Saved list, not pop the list underneath and land on the menu.
    func test50_S28_savedDetailCornerBack() {
        scenario("S28", probe: "saved") {
            guard self.tap("post.open." + FixtureID.photoPost),
                  self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            self.settle()
            // Saved posts survive a relaunch: only the first iteration has to save it.
            let save = self.app.buttons.matching(NSPredicate(format: "label == %@", "Save for offline")).firstMatch
            if save.exists { save.tap(); self.settle() }
            self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
            self.settle()
            guard self.pushFromMenu("menu.saved", probe: "saved") else {
                return .blocked("could not push Saved from the menu")
            }
            self.settle()
            self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
            let remove = self.app.buttons["Remove from saved"]
            var tries = 0
            while !remove.exists, tries < 5 {
                self.settle()
                if self.app.navigationBars["Saved post"].exists { break }
                tries += 1
            }
            guard remove.exists || self.app.navigationBars["Saved post"].exists else {
                return .blocked("the saved post did not open")
            }
            self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
            Thread.sleep(forTimeInterval: 1.5)
            if self.onScreen("menu") { return .blocked("BUG the corner back skipped the Saved list (menu)") }
            guard self.onScreen("saved"), !remove.exists else {
                return .blocked("BUG still on the saved post, or elsewhere (\(self.pagerNote()))")
            }
            return .ready("saved post, corner back to the Saved list")
        }
    }

    /// S29 (SH-2): an edge swipe on a 2-deep stack (menu, Likes, post) pops exactly one
    /// screen, although the system pop and `SwipeBack` can both see the drag.
    func test51_S29_edgeSwipePopsOne() {
        scenario("S29", probe: "likes") {
            guard self.pushFromMenu("menu.likes", probe: "likes") else {
                return .blocked("could not push Likes from the menu")
            }
            self.settle()
            guard self.tap("post.open." + FixtureID.photoPost),
                  self.probe("post").waitForExistence(timeout: 10) else {
                return .blocked("the post page did not open")
            }
            self.settle()
            let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
            let end = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
            Thread.sleep(forTimeInterval: 1.5)
            if self.onScreen("menu") { return .blocked("BUG one edge swipe popped two screens") }
            guard !self.probe("post").exists else { return .blocked("BUG the edge swipe did not pop") }
            return .ready("edge swipe popped one screen")
        }
    }

    /// S30 (w-media-1): close a video opened inside the profile sheet -> crown on the sheet.
    func test52_S30_sheetVideoThenCrown() {
        scenario("S30", probe: "profile") {
            guard self.tap("avatar." + FixtureID.photoPost),
                  self.probe("profile").waitForExistence(timeout: 10) else {
                return .blocked("the profile sheet did not open")
            }
            self.settle()
            guard self.slowScrollTap("media.tile." + FixtureID.videoPost + ".0", fromTop: false),
                  self.element("media.viewer").waitForExistence(timeout: 10) else {
                return .blocked("the video tile in the sheet never became tappable")
            }
            self.rotate()
            self.settle()
            guard let how = self.closeViewer() else { return .blocked("BUG the viewer would not close") }
            self.settle()
            guard self.probe("profile").exists else {
                return .blocked("BUG closing the video closed the sheet too (\(self.pagerNote()))")
            }
            return .ready("video in the sheet, closed by \(how)")
        }
    }

    /// SHOT4: the loading rim while Likes is pushed and popped: it must stay on the
    /// display's edge while the screen under it slides.
    func test55_glowStaysPut() {
        guard Self.selected("SHOT4") else { return }
        launch(extra: ["-PerchFixtureDelay", "6"])
        guard tap("chrome.menuToggle") else { XCTFail("no menu button"); return }
        settle()
        guard slowScrollTap("menu.likes", label: "Likes", fromTop: false) else { XCTFail("no Likes row"); return }
        for i in 0..<8 { shot("40-glow-push-\(i)") }
        XCTAssertTrue(probe("likes").waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
        for i in 0..<5 { shot("41-glow-pop-\(i)") }
    }

    /// IMG / IMGF: is each picture there when its post scrolls in? Reads `probe.images`
    /// after the same reading session over the same simulated 150 KB/s link: calm
    /// scrolling (IMG) and quick flicks (IMGF).
    func test58_imagesReady() {
        for (id, velocity, pause) in [("IMG", XCUIGestureVelocity.default, 1.6), ("IMGF", .fast, 0.4)]
        where Self.selected(id) {
            for i in 1...Self.iterations {
                let app = XCUIApplication()
                app.launchArguments = ["-PerchFixtures", "YES", "-homeKind", "forYou", "-crownVariant", Self.variant,
                                       "-PerchImageBench", "\(id)\(i)x\(Int(Date().timeIntervalSince1970))"]
                app.launch()
                self.app = app
                Thread.sleep(forTimeInterval: 9)
                if i == 1 { shot("80-\(id)-start") }
                for swipe in 0..<16 {
                    app.swipeUp(velocity: velocity)
                    Thread.sleep(forTimeInterval: pause)
                    if i == 1, swipe % 5 == 2 { shot("81-\(id)-\(swipe)") }
                }
                Thread.sleep(forTimeInterval: 1)
                let value = element("probe.images").value as? String ?? "unreadable"
                report(id, i, "DATA", note: value)
                app.terminate()
            }
        }
    }

    /// S32: the For You icon on the watch face, tapped while the feed is scrolled down -> its top.
    func test61_S32_faceIconGoesToTop() {
        guard Self.selected("S32") else { return }
        for i in 1...Self.iterations {
            launch(extra: ["-PerchLink", "perch://feed/forYou", "-PerchLinkAfter", "40"])
            rotate(times: 3)
            let down = read("feed.forYou")?.y ?? 0
            let deadline = Date().addingTimeInterval(60)
            var y = down
            while Date() < deadline, y > 0 { Thread.sleep(forTimeInterval: 1); y = read("feed.forYou")?.y ?? y }
            let ok = down > 150 && y <= 0
            report("S32", i, ok ? "MOVED" : "BLOCKED", note: (ok ? "" : "BUG ") + "icon tap: \(Int(down)) -> \(Int(y))")
            XCTAssertTrue(ok)
            app.terminate()
        }
    }

    /// S33: a post tapped on the watch face that is not stored any more -> its page (or "unavailable").
    func test62_S33_facePostNotStored() {
        guard Self.selected("S33") else { return }
        for i in 1...Self.iterations {
            launch(extra: ["-PerchLink", "perch://feed/forYou/990099", "-PerchLinkAfter", "6"])
            let page = probe("post").waitForExistence(timeout: 30)
            let gone = !page && app.staticTexts["This post is unavailable."].exists
            settle()
            shot("100-post-by-id-\(i)")
            report("S33", i, page || gone ? "MOVED" : "BLOCKED", note: page ? "post page opened" : gone ? "unavailable" : "BUG nothing opened")
            XCTAssertTrue(page || gone)
            app.terminate()
        }
    }

    /// S34: a refresh of For You leaves Following where its reader left it.
    func test63_S34_refreshLeavesOtherFeed() {
        scenario("S34", probe: "feed.following") {
            guard self.swipe(to: "feed.following", right: false) else { return .blocked("no Following") }
            self.rotate(times: 2)
            self.settle()
            guard let before = self.read("feed.following")?.y, before > 100 else {
                return .blocked("could not scroll Following down first")
            }
            guard self.swipe(to: "feed.forYou", right: true) else { return .blocked("no For You") }
            let start = self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.1, thenDragTo: self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            Thread.sleep(forTimeInterval: 4)
            guard self.read("feed.forYou")?.raw.range(of: "fires[1-9]", options: .regularExpression) != nil else {
                return .blocked("For You did not refresh")
            }
            guard self.swipe(to: "feed.following", right: false) else { return .blocked("no way back") }
            self.settle()
            let after = self.read("feed.following")
            // `fires` is one count for both feeds, so only the place can tell.
            guard let after, abs(after.y - before) <= 5 else {
                return .blocked("BUG Following moved: \(before) -> \(after?.raw.prefix(200) ?? "-")")
            }
            return .ready("For You refreshed, Following stayed at \(Int(before))")
        }
    }

    /// Both feeds scrolled down, ending on Following. nil = it worked.
    private func scrollBothFeeds() -> String? {
        rotate(times: 2)
        guard let a = read("feed.forYou")?.y, a > 100 else { return "could not scroll For You down" }
        guard swipe(to: "feed.following", right: false) else { return "no Following" }
        rotate(times: 2)
        guard let b = read("feed.following")?.y, b > 100 else { return "could not scroll Following down" }
        return nil
    }

    private func leaveAndReturn() {
        XCUIApplication(bundleIdentifier: "com.apple.NanoSettings").launch()
        Thread.sleep(forTimeInterval: 4)
        app.activate()
        Thread.sleep(forTimeInterval: 5)
    }

    /// S35: after an account switch both feeds start at the top.
    func test64_S35_accountSwitchStartsAtTop() {
        scenario("S35", extra: ["-PerchSecondAccount", "YES"], probe: "feed.following") {
            if let why = self.scrollBothFeeds() { return .blocked(why) }
            guard self.tap("chrome.menuToggle", attempts: 1) else { return .blocked("no menu button") }
            self.settle()
            guard self.tap("menu.account") else { return .blocked("no account row") }
            let other = self.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Profile not loaded")).firstMatch
            guard other.waitForExistence(timeout: 10) else { return .blocked("no second account") }
            other.tap()
            Thread.sleep(forTimeInterval: 4)
            guard self.onScreen("feed.forYou"), let a = self.read("feed.forYou")?.y else { return .blocked("not on For You") }
            guard self.swipe(to: "feed.following", right: false), let b = self.read("feed.following")?.y else {
                return .blocked("no Following after the switch")
            }
            guard a <= 0, b <= 0 else { return .blocked("BUG not at the top: For You \(a), Following \(b)") }
            return .ready("For You \(Int(a)), Following \(Int(b))")
        }
    }

    /// S36: the app was left and its feeds are old -> both refresh and start at the top, and
    /// the crown works at once. Not `scenario`: its crown check would come after a swipe back
    /// to a feed, where the simulator's crown is dead since 1.0.0 (SP1; fine on the Watch).
    func test65_S36_enteringStartsAtTop() {
        guard Self.selected("S36") else { return }
        for i in 1...Self.iterations {
            launch(extra: ["-PerchStaleAfter", "1"])
            var note = scrollBothFeeds() ?? ""
            if note.isEmpty {
                leaveAndReturn()
                let b = read("feed.following")?.y ?? 999
                rotate(times: 2)
                settle()
                let moved = (read("feed.following")?.y ?? -999) - b
                _ = swipe(to: "feed.forYou", right: true)
                let a = read("feed.forYou")?.y ?? 999
                if a > 0 || b > 0 || moved < 20 { note = "BUG " }
                note += "For You \(Int(a)), Following \(Int(b)), crown after entering moved \(Int(moved))"
            }
            let ok = note.hasPrefix("For You")
            report("S36", i, ok ? "MOVED" : "BLOCKED", note: note)
            XCTAssertTrue(ok)
            app.terminate()
        }
    }

    /// S37: left only for a moment, nothing to refresh -> the reader's place is kept.
    func test66_S37_shortAbsenceKeepsPlace() {
        scenario("S37", probe: "feed.following") {
            if let why = self.scrollBothFeeds() { return .blocked(why) }
            guard let before = self.read("feed.following")?.y else { return .blocked("Following unreadable") }
            self.leaveAndReturn()
            guard let after = self.read("feed.following")?.y, abs(after - before) <= 5 else {
                return .blocked("BUG the place was lost from \(before)")
            }
            return .ready("stayed at \(Int(after))")
        }
    }

    /// S39: left and entered with a photo open; it is closed, the reader scrolls down. The next
    /// time the feed is in front (here: back from Notifications) their place must still be there.
    func test77_S39_placeAfterMediaOnEntering() {
        guard Self.selected("S39") else { return }
        launch(extra: ["-PerchStaleAfter", "1"])
        guard openViewer(tile: "media.tile." + FixtureID.photoPost + ".0") else { XCTFail("no photo"); return }
        leaveAndReturn()
        _ = closeViewer()
        Thread.sleep(forTimeInterval: 2)
        for _ in 0..<4 { nudge() }
        settle()
        let before = read("feed.forYou")?.y ?? -999
        guard before > 100 else { report("S39", 1, "BLOCKED", note: "could not scroll down: \(before)"); XCTFail("S39"); return }
        guard pushFromMenu("menu.notifications", probe: "notifications") else { XCTFail("no notifications"); return }
        _ = swipe(to: "menu", right: true)
        _ = swipe(to: "feed.forYou", right: false)
        let after = read("feed.forYou")?.y ?? -999
        let ok = abs(after - before) <= 5
        report("S39", 1, ok ? "MOVED" : "BLOCKED", note: "\(ok ? "" : "BUG ")from \(Int(before)) to \(Int(after))")
        XCTAssertTrue(ok)
    }

    /// SHOT17: a reply opens at itself, not at the post it answers; an own post has Share and
    /// Delete, asks first, and is gone from the feed.
    func test78_postPageShots() {
        guard Self.selected("SHOT17") else { return }
        launch(extra: ["-PerchScreen", "post"])
        Thread.sleep(forTimeInterval: 3)
        shot("170-reply-opened")
        let opened = read("post")?.y ?? -999
        for _ in 0..<2 { nudge(from: 0.45, to: 0.88) }
        settle()
        shot("171-its-parent-above")
        let above = read("post")?.y ?? 999
        print("SHOT17 opened at \(opened), after scrolling up \(above)")
        XCTAssertTrue(opened > -50, "it did not open at the reply")
        XCTAssertTrue(above < opened - 20, "the post above cannot be reached")
        app.terminate()
        launch()
        guard tap("post.open." + FixtureID.photoPost), probe("post").waitForExistence(timeout: 10) else { XCTFail("no post"); return }
        settle()
        let save = app.buttons["Save for offline"].firstMatch
        if save.exists { save.tap() }
        Thread.sleep(forTimeInterval: 4)
        let delete = element("post.delete")
        for _ in 0..<8 where !(delete.exists && delete.frame.midY < 190) { nudge() }
        shot("172-own-post")
        delete.tap(); settle()
        shot("173-asks")
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Delete' AND identifier != 'post.delete'")).firstMatch
        guard sure.waitForExistence(timeout: 5) else { XCTFail("it did not ask"); return }
        sure.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("174-back-in-the-feed")
        XCTAssertTrue(onScreen("feed.forYou"), "it did not go back")
        XCTAssertFalse(element("post.open." + FixtureID.photoPost).exists, "the post is still in the feed")
    }

    /// SHOT18: the last searches, one of them run again, cleared; a profile's pinned post.
    func test79_searchAndPinnedShots() {
        guard Self.selected("SHOT18") else { return }
        launch(extra: ["-PerchFixtureSearches", "YES"])
        guard pushFromMenu("menu.search", probe: "search") else { XCTFail("no search"); return }
        settle()
        shot("180-recent")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'apple watch'")).firstMatch.tap()
        settle(); settle()
        shot("181-results")
        XCTAssertTrue(element("search.clear").exists, "no way back to the searches")
        element("search.clear").tap(); settle()
        shot("182-first-now")
        for _ in 0..<4 where !element("search.clearRecent").isHittable { nudge() }
        element("search.clearRecent").tap(); settle()
        shot("183-cleared")
        app.terminate()
        launch()
        guard tap("avatar." + FixtureID.photoPost, attempts: 1), probe("profile").waitForExistence(timeout: 10) else { XCTFail("no profile"); return }
        for i in 0..<3 { settle(); shot("184-profile-\(i)"); nudge() }
    }

    /// S38: a finger, then the crown, that goes up and down: ended before the rim is closed
    /// -> nothing, with it closed -> one refresh.
    func test68_S38_fingerUpAndDown() {
        guard Self.selected("S38") else { return }
        for (i, how) in ["cancel", "release", "crownback", "crown"].enumerated() {
            launch(extra: ["-PerchPullDemo", how, "-PerchFixtureDelay", "2"])
            guard tap("chrome.menuToggle", attempts: 1), tap("menu.notifications") else {
                report("S38", i + 1, "BLOCKED", note: "Notifications did not open"); continue
            }
            Thread.sleep(forTimeInterval: 14)
            // The probe only republishes when the list moves: without this scroll it still
            // showed the numbers from before the movement ("n2"), which proved nothing.
            app.swipeUp()
            settle()
            let raw = read("notifications")?.raw ?? "-"
            let played = raw.contains(how.hasPrefix("crown") ? "mo26" : how == "cancel" ? "mo41" : "mo42")
            let ok = played && raw.contains(["cancel", "crownback"].contains(how) ? "fires0" : "fires1")
            report("S38", i + 1, ok ? "MOVED" : "BLOCKED", note: "\(ok ? "" : "BUG ")\(how): \(raw.prefix(300))")
            XCTAssertTrue(ok)
            app.terminate()
        }
        XCTFail("S38 keeps its recording")
    }

    /// SHOT11: a profile that can be followed, with a banner and without; removing a saved
    /// post; the badge on a GIF.
    func test71_followRemoveGifShots() {
        guard Self.selected("SHOT11") else { return }
        launch()
        if tap("post.open." + FixtureID.photoPost), probe("post").waitForExistence(timeout: 10) {
            settle()
            let save = app.buttons["Save for offline"].firstMatch
            if save.exists { save.tap(); settle() }
            app.buttons["Remove from saved"].firstMatch.tap()
            settle()
            shot("113-remove")
        } else { XCTFail("the post did not open") }
        app.terminate()
        for (name, extra) in [("banner", ["-PerchFixtureBanner", "YES"]), ("plain", ["-PerchFixtureOther", "YES"]),
                              ("large", ["-PerchFixtureBanner", "YES", "-textScale", "1.3"])] {
            launch(extra: extra)
            if tap("avatar." + FixtureID.photoPost, attempts: 1), probe("profile").waitForExistence(timeout: 10) {
                settle(); settle()
                shot("114-follow-\(name)")
            } else { XCTFail("no profile: \(name)") }
            app.terminate()
        }
        launch(first: FixtureID.gifPost)
        let tile = element("media.tile.\(FixtureID.gifPost).0")
        for _ in 0..<14 where !(tile.exists && tile.frame.midY < 190 && tile.frame.midY > 60) { nudge() }
        shot("115-gif")
    }

    /// SHOT10: the feed on a first launch and on two relaunches, which start from stored
    /// posts. 1.1.3 drew nothing there at first.
    func test70_relaunchShowsTheFeed() {
        guard Self.selected("SHOT10") else { return }
        for i in 0..<3 {
            launch()
            shot("120-launch-\(i)")
            XCTAssertTrue(element("post.open." + FixtureID.photoPost).exists, "launch \(i): the feed is empty")
            app.terminate()
        }
    }

    /// SHOT9: what 1.1.3 changed: the pill after a refresh, a like, a refused and an unsent
    /// one, the profile with and without a banner, a video's length, removing a saved post.
    func test69_whatsNewShots() {
        guard Self.selected("SHOT9") else { return }
        func like(_ name: String, _ extra: [String]) {
            launch(extra: extra)
            // The buttons are below the first photo.
            for _ in 0..<4 where !app.buttons["Like"].firstMatch.isHittable { nudge() }
            let button = app.buttons["Like"].firstMatch
            guard button.isHittable else { XCTFail("no like button"); app.terminate(); return }
            button.tap()
            for i in 0..<3 { shot("110-\(name)-\(i)"); Thread.sleep(forTimeInterval: 0.2) }
            app.terminate()
        }
        launch(extra: ["-PerchFixtureDelay", "2"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        for i in 0..<8 { shot("109-refresh-\(i)"); Thread.sleep(forTimeInterval: 0.3) }
        app.terminate()
        like("like", [])
        like("refused", ["-PerchFixtureRefuse", "refused"])
        like("offline", ["-PerchFixtureRefuse", "offline"])
        for (name, extra) in [("plain", [String]()), ("banner", ["-PerchFixtureBanner", "YES"]),
                              ("large", ["-PerchFixtureBanner", "YES", "-textScale", "1.6"])] {
            launch(extra: extra)
            guard tap("avatar." + FixtureID.photoPost, attempts: 1) else { XCTFail("no avatar"); continue }
            shot("111-profile-\(name)-opening")
            _ = probe("profile").waitForExistence(timeout: 10)
            settle(); settle()
            shot("111-profile-\(name)")
            app.terminate()
        }
        for (name, id) in [("video", FixtureID.videoPost), ("gif", FixtureID.gifPost)] {
            launch(first: id)
            nudge(from: 0.7, to: 0.5)
            shot("112-\(name)")
            app.terminate()
        }
        launch()
        guard tap("post.open." + FixtureID.photoPost), probe("post").waitForExistence(timeout: 10) else {
            XCTFail("the post did not open"); return
        }
        settle()
        if app.buttons["Save for offline"].firstMatch.exists { app.buttons["Save for offline"].firstMatch.tap(); settle() }
        app.buttons["Remove from saved"].firstMatch.tap()
        settle()
        shot("113-remove")
    }

    /// SHOT12: the swipe back to the menu at three speeds, to look at frame by frame. Fails on
    /// purpose: Xcode keeps the screen recording of failed tests only.
    func test72_swipeBackSpeeds() {
        guard Self.selected("SHOT12") else { return }
        launch()
        for row in ["likes", "bookmarks", "notifications"] {
            for speed in [900, 2500, 6000] {
                if !onScreen("menu") { _ = tap("chrome.menuToggle"); settle() }
                guard slowScrollTap("menu." + row, label: Self.menuLabels["menu." + row]),
                      probe(row).waitForExistence(timeout: 10) else { XCTFail("SHOT12: no \(row)"); continue }
                Thread.sleep(forTimeInterval: 1.5)
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.55))
                print("SHOT12 \(row) \(speed) \(Date())")
                start.press(forDuration: 0.02, thenDragTo: end, withVelocity: XCUIGestureVelocity(CGFloat(speed)),
                            thenHoldForDuration: 0)
                Thread.sleep(forTimeInterval: 1.2)
            }
        }
        XCTFail("SHOT12 keeps its recording")
    }

    /// SHOT13: a video opened a second time plays from the copy on the Watch, also after the
    /// app was closed in between.
    func test73_videoIsKept() {
        guard Self.selected("SHOT13") else { return }
        var sources: [String] = []
        for relaunch in [true, false, true] {
            if relaunch { launch(first: FixtureID.videoPost) }
            guard openViewer(tile: "media.tile." + FixtureID.videoPost + ".0") else {
                XCTFail("SHOT13: the video did not open"); return
            }
            let opened = Date()
            var source: String?
            while source == nil, Date().timeIntervalSince(opened) < 40 {
                source = ["stored", "network"].first { element("video.source." + $0).exists }
                if source == nil { Thread.sleep(forTimeInterval: 0.3) }
            }
            guard let source else { XCTFail("SHOT13: the video never played"); return }
            print("SHOT13 source=\(source) after \(Date().timeIntervalSince(opened))")
            sources.append(source)
            Thread.sleep(forTimeInterval: 8)
            _ = closeViewer()
            settle()
        }
        XCTAssertEqual(sources.dropFirst().filter { $0 == "stored" }.count, 2, "played from: \(sources)")
    }

    // MARK: Playlists: three test clips, 1 wide, 2 tall, 3 square, 4 s each

    private func clipRow(_ n: Int) -> XCUIElement { element("playlist.clip.990000000000000000\(n)/0") }

    private func openPlaylists(_ extra: [String] = []) -> Bool {
        launch(extra: ["-PerchFixtureClips", "YES"] + extra)
        guard pushFromMenu("menu.playlist", probe: "playlist"), clipRow(1).waitForExistence(timeout: 10) else {
            XCTFail("the playlist did not open"); return false
        }
        return true
    }

    private func showList(_ list: String) {
        let button = element("playlist.list." + list)
        for _ in 0..<4 where !button.isHittable { app.swipeDown(); settle() }
        button.tap()
        settle()
        XCTAssertTrue(button.isSelected, "playlist \(list) did not open")
    }

    private func tapClip(_ n: Int) {
        for _ in 0..<4 where !clipRow(n).isHittable { nudge() }
        clipRow(n).tap()
        settle()
    }

    /// Empties playlist `list` and picks these clips in this order.
    private func fill(_ list: String, _ clips: [Int]) {
        showList(list)
        for n in 1...3 where clipRow(n).isSelected { tapClip(n) }
        showList(list)
        for n in clips {
            tapClip(n)
            XCTAssertTrue(clipRow(n).isSelected, "clip \(n) was not picked")
        }
        showList(list)
    }

    private func startPlaylist(_ button: String = "playlist.play") -> Bool {
        let play = element(button)
        guard play.waitForExistence(timeout: 5) else { XCTFail("no \(button)"); return false }
        play.tap()
        guard element("video.source.network").waitForExistence(timeout: 30) else {
            shot("never-played"); XCTFail("it never played"); return false
        }
        return true
    }

    private func film(_ name: String, _ frames: Int) {
        let began = Date()
        for i in 0..<frames {
            shot(String(format: "%@-%02d-at-%05dms", name, i, Int(Date().timeIntervalSince(began) * 1000)))
            Thread.sleep(forTimeInterval: 0.9)
        }
    }

    /// SHOT14: A gets square, wide, tall, B only tall. A plays for longer than it lasts (12 s), so
    /// the pictures show every shape and the start over. After a relaunch the choice is still
    /// there and Play goes on with the video it was closed in; Start over begins with the first.
    func test74_playlist() {
        guard Self.selected("SHOT14"), openPlaylists() else { return }
        fill("2", [])
        fill("1", [])
        shot("140-nothing-picked")
        fill("1", [3, 1, 2])
        showList("2")
        for n in 1...3 { XCTAssertFalse(clipRow(n).isSelected, "clip \(n) is in 2 too") }
        tapClip(2)
        shot("142-list-b")
        showList("1")
        for n in 1...3 { XCTAssertTrue(clipRow(n).isSelected, "2 changed 1 (clip \(n))") }
        shot("142-picked-top")
        guard startPlaylist() else { return }
        film("143-play", 18)
        _ = closeViewer()
        settle()
        XCTAssertTrue(onScreen("playlist"), "closing the video did not return to the playlist")
        XCTAssertTrue(element("playlist.startOver").exists, "it does not offer to go on")
        shot("144-left")
        app.terminate()
        guard openPlaylists() else { return }
        for n in 1...3 { XCTAssertTrue(clipRow(n).isSelected, "clip \(n) was forgotten") }
        XCTAssertTrue(element("playlist.startOver").exists, "the place was forgotten")
        shot("145-after-relaunch")
        showList("2")
        XCTAssertEqual((1...3).filter { clipRow($0).isSelected }, [2], "2 was not kept")
        showList("1")
        guard startPlaylist() else { return }
        film("146-resumed", 3)
        _ = closeViewer()
        settle()
        guard startPlaylist("playlist.startOver") else { return }
        film("147-start-over", 2)
        _ = closeViewer()
    }

    /// SHOT15: next after 2 s and previous 1.5 s later (square, wide, square); then a hand
    /// double-tap, which must hold the picture for longer than a clip lasts and not close it.
    func test75_playlistControls() {
        guard Self.selected("SHOT15"), openPlaylists(["-PerchPlaylistStep", "YES"]) else { return }
        fill("3", [3, 1, 2])
        guard startPlaylist() else { return }
        film("150-step", 7)
        _ = closeViewer()
        app.terminate()
        guard openPlaylists() else { return }
        fill("3", [3, 1, 2])
        guard startPlaylist(element("playlist.startOver").exists ? "playlist.startOver" : "playlist.play") else { return }
        XCUIDevice.shared.perform(handGesture: .doubleTap)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(element("media.viewer").exists, "the pinch closed the video")
        film("151-paused", 7)
        XCUIDevice.shared.perform(handGesture: .doubleTap)
        film("152-goes-on", 7)
        XCTAssertTrue(element("media.viewer").exists, "the second pinch closed the video")
        _ = closeViewer()
    }

    /// SHOT19: the Saved list with a post that is loading, one that waits and one that is paused; a saved
    /// video's own page, put into playlist 2 from there. Then the same list with large text.
    func test79_savedProgress() {
        guard Self.selected("SHOT19") else { return }
        for (name, extra) in [("normal", []), ("large", ["-textScale", "1.6"])] as [(String, [String])] {
            launch(extra: ["-PerchFixtureClips", "YES", "-PerchFixtureProgress", "YES"] + extra)
            guard pushFromMenu("menu.saved", probe: "saved") else { XCTFail("Saved did not open"); return }
            settle()
            for page in 0..<5 {
                shot("190-\(name)-list-\(page)")
                nudge()
                settle()
            }
        }
        launch(extra: ["-PerchFixtureClips", "YES", "-PerchFixtureProgress", "YES"])
        guard pushFromMenu("menu.saved", probe: "saved") else { XCTFail("Saved did not open"); return }
        settle()
        let text = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Test video number 1'")).firstMatch
        for _ in 0..<4 where !text.isHittable { nudge() }
        text.tap()
        guard probe("savedpost").waitForExistence(timeout: 10) else { XCTFail("the saved post did not open"); return }
        settle()
        shot("191-page")
        let button = element("saved.playlist")
        for _ in 0..<4 where !button.isHittable { nudge() }
        shot("192-page-playlist")
        let was = button.label
        button.tap()
        settle()
        shot("193-playlists")
        app.buttons.matching(NSPredicate(format: "label IN {'Add to 2', 'Remove from 2'}")).firstMatch.tap()
        settle()
        shot("194-after")
        XCTAssertNotEqual(button.label, was, "the playlist did not change")
    }

    /// SHOT16: a file that is no video: alone it says so, among others it is passed over.
    func test76_playlistBroken() {
        guard Self.selected("SHOT16"), openPlaylists(["-PerchFixtureBroken", "YES"]) else { return }
        fill("3", [2])
        element("playlist.play").tap()
        let message = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Videos unavailable")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20), "nothing says that the video cannot be played")
        shot("160-broken-alone")
        _ = closeViewer()
        settle()
        fill("3", [3, 2, 1])
        guard startPlaylist() else { return }
        film("161-broken-in-the-middle", 14)
        _ = closeViewer()
    }

    /// SHOT8: the loading light, on Notifications (its title is the widest). The last line
    /// fails on purpose: Xcode keeps the screen recording of failed tests only.
    func test67_loadingShots() {
        guard Self.selected("SHOT8") else { return }
        launch(extra: ["-PerchFixtureDelay", "8"])
        guard tap("chrome.menuToggle", attempts: 1) else { return }
        settle()
        shot("101-menu")
        guard tap("menu.notifications") else { return }
        for i in 0..<5 { shot("102-loading-\(i)"); Thread.sleep(forTimeInterval: 0.35) }
        Thread.sleep(forTimeInterval: 8)
        shot("103-loaded")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        for i in 0..<4 { shot("104-refresh-\(i)"); Thread.sleep(forTimeInterval: 0.35) }
        Thread.sleep(forTimeInterval: 10)
        // Slowly, held past the threshold, then let go: the rim fills and closes.
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)),
                    withVelocity: .slow, thenHoldForDuration: 1)
        Thread.sleep(forTimeInterval: 11)
        // The same by crown, a light turn at a time.
        for i in 0..<4 { rotate(clockwise: false, times: 1, delta: 0.4); shot("105-crown-\(i)") }
        Thread.sleep(forTimeInterval: 3)
        XCTFail("SHOT8 keeps its recording")
    }

    /// SHOT7: every Settings page, the text size at work, and the complications.
    func test60_settingsShots() {
        guard Self.selected("SHOT7") else { return }
        launch()
        guard openSettings() else { return }
        shot("96-settings-0")
        nudge(); shot("96-settings-1")
        nudge(); shot("96-settings-2")
        for page in ["display", "feed", "notifications", "battery", "sound", "account", "debug"] {
            guard slowScrollTap("settings." + page) else { XCTFail("no \(page) row"); continue }
            settle()
            shot("97-\(page)-0")
            // Display starts with a slider, which keeps a drag for itself: start above it.
            if page == "display" { nudge(from: 0.5, to: 0.1) }
            for i in 1...(page == "display" ? 7 : 2) { nudge(); shot("97-\(page)-\(i)") }
            _ = tapSystemBack()
            settle()
        }
        app.terminate()
        // Big bold text, small photos, another colour: straight from the stored settings.
        launch(extra: ["-textScale", "1.4", "-boldText", "YES", "-photoStyle", "small", "-accentChoice", "orange"])
        shot("98-custom-feed-0")
        for i in 1...3 { nudge(); shot("98-custom-feed-\(i)") }
        guard openSettings() else { return }
        guard slowScrollTap("settings.battery") else { XCTFail("no battery row"); return }
        settle()
        shot("98-custom-switches")
        app.terminate()
        launch(extra: ["-accentChoice", "orange"])
        guard tap("chrome.menuToggle", attempts: 1) else { return }
        settle()
        shot("98-orange-menu")
        app.terminate()
        launch(extra: ["-accentChoice", "orange"])
        guard tap("avatar." + FixtureID.photoPost, attempts: 1) else { return }
        _ = probe("profile").waitForExistence(timeout: 10)
        settle()
        shot("98-orange-profile")
        app.terminate()
        launch(extra: ["-PerchScreen", "faces"])
        shot("99-complications")
    }

    private func openSettings() -> Bool {
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no menu button"); return false }
        settle()
        guard slowScrollTap("menu.settings", label: "Settings", fromTop: false) else { XCTFail("no Settings row"); return false }
        settle()
        return true
    }

    /// A finger drag of under half a screen that stops where it is let go.
    private func nudge(from: CGFloat = 0.80, to: CGFloat = 0.38) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: to)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// SHOT6: every screen with buttons of its own, for the look of them.
    func test59_buttonShots() {
        guard Self.selected("SHOT6") else { return }
        launch()
        shot("90-feed")
        for i in 0..<7 { nudge(); shot("92-feed-\(i)") }
        app.terminate()
        launch()
        guard tap("avatar." + FixtureID.photoPost, attempts: 1) else { XCTFail("no avatar"); return }
        _ = probe("profile").waitForExistence(timeout: 10)
        for i in 0..<3 { nudge(); shot("93-profile-\(i)") }
        for (row, label) in [("menu.notifications", "Notifications"), ("menu.search", "Search"), ("menu.saved", "Saved")] {
            app.terminate()
            launch()
            guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no menu button"); return }
            settle()
            guard slowScrollTap(row, label: label, fromTop: false) else { XCTFail("no \(label) row"); continue }
            settle(); settle()
            shot("94-\(label)-0")
            nudge(); shot("94-\(label)-1")
        }
    }

    /// SHOT5: every leading button side by side: feed, menu, accounts popup, pushed
    /// screens, profile popup, a post inside it, and the other feed's title.
    func test56_leadingButtons() {
        guard Self.selected("SHOT5") else { return }
        launch()
        shot("60-for-you")
        app.swipeUp()
        settle()
        shot("61-for-you-scrolled")
        app.swipeDown(); app.swipeDown()
        settle()
        // The feed-name pill: there right after the swipe, gone two seconds later.
        app.swipeLeft()
        for i in 0..<4 { Thread.sleep(forTimeInterval: 0.25); shot("62-following-pill-\(i)") }
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(onScreen("feed.following"), "Following not reached")
        shot("62-following")
        XCTAssertTrue(swipe(to: "feed.forYou", right: true), "For You not reached")
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no menu button"); return }
        settle()
        shot("63-menu")
        if slowScrollTap("menu.account", label: "Accounts", fromTop: false) {
            settle()
            shot("64-accounts")
            XCTAssertTrue(tap("accounts.close", attempts: 1), "the accounts Close was not tappable")
            settle()
            shot("65-menu-after-accounts")
        } else { XCTFail("no account row") }
        guard slowScrollTap("menu.likes", label: "Likes", fromTop: false) else { XCTFail("no Likes row"); return }
        _ = probe("likes").waitForExistence(timeout: 10)
        settle()
        shot("66-likes")
        _ = tapSystemBack()
        settle()
        shot("67-menu-after-back")
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no back on the menu"); return }
        settle()
        guard tap("avatar." + FixtureID.photoPost) else { XCTFail("no avatar"); return }
        _ = probe("profile").waitForExistence(timeout: 10)
        settle()
        shot("68-profile")
        app.swipeUp()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
        settle()
        shot("69-after-close-while-scrolling")
        XCTAssertFalse(probe("profile").exists, "the profile did not close while scrolling")
    }

    /// S31 (owner, 2026-12-20): in an opened post, the author's picture went back to the
    /// feed instead of opening the profile. Taps its top, middle and bottom; reports the
    /// frame, so the row says where the picture is.
    func test57_S31_avatarInOpenedPost() {
        guard Self.selected("S31") else { return }
        for (i, dy) in [0.2, 0.5, 0.8].enumerated() {
            launch()
            guard tap("post.open." + FixtureID.photoPost), probe("post").waitForExistence(timeout: 10) else {
                report("S31", i + 1, "BLOCKED", note: "the post did not open"); app.terminate(); continue
            }
            settle()
            let copies = app.descendants(matching: .any)
                .matching(identifier: "avatar." + FixtureID.photoPost).allElementsBoundByIndex
            guard let avatar = copies.last(where: { $0.exists && $0.frame.width > 0 && app.frame.contains($0.frame) }) else {
                report("S31", i + 1, "BLOCKED", note: "no avatar on the post"); app.terminate(); continue
            }
            let f = avatar.frame
            app.coordinate(withNormalizedOffset: CGVector(dx: f.midX / app.frame.width,
                                                          dy: (f.minY + f.height * dy) / app.frame.height)).tap()
            let opened = probe("profile").waitForExistence(timeout: 5)
            shot("70-avatar-tap-\(i)")
            report("S31", i + 1, opened ? "MOVED" : "STILL",
                   note: "avatar y \(Int(f.minY))-\(Int(f.maxY)), tapped at \(dy): "
                       + (opened ? "profile opened" : (probe("post").exists ? "nothing opened" : "went back to the feed")))
            XCTAssertTrue(opened, "the author's picture did not open the profile")
            app.terminate()
        }
    }

    /// SHOT2: screenshots of a pushed screen's toolbar (the "old glass back shows"
    /// report) and of a profile sheet.
    func test44_navBarShots() {
        guard Self.selected("SHOT2") else { return }
        launch()
        guard tap("post.open." + FixtureID.photoPost) else { XCTFail("no post"); return }
        _ = probe("post").waitForExistence(timeout: 10)
        settle()
        shot("20-post-toolbar")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.11)).tap()
        shot("21-after-back-tap")
        Thread.sleep(forTimeInterval: 0.6)
        shot("22-after-600ms")
        guard tap("avatar." + FixtureID.photoPost) else { XCTFail("no avatar"); return }
        _ = probe("profile").waitForExistence(timeout: 10)
        settle()
        shot("23-profile-sheet")
    }

    /// SHOT3: the pushed-screen header after the navigation bar was hidden (the
    /// owner reports the back + title staying on screen, a big top gap, and the
    /// clock moving to the middle).
    func test47_barShots() {
        guard Self.selected("SHOT3") else { return }
        launch()
        shot("40-feed")
        guard tap("post.open." + FixtureID.photoPost) else { XCTFail("no post"); return }
        _ = probe("post").waitForExistence(timeout: 10)
        settle()
        shot("41-post-top")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 0.8)
        shot("42-post-scrolled")
        app.swipeDown()
        Thread.sleep(forTimeInterval: 0.8)
        shot("43-post-top-again")
        guard tap("avatar." + FixtureID.photoPost) else { XCTFail("no avatar"); return }
        _ = probe("profile").waitForExistence(timeout: 10)
        settle()
        shot("44-profile-sheet")
    }

    /// SHOT4: the stack-level toolbar item in every state (feed / menu / pushed /
    /// after back), after moving it out of the per-screen toolbars.
    func test49_barShots2() {
        guard Self.selected("SHOT4") else { return }
        launch()
        shot("50-feed")
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no leading item on the feed"); return }
        settle()
        shot("51-menu")
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no leading item on the menu"); return }
        settle()
        shot("52-feed-again")
        guard tap("post.open." + FixtureID.photoPost) else { XCTFail("no post"); return }
        _ = probe("post").waitForExistence(timeout: 10)
        settle()
        shot("53-post")
        guard tap("chrome.menuToggle", attempts: 1) else { XCTFail("no leading item on the post"); return }
        Thread.sleep(forTimeInterval: 0.7)
        shot("54-after-back")
    }

    // MARK: The runner

    private enum StepResult {
        /// On the target screen; the associated string goes in the row's note.
        case ready(String)
        /// The scenario could not get where it needs to be; the string says why.
        case blocked(String)
    }

    /// Three cold launches of one scenario. Each attempt: launch, run the steps,
    /// settle once, read the probe, turn the crown with no touch in between, settle,
    /// read again, report and assert.
    private func scenario(_ id: String, extra: [String] = [], probe name: String, first: String? = nil,
                          steps: @escaping () -> StepResult) {
        guard Self.selected(id) else { return }
        for iteration in 1...Self.iterations {
            launch(first: first, extra: extra)
            switch steps() {
            case .blocked(let why):
                report(id, iteration, "BLOCKED", note: why)
            case .ready(let note):
                settle()
                guard let before = read(name) else {
                    report(id, iteration, "NOPROBE", note: "probe.\(name) is missing or unreadable")
                    XCTFail("\(id) iteration \(iteration): probe.\(name) is missing or unreadable")
                    app.terminate()
                    continue
                }
                rotate()
                settle()
                var after = read(name)
                // A list already at its end cannot move further down: turn the other
                // way (still no touch) before calling it STILL.
                if let a = after, abs(a.y - before.y) < Self.passMark {
                    rotate(clockwise: false)
                    settle()
                    after = read(name)
                }
                guard let after else {
                    report(id, iteration, "NOPROBE", reading: before,
                           note: "probe.\(name) became unreadable after the crown")
                    XCTFail("\(id) iteration \(iteration): probe.\(name) became unreadable after the crown")
                    app.terminate()
                    continue
                }
                let dy = after.y - before.y
                let verdict = abs(dy) >= Self.passMark ? "MOVED" : "STILL"
                report(id, iteration, verdict, dy: dy, y0: before.y, y1: after.y,
                       reading: before, note: note)
                XCTAssertGreaterThanOrEqual(abs(dy), Self.passMark,
                                            "\(id) iteration \(iteration): the crown did not scroll probe.\(name) (\(note))")
            }
            app.terminate()
        }
    }

    // MARK: Launch

    /// The status pill: "Refreshing", then what the refresh brought.
    private var pillVisible: Bool {
        app.descendants(matching: .any).matching(identifier: "status.pill").firstMatch.exists
    }

    private func launch(first: String? = nil, extra: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = ["-PerchFixtures", "YES", "-homeKind", "forYou",
                               "-crownVariant", Self.variant,
                               // One crown turn takes about 6 s here, two have to add up.
                               "-PerchCrownIdle", "8"]
        if let first { app.launchArguments += ["-PerchFixtureFirst", first] }
        app.launchArguments += extra
        let launchedAt = Date()
        app.launch()
        self.app = app
        waitForIntro(launchedAt, first: first)
    }

    /// `LaunchIntroView` ends as soon as the feed has content and at 3 s at the very
    /// latest. The "Perch" label is an accessibility element in every case; the
    /// worst-case cover below is the belt for the case where SwiftUI does not expose
    /// the overlay at all (then nothing could be waited for). Last, wait for the
    /// first fixture post: the probe alone would happily measure a skeleton list.
    private func waitForIntro(_ launchedAt: Date, first: String? = nil) {
        let deadline = Date().addingTimeInterval(15)
        while introVisible() && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
        }
        let elapsed = Date().timeIntervalSince(launchedAt)
        let cover: TimeInterval = 3.6      // the intro's own maximum is 3 s
        if elapsed < cover { Thread.sleep(forTimeInterval: cover - elapsed) }
        _ = element("post.open." + (first ?? FixtureID.photoPost)).waitForExistence(timeout: 20)
    }

    private func introVisible() -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Perch"))
            .count > 0
    }

    // MARK: Elements

    /// Type-agnostic lookup: a probe is a `Text`, a row can be a button or a link,
    /// and XCUITest's element type for SwiftUI containers is not contract.
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func elementExists(_ identifier: String, timeout: TimeInterval = 10) -> Bool {
        element(identifier).waitForExistence(timeout: timeout)
    }

    /// Both feed pages render the same fixture posts and both stay alive in the pager,
    /// so their identifiers repeat (a LazyVStack also only realizes what is near the
    /// screen). Prefer the copy on the page that is on screen: the three pages sit side
    /// by side, so mid-x decides.
    private func onScreenCopy(_ identifier: String) -> XCUIElement? {
        let screen = app.frame
        var fallback: XCUIElement?
        for candidate in app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex {
            guard candidate.exists else { continue }
            if fallback == nil { fallback = candidate }
            let midX = candidate.frame.midX
            if midX >= screen.minX && midX < screen.maxX { return candidate }
        }
        return fallback
    }

    private func probe(_ name: String) -> XCUIElement {
        element("probe." + name)
    }

    private func probeExists(_ name: String) -> Bool {
        probe(name).waitForExistence(timeout: 20)
    }

    /// The pager slides its three pages sideways in one HStack: the page on screen is
    /// the only one whose probe sits inside the display. Existence proves nothing
    /// (all three pages are alive), so every scenario checks this before measuring.
    private func onScreen(_ name: String) -> Bool {
        // The system pager drops off-screen pages from the tree: reading the frame of
        // an element that does not exist fails the test instead of returning false.
        guard probe(name).exists else { return false }
        let frame = probe(name).frame
        let screen = app.frame
        guard frame.width > 0, screen.width > 0 else { return false }
        return frame.midX >= screen.minX && frame.midX < screen.maxX
            && frame.midY >= screen.minY && frame.midY < screen.maxY
    }

    /// Where the three pages are, for the notes column.
    private func pagerNote() -> String {
        ["menu", "feed.forYou", "feed.following"]
            .map { probe($0).exists ? "\($0)@\(Int(probe($0).frame.minX))" : "\($0)@gone" }
            .joined(separator: " ")
    }

    /// Taps a control, scrolling the list below it into reach first when it is off
    /// screen or not realized yet (a touch *before* the scenario's last navigation
    /// step is fine).
    @discardableResult
    private func tap(_ identifier: String, attempts: Int = 8) -> Bool {
        for _ in 0..<attempts {
            if let target = onScreenCopy(identifier), target.isHittable {
                target.tap()
                return true
            }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.4)
        }
        if let target = onScreenCopy(identifier), target.isHittable {
            target.tap()
            return true
        }
        return false
    }

    // MARK: Navigation

    private func settle() {
        Thread.sleep(forTimeInterval: Self.settle)
    }

    /// One page swipe plus the settle, then proof from the probes.
    private func swipe(to page: String, right: Bool) -> Bool {
        for _ in 0..<2 {
            if right { app.swipeRight() } else { app.swipeLeft() }
            settle()
            if onScreen(page) { return true }
        }
        return false
    }

    /// Menu -> a pushed list. Leaves the pushed screen on top.
    ///
    /// The menu's `List` rows did not expose their identifiers to XCUITest (baseline
    /// run: every push BLOCKED), so fall back to the row's visible label.
    private func pushFromMenu(_ row: String, probe name: String) -> Bool {
        guard tap("chrome.menuToggle") else { return false }
        settle()
        guard onScreen("menu") else { return false }
        let label = Self.menuLabels[row] ?? row
        guard slowScrollTap(row, label: label, fromTop: false) || slowScrollTap(row, label: label) else {
            print("CROWNDEBUG menu row \(row) / '\(label)' not found; buttons: " +
                  app.buttons.allElementsBoundByIndex.prefix(30)
                    .map { "\($0.identifier)|\($0.label)" }.joined(separator: ", "))
            return false
        }
        return probe(name).waitForExistence(timeout: 10)
    }

    private static let menuLabels = [
        "menu.likes": "Likes",
        "menu.notifications": "Notifications",
        "menu.bookmarks": "Bookmarks",
        "menu.saved": "Saved",
        "menu.playlist": "Playlist",
        "menu.search": "Search",
    ]

    /// Finds a row by slow half-screen drags from the top: a flick skips rows, and a
    /// short list never shows the skipped ones again.
    private func slowScrollTap(_ identifier: String, label: String? = nil, fromTop: Bool = true) -> Bool {
        if fromTop { app.swipeDown(); app.swipeDown(); settle() }
        let query = NSPredicate(format: "identifier == %@ OR label == %@", identifier, label ?? identifier)
        for _ in 0..<32 {
            let screen = app.frame
            for c in app.descendants(matching: .any).matching(query).allElementsBoundByIndex where c.exists {
                let f = c.frame
                guard f.width > 0, f.midX > screen.minX, f.midX < screen.maxX,
                      f.midY > screen.minY + screen.height * 0.22, f.midY < screen.maxY - screen.height * 0.10
                else { continue }
                c.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                return true
            }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return false
    }

    /// Taps the first on-screen, hittable element whose label is (or starts with) `label`.
    private func tapLabel(_ label: String, attempts: Int = 6) -> Bool {
        let predicate = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ",")
        // First as the list is, then towards the top (the identifier lookup before this
        // may have scrolled the menu down past the row), then towards the bottom.
        for attempt in 0..<attempts {
            if attempt > 0 {
                if attempt <= 2 { app.swipeDown() } else { app.swipeUp() }
                Thread.sleep(forTimeInterval: 0.4)
            }
            let screen = app.frame
            for candidate in app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex
            where candidate.exists && candidate.isHittable {
                let mid = CGPoint(x: candidate.frame.midX, y: candidate.frame.midY)
                guard screen.contains(mid) else { continue }
                candidate.tap()
                return true
            }
        }
        return false
    }

    /// The pushed screen's back control is watchOS' own chevron, so its identifier is
    /// not ours to set. Try the label, then any navigation-bar button in the left half
    /// (the post page's Save button is on the right), then the corner where watchOS
    /// draws it. The caller always verifies that the screen actually popped.
    private func tapSystemBack() -> String {
        // The pushed screens draw their own back control now (the system bar is hidden).
        let custom = element("chrome.back")
        if custom.exists, custom.isHittable {
            custom.tap()
            return "chrome.back"
        }
        let named = app.navigationBars.buttons["Back"]
        if named.exists && named.isHittable {
            named.tap()
            return "navigation bar 'Back'"
        }
        let loose = app.buttons["Back"]
        if loose.exists && loose.isHittable {
            loose.tap()
            return "button 'Back'"
        }
        let bar = app.navigationBars.firstMatch
        if bar.exists {
            let leftHalf = app.frame.minX + app.frame.width * 0.4
            for button in bar.buttons.allElementsBoundByIndex
            where button.exists && button.frame.midX < leftHalf {
                button.tap()
                return "navigation bar button '\(button.label)'"
            }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.12)).tap()
        return "coordinate (0.10, 0.12)"
    }

    // MARK: Media viewer

    private func openViewer(tile: String) -> Bool {
        let direct = element(tile)
        if direct.waitForExistence(timeout: 5), direct.frame.width > 0 {
            direct.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            guard tap(tile) else { return false }
        }
        return element("media.viewer").waitForExistence(timeout: 10)
    }

    /// Closes the viewer and says how: `swipe` (drag down, the viewer's own way out)
    /// or `X` (watchOS' cover button, only when `preferX` or the swipe did nothing).
    /// `nil` = it would not close.
    private func closeViewer(preferX: Bool = false) -> String? {
        let viewer = element("media.viewer")
        for attempt in 0..<4 {
            guard viewer.exists else { return attempt == 0 ? "already closed" : "swipe" }
            if preferX || attempt >= 2, let system = systemCoverClose() {
                system.tap()
                Thread.sleep(forTimeInterval: 0.8)
                if !viewer.exists { return "X" }
                continue
            }
            swipeDownViewer()
            Thread.sleep(forTimeInterval: 0.8)
            if !viewer.exists { return "swipe" }
        }
        return viewer.exists ? nil : "swipe"
    }

    /// A downward drag over the middle of the media (more than the viewer's 60 pt).
    private func swipeDownViewer() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// "X visible" / "X hidden": whether watchOS draws its close button on the cover.
    private func coverXNote() -> String {
        systemCoverClose() == nil ? "X hidden" : "X visible"
    }

    /// Taps the first on-screen, hittable copy of `identifier` (a pushed screen can
    /// leave the feed's copy of the same post in the tree underneath).
    private func crownIntoView(_ identifier: String) {
        for _ in 0..<10 {
            let target = element(identifier)
            let screen = app.frame
            if target.exists, target.frame.height > 0, target.frame.midY > screen.height * 0.3,
               target.frame.midY < screen.height * 0.9 { return }
            rotate(clockwise: !(target.exists && target.frame.midY <= screen.height * 0.3), times: 1, delta: 0.1)
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    private func tapHittable(_ identifier: String, attempts: Int = 6) -> Bool {
        for _ in 0..<attempts {
            let screen = app.frame
            for candidate in app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
            where candidate.exists && candidate.isHittable {
                let mid = CGPoint(x: candidate.frame.midX, y: candidate.frame.midY)
                guard screen.contains(mid) else { continue }
                candidate.tap()
                return true
            }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.4)
        }
        return false
    }

    /// The close (X) button watchOS draws on a `fullScreenCover`, if any.
    private func systemCoverClose() -> XCUIElement? {
        for label in ["Close", "Dismiss", "Cancel"] {
            for b in app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            where b.exists && b.isHittable {
                return b
            }
        }
        return nil
    }

    // MARK: Crown

    /// Turns the crown with no touch in between: watchOS hands the crown to a scroll
    /// view on a finger touch, so the last thing before this must be navigation.
    private func rotate(clockwise: Bool = true, times: Int = CrownRoutingTests.rotations,
                        delta: CGFloat = CrownRoutingTests.rotationDelta) {
        for _ in 0..<times {
            XCUIDevice.shared.rotateDigitalCrown(delta: clockwise ? delta : -delta)
        }
    }

    // MARK: Reading and reporting

    /// `y=-3.0 h=980 v=248 os=12.0 mx=4.0` from the probe.
    private struct Reading {
        var y = 0.0
        var h = 0.0
        var v = 0.0
        /// Positive overscroll travel accumulated since launch (crown refresh input).
        var os = 0.0
        var mx = 0.0
        /// The deepest the band went below the top (a bounce, or a real scroll down).
        var mn = 0.0
        /// The part of `os` that started from the top, and how often it unwound.
        var fr = 0.0
        var dip = 0.0
        /// The whole value, including the app's own trace (`t=`).
        var raw = ""

        init?(_ raw: String) {
            self.raw = raw
            var sawY = false
            for field in raw.split(separator: " ") {
                let parts = field.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, let value = Double(parts[1]) else { continue }
                switch parts[0] {
                case "y": y = value; sawY = true
                case "h": h = value
                case "v": v = value
                case "os": os = value
                case "mx": mx = value
                case "mn": mn = value
                case "fr": fr = value
                case "dip": dip = value
                default: break
                }
            }
            guard sawY else { return nil }
        }
    }

    private func read(_ name: String) -> Reading? {
        let target = probe(name)
        guard target.exists, let raw = target.value as? String else { return nil }
        return Reading(raw)
    }

    /// One machine-readable line per attempt; the CI step greps these to build the
    /// k/3 table. Keep the shape: `CROWN <id> <i>/<n> <VERDICT> dy=… y0=… y1=… h=… v=… note=…`.
    private func report(_ id: String, _ iteration: Int, _ verdict: String,
                        dy: Double? = nil, y0: Double? = nil, y1: Double? = nil,
                        reading: Reading? = nil, note: String) {
        var line = "CROWN \(id) \(iteration)/\(Self.iterations) \(verdict)"
        if let dy { line += String(format: " dy=%.1f", dy) }
        if let y0 { line += String(format: " y0=%.1f", y0) }
        if let y1 { line += String(format: " y1=%.1f", y1) }
        if let reading { line += String(format: " h=%.0f v=%.0f", reading.h, reading.v) }
        line += " var=" + Self.variant
        line += " note=" + note
        print(line)
    }
}
