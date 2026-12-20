import XCTest

/// What the top of the app says in every state, and the flows: log in, remove, log out.
final class PhoneStatesTests: PhoneUITestCase {
    @MainActor
    func testWatchStates() {
        let states: [(value: String, title: String, action: String?)] = [
            ("noWatch", "No Apple Watch here", nil),
            ("appNotInstalled", "Perch isn't on your Watch yet", nil),
            ("waiting", "Now open Perch on your Watch", "Send it again"),
        ]
        for state in states {
            for dark in [false, true] {
                let name = "20-watch-\(state.value)-\(dark ? "dark" : "light")"
                let app = launch(dark: dark, watchLink: state.value)
                XCTAssertTrue(waitForAnyText(app, [state.title], timeout: 15), "\(name): should say '\(state.title)'")
                if let action = state.action {
                    XCTAssertTrue(button(app, any: [action]).waitForExistence(timeout: 8), "\(name): no '\(action)'")
                }
                shot(name, settle: 1.0)
                audit(app, name)
                app.terminate()
            }
        }
    }

    @MainActor
    func testSignedOutByX() {
        checkAllAppearances(prefix: "21-signed-out", state: "expired", watchLink: "upToDate") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["X signed you out"], timeout: 15), "\(label): not said")
            XCTAssertTrue(button(app, any: ["Log in again"]).waitForExistence(timeout: 8), "\(label): no way back in")
        }
    }

    @MainActor
    func testLoginSheetsFromWelcome() {
        let app = launch(fixtures: false, loggedOut: true)
        for (open, close, name) in [("Log in with X", "Cancel", "30-login"), ("Paste cookies instead", "Cancel", "31-paste"),
                                    ("Where is my login kept?", "Done", "32-privacy-sheet")] {
            let opener = button(app, any: [open])
            XCTAssertTrue(opener.waitForExistence(timeout: 12), "no '\(open)'")
            opener.tap()
            let closer = button(app, any: [close])
            XCTAssertTrue(closer.waitForExistence(timeout: 12), "\(name): sheet did not open")
            shot(name, settle: 1.5)
            closer.tap()
        }
        app.terminate()
    }

    @MainActor
    func testRemoveAsksFirst() {
        let app = launch(watchLink: "upToDate")
        let row = labelContaining(app, ["Ada Example"])
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.swipeLeft()
        let remove = button(app, any: ["Remove"])
        XCTAssertTrue(remove.waitForExistence(timeout: 6), "swiping an account offers no Remove")
        shot("33-remove-swipe", settle: 0.5)
        remove.tap()
        XCTAssertTrue(waitForAnyText(app, ["Remove this account?"], timeout: 6), "removing did not ask first")
        shot("34-remove-confirm", settle: 0.8)
        app.terminate()
    }

    @MainActor
    func testAddAccountMenu() {
        let app = launch(watchLink: "upToDate")
        let add = button(app, any: ["Add account"])
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        XCTAssertTrue(button(app, any: ["Log in with X"]).waitForExistence(timeout: 6), "no login in the Add menu")
        shot("35-add-account", settle: 0.8)
        app.terminate()
    }
}
