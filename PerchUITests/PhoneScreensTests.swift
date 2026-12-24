import XCTest

/// Every iPhone screen in light, dark and two accessibility text sizes: a screenshot of
/// each and Xcode's accessibility audit.
final class PhoneScreensTests: PhoneUITestCase {
    @MainActor
    func testWelcome() {
        checkAllAppearances(prefix: "00-welcome", fixtures: false, loggedOut: true) { app, label in
            XCTAssertTrue(button(app, any: ["Log in with X"]).waitForExistence(timeout: 12), "\(label): no login button")
        }
    }

    @MainActor
    func testAccounts() {
        checkAllAppearances(prefix: "10-accounts", watchLink: "upToDate") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Your Watch is ready"], timeout: 15), "\(label): no status")
            XCTAssertTrue(waitForAnyLabel(app, ["Ada Example"], timeout: 8), "\(label): no account")
            XCTAssertFalse(app.tabBars.firstMatch.exists, "\(label): the feeds' tab bar is back")
        }
    }

    /// `SavedFixtures`: the files are made up, a simulator receives none from a Watch.
    @MainActor
    func testSavedPage() {
        // An emoji in a post's text sets this off: it is gone without the emoji, and pictures of
        // the whole page at the largest size show every line (2026-12-24, run 51530160282).
        let emoji = "Text of this element may be clipped at larger Dynamic Type sizes."
        checkAllAppearances(prefix: "15-saved", open: "saved", watchLink: "upToDate", falseAlarms: [emoji]) { app, label in
            XCTAssertTrue(waitForAnyText(app, ["still coming from your Watch"], timeout: 15), "\(label): page missing")
            XCTAssertTrue(waitForAnyText(app, ["first tomatoes"], timeout: 5), "\(label): no post")
        }
    }

    @MainActor
    func testSavedPageActions() {
        let app = launch(open: "saved", watchLink: "upToDate")
        let photo = button(app, any: ["Cherry tomatoes ripening on a sunny balcony"])
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "no photo")
        photo.tap()
        // The system's viewer hides its buttons by itself after a few seconds, so a missing X
        // does not mean it closed. Wait for that, bring them back with a tap, then touch the
        // place of X: looking for the element first can take longer than it stays.
        let viewer = app.descendants(matching: .any)["QLPreviewControllerView"]
        XCTAssertTrue(viewer.waitForExistence(timeout: 10), "the photo did not open")
        let close = button(app, any: ["Done", "Close"])
        XCTAssertTrue(close.waitForNonExistence(timeout: 20), "the viewer kept its buttons")
        shot("16-saved-photo", settle: 0.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the viewer's buttons did not come back")
        let width = app.frame.width
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width - 38, dy: 84)).tap()
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 6), "the photo viewer did not close")
        let more = button(app, any: ["More"])
        XCTAssertTrue(more.waitForExistence(timeout: 8), "no menu")
        more.tap()
        XCTAssertTrue(button(app, any: ["Open on X"]).waitForExistence(timeout: 5), "menu did not open")
        shot("16-saved-menu", settle: 0.8)
        button(app, any: ["Remove"]).tap()
        XCTAssertTrue(waitForAnyText(app, ["Remove this post from your iPhone?"], timeout: 5), "removed without asking")
        shot("16-saved-remove", settle: 0.8)
        button(app, any: ["Remove"]).tap()
        XCTAssertTrue(textContaining(app, ["first tomatoes"]).waitForNonExistence(timeout: 5), "still listed")
    }

    @MainActor
    func testSavedPageEmpty() {
        let app = launch(open: "saved", watchLink: "upToDate", extra: ["-PerchSavedEmpty", "YES"])
        XCTAssertTrue(waitForAnyText(app, ["Nothing here yet"], timeout: 15), "page missing")
        shot("17-saved-empty")
    }

    @MainActor
    func testFacePage() {
        checkAllAppearances(prefix: "11-face", open: "face", watchLink: "upToDate") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Hold your watch face"], timeout: 15), "\(label): page missing")
        }
    }

    @MainActor
    func testPrivacyPage() {
        checkAllAppearances(prefix: "12-privacy", open: "privacy", watchLink: "upToDate") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Keychain"], timeout: 15), "\(label): page missing")
            XCTAssertTrue(waitForAnyText(app, ["not made by X"], timeout: 5), "\(label): not said to be independent")
        }
    }

    @MainActor
    func testHelpPage() {
        checkAllAppearances(prefix: "13-help", open: "help", watchLink: "upToDate") { app, label in
            XCTAssertTrue(button(app, any: ["Log out everywhere"]).waitForExistence(timeout: 15), "\(label): page missing")
        }
    }

    @MainActor
    func testDebugPage() {
        checkAllAppearances(prefix: "14-debug", open: "debug", watchLink: "upToDate") { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Refresh endpoints"], timeout: 15), "\(label): page missing")
        }
    }
}
