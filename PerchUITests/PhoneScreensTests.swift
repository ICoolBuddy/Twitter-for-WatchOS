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

    /// DIAGNOSTIC: do these variants pass the audit?
    @MainActor
    func testDiagAudit() {
        let largest = "UICTContentSizeCategoryAccessibilityXXXL"
        for (off, size) in [("combine", nil), ("nofix", nil), ("nolabel", nil), ("combine,nofix", nil),
                            ("combine,nofix,nolabel", nil), ("combine", largest), ("combine,nofix", largest)] as [(String, String?)] {
            let app = launch(open: "saved", textSize: size, watchLink: "upToDate", extra: ["-PerchSavedOff", off])
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            let name = "\(off)\(size == nil ? "" : " largest")"
            shot("diag2-\(name.replacingOccurrences(of: ",", with: "+"))", settle: 0.2)
            do {
                try app.performAccessibilityAudit(for: [.hitRegion, .textClipped]) { issue in
                    print("DIAG off=\(name) | \(issue.compactDescription) | \(issue.detailedDescription)")
                    return true
                }
                print("DIAG off=\(name) | audit finished")
            } catch { print("DIAG off=\(name) | audit error \(error.localizedDescription)") }
            app.terminate()
        }
    }

    /// DIAGNOSTIC: does the viewer close when X is tapped at once, and when the photo has loaded?
    @MainActor
    func testDiagMore() {
        for wait in [0.0, 12.0, 12.0] {
            let app = launch(open: "saved", watchLink: "upToDate")
            let photo = button(app, any: ["Cherry tomatoes ripening on a sunny balcony"])
            XCTAssertTrue(photo.waitForExistence(timeout: 15), "no photo")
            photo.tap()
            let close = button(app, any: ["Done", "Close"])
            XCTAssertTrue(close.waitForExistence(timeout: 10), "the photo did not open")
            RunLoop.current.run(until: Date().addingTimeInterval(wait))
            print("DIAG CLOSE wait \(wait) | X \(close.frame) hittable \(close.isHittable)")
            shot("diag2-viewer-wait-\(Int(wait))", settle: 0)
            close.tap()
            let viewer = app.descendants(matching: .any)["QLPreviewControllerView"]
            print("DIAG CLOSE wait \(wait) | viewer gone \(viewer.waitForNonExistence(timeout: 6)) | page hittable \(photo.isHittable)")
            shot("diag2-after-close-wait-\(Int(wait))", settle: 0)
            if viewer.exists {
                // Bring the buttons back, then X once more.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                print("DIAG CLOSE wait \(wait) | buttons back \(close.waitForExistence(timeout: 5))")
                if close.exists { close.tap() }
                print("DIAG CLOSE wait \(wait) | second X: viewer gone \(viewer.waitForNonExistence(timeout: 6)) | page hittable \(photo.isHittable)")
            }
            app.terminate()
        }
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
