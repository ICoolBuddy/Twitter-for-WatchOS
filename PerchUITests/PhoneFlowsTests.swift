import XCTest

/// Navigation, back, tab re-tap, compose drafts, gallery and the Welcome details.
final class PhoneFlowsTests: PhoneUITestCase {
    // MARK: Tab walk (light and dark)

    @MainActor
    func testTabWalkLight() { tabWalk(dark: false) }

    @MainActor
    func testTabWalkDark() { tabWalk(dark: true) }

    @MainActor
    private func tabWalk(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "\(mode): no tab bar")

        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18), "\(mode): Home empty")
        shot("70-tabs-home-\(mode)", settle: 1.0)

        XCTAssertTrue(tapTab(app, "Notifications"), "\(mode): no Notifications tab")
        XCTAssertTrue(waitForAnyLabel(app, ["Mira Solano liked your post"], timeout: 18),
                      "\(mode): Notifications empty")
        shot("71-tabs-notifications-\(mode)", settle: 1.0)

        XCTAssertTrue(tapTab(app, "Watch"), "\(mode): no Watch tab")
        XCTAssertTrue(waitForAnyText(app, [
            "No Apple Watch on this device", "No Watch yet", "Perch isn't on your Watch",
            "Waiting for your Watch", "Your Watch is up to date",
        ], timeout: 15), "\(mode): Watch hero missing")
        shot("72-tabs-watch-\(mode)", settle: 1.0)

        XCTAssertTrue(tapTab(app, "You"), "\(mode): no You tab")
        XCTAssertTrue(waitForAnyText(app, ["Ada Example"], timeout: 15), "\(mode): You empty")
        shot("73-tabs-you-\(mode)", settle: 1.0)

        XCTAssertTrue(tapTab(app, "Search"), "\(mode): no Search tab")
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 12),
                      "\(mode): Search has no field")
        shot("74-tabs-search-\(mode)", settle: 1.0)

        XCTAssertTrue(tapTab(app, "Home"), "\(mode): could not return to Home")
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 15),
                      "\(mode): Home not restored")
        app.terminate()
    }

    // MARK: Back and tab re-tap

    @MainActor
    func testBackReturnsHome() {
        let app = launch()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18))

        let postText = textContaining(app, ["Tiny garden update"])
        XCTAssertTrue(postText.waitForExistence(timeout: 5), "first post not found")
        postText.tap()
        XCTAssertTrue(waitForAnyText(app, ["Post your reply"], timeout: 12),
                      "tapping the post did not open it")
        shot("50-post-open-light", settle: 1.0)

        let back = backButton(app)
        XCTAssertTrue(back.waitForExistence(timeout: 6), "Post has no back button")
        back.tap()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 12),
                      "back from Post did not return to Home")
        shot("50-back-home-light", settle: 1.0)

        // Back from a profile opened from a post's avatar.
        let profile = button(app, any: ["Ada Example's profile"])
        XCTAssertTrue(profile.waitForExistence(timeout: 8), "no profile button on the first post")
        profile.tap()
        XCTAssertTrue(waitForAnyText(app, ["@ada_example"], timeout: 12),
                      "avatar did not open the profile")
        let backProfile = backButton(app)
        XCTAssertTrue(backProfile.waitForExistence(timeout: 6), "Profile has no back button")
        backProfile.tap()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 12),
                      "back from Profile did not return to Home")
        app.terminate()
    }

    @MainActor
    func testTabReTapPopsToRootAndScrollsToTop() {
        let app = launch()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18))

        let postText = textContaining(app, ["Tiny garden update"])
        XCTAssertTrue(postText.waitForExistence(timeout: 5), "first post not found")
        postText.tap()
        XCTAssertTrue(waitForAnyText(app, ["Post your reply"], timeout: 12),
                      "tapping the post did not open it")

        // Re-tapping the selected tab returns to that tab's root.
        XCTAssertTrue(tapTab(app, "Home"), "Home tab not found")
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 12),
                      "re-tapping Home did not pop to the root")

        // Reveal the toolbar/tab bar again and scroll far down, then re-tap Home: back to the top.
        app.swipeUp()
        app.swipeUp()
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        // iOS 26 minimizes the tab bar on scroll down; bring it back before tapping.
        if !tabButton(app, "Home").isHittable {
            app.swipeDown()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(tapTab(app, "Home"), "Home tab not found while at the root")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        let first = textContaining(app, ["Tiny garden update"])
        if !first.isHittable {
            // The first tap only unfolded the minimized bar.
            XCTAssertTrue(tapTab(app, "Home"), "Home tab not found after unfolding the bar")
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        XCTAssertTrue(first.waitForExistence(timeout: 6), "first post missing after re-tap")
        XCTAssertTrue(first.isHittable, "re-tapping Home did not scroll back to the top")
        shot("51-tab-retap-light", settle: 1.0)
        app.terminate()
    }

    // MARK: Compose

    @MainActor
    func testComposeCancelKeepsDraft() {
        let draft = "Draft check \(UUID().uuidString.prefix(6))"
        let app = launch(open: "compose")
        guard let input = waitForKeyboardInput(app) else {
            XCTFail("compose has no text input")
            app.terminate()
            return
        }
        type(draft, into: input)
        let cancel = button(app, any: ["Cancel"])
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "compose has no Cancel")
        cancel.tap()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 15),
                      "cancelling compose did not return to Home")
        app.terminate()

        // Relaunch: the draft survived because only a confirmed post clears it.
        let reopened = launch(open: "compose")
        guard let input2 = waitForKeyboardInput(reopened) else {
            XCTFail("compose has no text input after relaunch")
            reopened.terminate()
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let value = (input2.value as? String) ?? ""
        XCTAssertTrue(value.contains(draft), "draft was lost after Cancel; value was '\(value)'")
        shot("53-compose-draft-kept-light", settle: 1.0)
        reopened.terminate()

        // Clear the draft so later screenshots start from an empty compose sheet.
        let cleanup = launch(extra: ["-PerchClearDrafts", "YES"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        cleanup.terminate()
    }

    @MainActor
    func testComposeReplyDraftIsSeparateFromNewPost() {
        let replyDraft = "Reply draft \(UUID().uuidString.prefix(6))"
        let reply = launch(open: "composeReply")
        guard let input = waitForKeyboardInput(reply) else {
            XCTFail("reply compose has no text input")
            reply.terminate()
            return
        }
        type(replyDraft, into: input)
        let cancel = button(reply, any: ["Cancel"])
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "reply compose has no Cancel")
        cancel.tap()
        XCTAssertTrue(waitForAnyText(reply, ["Tiny garden update"], timeout: 15),
                      "cancelling the reply did not return to Home")
        reply.terminate()

        // A new post must not pick up the reply's draft.
        let fresh = launch(open: "compose")
        guard let freshInput = waitForKeyboardInput(fresh) else {
            XCTFail("new-post compose has no text input")
            fresh.terminate()
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let freshValue = (freshInput.value as? String) ?? ""
        XCTAssertFalse(freshValue.contains(replyDraft), "the reply draft leaked into a new post")
        fresh.terminate()

        // The reply target still has it.
        let reopened = launch(open: "composeReply")
        guard let replyInput = waitForKeyboardInput(reopened) else {
            XCTFail("reply compose has no text input after relaunch")
            reopened.terminate()
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let replyValue = (replyInput.value as? String) ?? ""
        XCTAssertTrue(replyValue.contains(replyDraft),
                      "reply draft was lost; value was '\(replyValue)'")
        shot("54-compose-reply-draft-kept-light", settle: 1.0)
        reopened.terminate()

        let cleanup = launch(extra: ["-PerchClearDrafts", "YES"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        cleanup.terminate()
    }

    // MARK: Gallery

    @MainActor
    func testGalleryOpenAndCloseFromHome() {
        let app = launch()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18))

        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Photo")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "no photo tile on Home")
        photo.tap()

        let close = button(app, any: ["Close"])
        XCTAssertTrue(close.waitForExistence(timeout: 12), "gallery did not open (no Close button)")
        // The gallery is black in both modes; no -light suffix so the appearance check skips it.
        shot("52-gallery-open", settle: 1.0)
        close.tap()
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 12),
                      "closing the gallery did not return to Home")
        shot("52-gallery-closed", settle: 1.0)
        app.terminate()
    }

    // MARK: Search

    @MainActor
    func testSearchQueryShowsResults() {
        let app = launch(open: "search", search: "garden")
        XCTAssertTrue(waitForAnyText(app, ["Tiny garden update"], timeout: 18),
                      "search results did not show the fixture post")
        XCTAssertTrue(element(app, any: ["Top"]).waitForExistence(timeout: 8), "no Top segment")
        XCTAssertTrue(element(app, any: ["Latest"]).exists, "no Latest segment")
        XCTAssertTrue(element(app, any: ["People"]).exists, "no People segment")
        shot("55-search-results-light", settle: 1.0)
        app.terminate()
    }

    // MARK: Welcome details

    @MainActor
    func testWelcomePrivacyAndOtherWays() {
        let app = launch(fixtures: false, loggedOut: true)
        let privacy = button(app, any: ["How Perch keeps your login"])
        XCTAssertTrue(privacy.waitForExistence(timeout: 15), "no privacy explanation link")
        privacy.tap()
        XCTAssertTrue(waitForAnyText(app, ["Keychain"], timeout: 10),
                      "privacy sheet does not explain the Keychain")
        XCTAssertTrue(waitForAnyText(app, ["not made by X"], timeout: 5),
                      "privacy sheet does not say Perch is independent")
        shot("56-welcome-privacy-light", settle: 1.0)
        let done = button(app, any: ["Done"])
        XCTAssertTrue(done.waitForExistence(timeout: 6), "privacy sheet has no Done")
        done.tap()

        let other = button(app, any: ["Other ways to log in"])
        XCTAssertTrue(other.waitForExistence(timeout: 10), "no Other ways to log in control")
        other.tap()
        XCTAssertTrue(button(app, any: ["Paste cookies instead"]).waitForExistence(timeout: 8),
                      "cookie paste option did not appear")
        shot("57-welcome-other-ways-light", settle: 1.0)
        app.terminate()
    }
}
