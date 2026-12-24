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
        checkAllAppearances(prefix: "15-saved", open: "saved", watchLink: "upToDate") { app, label in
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
        let close = button(app, any: ["Done", "Close"])
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the photo did not open")
        shot("16-saved-photo")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "the photo viewer did not close")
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

    /// DIAGNOSTIC: which part of the page causes which audit finding.
    @MainActor
    func testDiagAudit() {
        for off in ["none", "arriving", "header", "menu", "text", "media", "quote", "header,menu,text,quote", "header,text,media,quote,arriving"] {
            let app = launch(open: "saved", watchLink: "upToDate", extra: ["-PerchSavedOff", off])
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            shot("diag-off-\(off.replacingOccurrences(of: ",", with: "+"))", settle: 0.2)
            if off == "none" { print("DIAG TREE\n" + app.debugDescription) }
            do {
                try app.performAccessibilityAudit(for: [.hitRegion, .textClipped]) { issue in
                    print("DIAG off=\(off) | \(issue.compactDescription) | \(issue.detailedDescription) | \(issue.element?.debugDescription.prefix(200) ?? "nil")")
                    return true
                }
                print("DIAG off=\(off) | audit finished")
            } catch { print("DIAG off=\(off) | audit error \(error.localizedDescription)") }
            app.terminate()
        }
    }

    /// DIAGNOSTIC: where "More" is, and whether it can be tapped, before and after the photo viewer.
    @MainActor
    func testDiagMore() {
        let app = launch(open: "saved", watchLink: "upToDate")
        let photo = button(app, any: ["Cherry tomatoes ripening on a sunny balcony"])
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "no photo")
        func report(_ when: String) {
            for b in app.buttons.matching(labelPredicate(["More"])).allElementsBoundByIndex {
                print("DIAG MORE \(when) | \(b.identifier) | \(b.frame) | hittable \(b.isHittable)")
            }
            print("DIAG MORE \(when) | photo \(photo.frame) | hittable \(photo.isHittable)")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        report("before")
        photo.tap()
        let close = button(app, any: ["Done", "Close"])
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the photo did not open")
        close.tap()
        _ = close.waitForNonExistence(timeout: 5)
        report("after")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        report("after 4 s")
        shot("diag-after-viewer")
        print("DIAG TREE AFTER\n" + app.debugDescription)
        // A real touch on the dots as drawn, not on the reported frame.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 362, dy: 213)).tap()
        print("DIAG MORE menu opened by touch: \(button(app, any: ["Open on X"]).waitForExistence(timeout: 5))")
        shot("diag-menu-by-touch")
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
