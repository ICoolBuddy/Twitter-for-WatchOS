import XCTest

/// Walks the iPhone app on fixture data and keeps a screenshot of every screen.
/// Screenshots are attachments; CI exports them (`.github/workflows/iphone.yml`).
final class PhoneScreensTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    @MainActor
    func launch(fixtures: Bool = true, dark: Bool = false, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if fixtures { app.launchArguments += ["-PerchFixtures", "YES"] }
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        XCUIDevice.shared.appearance = dark ? .dark : .light
        app.launch()
        return app
    }

    @MainActor
    func shot(_ name: String, settle: TimeInterval = 2) {
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor
    func testWelcome() {
        _ = launch(fixtures: false)
        shot("00-welcome")
    }

    @MainActor
    func testTabs() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            let suffix = dark ? "-dark" : ""
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "no tab bar")
            shot("10-home\(suffix)", settle: 5)
            for (i, name) in ["Notifications", "Watch", "You", "Search"].enumerated() {
                let tab = app.tabBars.buttons[name].firstMatch
                XCTAssertTrue(tab.waitForExistence(timeout: 5), "no \(name) tab")
                tab.tap()
                shot("2\(i)-\(name.lowercased())\(suffix)")
            }
            app.terminate()
        }
    }

    @MainActor
    func testLargeText() {
        let app = launch(textSize: "UICTContentSizeCategoryAccessibilityL")
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        shot("30-home-large-text", settle: 5)
    }
}
