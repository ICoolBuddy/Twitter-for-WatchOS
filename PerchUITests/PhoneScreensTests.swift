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
