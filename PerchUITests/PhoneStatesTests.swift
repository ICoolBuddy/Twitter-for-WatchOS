import XCTest

/// Every launch-argument state the fixture harness can open: logged out, offline,
/// rate limited, empty, slow loading, expired session, and each Watch link state.
final class PhoneStatesTests: PhoneUITestCase {
    @MainActor
    func testStateLoggedOut() {
        checkAllAppearances(prefix: "45-logged-out", fixtures: false, loggedOut: true) { app, label in
            XCTAssertTrue(button(app, any: ["Log in with X"]).waitForExistence(timeout: 12),
                          "\(label): logged out must show the Welcome screen")
        }
    }

    @MainActor
    func testStateOffline() {
        checkAllAppearances(prefix: "40-offline", state: "offline") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["You're offline"], timeout: 15),
                          "\(label): offline error state missing")
            XCTAssertTrue(button(app, any: ["Try again"]).waitForExistence(timeout: 8),
                          "\(label): offline state has no Try again")
        }
    }

    @MainActor
    func testStateRateLimited() {
        checkAllAppearances(prefix: "41-rate-limited", state: "rateLimited") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["X needs a short break"], timeout: 15),
                          "\(label): rate-limited state missing")
        }
    }

    @MainActor
    func testStateEmpty() {
        checkAllAppearances(prefix: "42-empty", state: "empty") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["Nothing here yet"], timeout: 15),
                          "\(label): empty home state missing")
        }
    }

    @MainActor
    func testStateSlowLoading() {
        checkAllAppearances(prefix: "43-slow-loading", state: "slow", settle: 1.0) { app, label in
            XCTAssertTrue(waitForAnyLabel(app, ["Loading posts"], timeout: 4),
                          "\(label): loading skeletons missing while the request is slow")
        }
    }

    @MainActor
    func testStateExpiredSession() {
        checkAllAppearances(prefix: "44-expired-session", open: "accounts", state: "expired") { app, label in
            XCTAssertTrue(waitForAnyText(app, ["X ended this session"], timeout: 15),
                          "\(label): expired-session banner missing")
            XCTAssertTrue(button(app, any: ["Log in again"]).waitForExistence(timeout: 8),
                          "\(label): expired session has no Log in again button")
        }
    }

    @MainActor
    func testStateExpiredSessionOnYou() {
        let app = launch(state: "expired", open: "you")
        XCTAssertTrue(waitForAnyText(app, ["X ended this session"], timeout: 15),
                      "You did not show the expired-session banner")
        XCTAssertTrue(button(app, any: ["Log in again"]).waitForExistence(timeout: 8),
                      "You has no Log in again button")
        shot("44-expired-session-you-light", settle: 1.0)
        audit(app, "44-expired-session-you")
        app.terminate()
    }

    @MainActor
    func testWatchLinkStates() {
        let states: [(value: String, title: String, action: String?)] = [
            ("unsupported", "No Apple Watch on this device", nil),
            ("noWatch", "No Watch yet", "Check again"),
            ("appNotInstalled", "Perch isn't on your Watch", "Check again"),
            ("waiting", "Waiting for your Watch", "Send to the Watch"),
            ("upToDate", "Your Watch is up to date", nil),
        ]
        for state in states {
            for dark in [false, true] {
                let mode = dark ? "dark" : "light"
                let app = launch(open: "watch", dark: dark, watchLink: state.value)
                XCTAssertTrue(waitForAnyText(app, [state.title], timeout: 15),
                              "\(state.value)-\(mode): Watch hero should say '\(state.title)'")
                if let action = state.action {
                    XCTAssertTrue(button(app, any: [action]).waitForExistence(timeout: 8),
                                  "\(state.value)-\(mode): expected action '\(action)'")
                }
                shot("60-watch-link-\(state.value)-\(mode)", settle: 1.0)
                audit(app, "watch-link-\(state.value)-\(mode)")
                app.terminate()
            }
        }
    }
}
