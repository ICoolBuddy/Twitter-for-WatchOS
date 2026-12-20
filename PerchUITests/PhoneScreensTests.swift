import XCTest

/// Walks every iPhone screen in light, dark and the two largest accessibility text
/// sizes, keeps a screenshot of each state and runs the accessibility audit on it.
/// One screen is one test, so a missing element fails only that screen.
final class PhoneScreensTests: PhoneUITestCase {
    @MainActor
    func testWelcome() {
        checkAllAppearances(prefix: "00-welcome", fixtures: false, loggedOut: true) { app, label in
            let login = button(app, any: ["Log in with X"])
            XCTAssertTrue(login.waitForExistence(timeout: 12), "\(label): Welcome has no 'Log in with X'")
        }
    }

    @MainActor
    func testLoginSheet() {
        checkAllAppearances(prefix: "01-login-sheet", fixtures: false, loggedOut: true, open: "login") { app, label in
            XCTAssertTrue(button(app, any: ["Cancel"]).waitForExistence(timeout: 15),
                          "\(label): login sheet has no Cancel button")
            XCTAssertTrue(waitForAnyText(app, ["Log in to X"], timeout: 10),
                          "\(label): login sheet has no title")
        }
    }

    @MainActor
    func testHome() {
        checkAllAppearances(prefix: "10-home") { app, label in
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "\(label): no tab bar")
            XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18),
                          "\(label): Home did not show the fixture feed")
        }
    }

    @MainActor
    func testPost() {
        checkAllAppearances(prefix: "11-post", open: "post") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Morning light through the studio window"], timeout: 18),
                          "\(label): post did not show the focal text")
            if !label.hasSuffix("-axl") && !label.hasSuffix("-axxl") {
                XCTAssertTrue(button(app, any: ["Post your reply"]).waitForExistence(timeout: 10),
                              "\(label): post has no 'Post your reply' button")
            }
        }
    }

    @MainActor
    func testProfile() {
        checkAllAppearances(prefix: "12-profile", open: "profile") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Mira Solano"], timeout: 18),
                          "\(label): profile did not show the user")
            XCTAssertTrue(button(app, any: ["Follow"]).waitForExistence(timeout: 10),
                          "\(label): profile has no Follow button")
        }
    }

    @MainActor
    func testBookmarks() {
        checkAllAppearances(prefix: "13-bookmarks", open: "bookmarks") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Bookmarks"], timeout: 15),
                          "\(label): no Bookmarks title")
            XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 15),
                          "\(label): bookmark list has no fixture post")
        }
    }

    @MainActor
    func testLikes() {
        checkAllAppearances(prefix: "14-likes", open: "likes") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Likes"], timeout: 15),
                          "\(label): no Likes title")
            XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 15),
                          "\(label): likes list has no fixture post")
        }
    }

    @MainActor
    func testNotifications() {
        checkAllAppearances(prefix: "20-notifications", open: "notifications") { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Mira Solano liked your post"], timeout: 18),
                          "\(label): notifications did not load the fixture rows")
            XCTAssertTrue(element(app, any: ["Mentions"]).waitForExistence(timeout: 8),
                          "\(label): notifications has no Mentions segment")
        }
    }

    @MainActor
    func testWatch() {
        checkAllAppearances(prefix: "21-watch", open: "watch", watchLink: "noWatch") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["No Watch yet"], timeout: 15),
                          "\(label): Watch screen did not show the noWatch link state")
        }
    }

    @MainActor
    func testYou() {
        checkAllAppearances(prefix: "22-you", open: "you") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Ada Example"], timeout: 15),
                          "\(label): You did not show the viewer")
        }
    }

    @MainActor
    func testAccounts() {
        checkAllAppearances(prefix: "23-accounts", open: "accounts") { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Ada Example", "@ada_example"], timeout: 15),
                          "\(label): Accounts did not show the active account")
            if !label.hasSuffix("-axl") && !label.hasSuffix("-axxl") {
                XCTAssertTrue(waitForAnyLabel(app, ["Add account"], timeout: 8),
                              "\(label): Accounts has no Add account row")
            }
        }
    }

    @MainActor
    func testSettings() {
        checkAllAppearances(prefix: "24-settings", open: "settings") { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Refresh when opening", "Clear image cache"], timeout: 15),
                          "\(label): Settings rows missing")
        }
    }

    @MainActor
    func testDiagnostics() {
        checkAllAppearances(prefix: "25-diagnostics", open: "diagnostics") { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Refresh endpoints", "Query IDs updated", "Signing key"], timeout: 15),
                          "\(label): Diagnostics content missing")
        }
    }

    @MainActor
    func testSearch() {
        checkAllAppearances(prefix: "26-search", open: "search") { app, label in
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 15),
                          "\(label): Search has no search field")
            XCTAssertTrue(waitForAnyLabel(app, ["Search X"], timeout: 8),
                          "\(label): Search empty state missing")
        }
    }

    @MainActor
    func testCompose() {
        checkAllAppearances(prefix: "30-compose", open: "compose") { app, label in
            XCTAssertNotNil(waitForKeyboardInput(app), "\(label): compose has no text input")
            XCTAssertTrue(button(app, any: ["Cancel"]).waitForExistence(timeout: 8),
                          "\(label): compose has no Cancel button")
        }
    }

    @MainActor
    func testComposeReply() {
        checkAllAppearances(prefix: "31-compose-reply", open: "composeReply") { app, label in
            XCTAssertNotNil(waitForKeyboardInput(app), "\(label): reply compose has no text input")
            XCTAssertTrue(waitForAnyLabel(app, ["Mira Solano", "Morning light", "Replying to"], timeout: 10),
                          "\(label): reply compose does not show the post being answered")
            XCTAssertTrue(button(app, any: ["Cancel"]).waitForExistence(timeout: 8),
                          "\(label): reply compose has no Cancel button")
        }
    }

    @MainActor
    func testGallery() {
        checkAllAppearances(prefix: "35-gallery", open: "gallery") { app, label in
            XCTAssertTrue(button(app, any: ["Close"]).waitForExistence(timeout: 15),
                          "\(label): gallery did not open (no Close button)")
        }
    }
}
