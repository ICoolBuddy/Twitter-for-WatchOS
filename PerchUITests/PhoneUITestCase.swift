import XCTest

/// Shared helpers for the iPhone UI tests. Every helper is MainActor-isolated because
/// `XCUIApplication` and `performAccessibilityAudit` are.
class PhoneUITestCase: XCTestCase {
    struct AppearanceConfig {
        let suffix: String
        let dark: Bool
        let textSize: String?
    }

    /// Every screen is walked in light, dark and the two largest accessibility text sizes.
    static let allAppearances: [AppearanceConfig] = [
        AppearanceConfig(suffix: "light", dark: false, textSize: nil),
        AppearanceConfig(suffix: "dark", dark: true, textSize: nil),
        AppearanceConfig(suffix: "axl", dark: false, textSize: "UICTContentSizeCategoryAccessibilityL"),
        AppearanceConfig(suffix: "axxl", dark: false, textSize: "UICTContentSizeCategoryAccessibilityXXXL"),
    ]

    override func setUp() {
        continueAfterFailure = true
    }

    // MARK: Launch

    @MainActor
    func launch(fixtures: Bool = true, state: String? = nil, open: String? = nil,
                dark: Bool = false, textSize: String? = nil, loggedOut: Bool = false,
                watchLink: String? = nil, search: String? = nil,
                extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        if loggedOut {
            app.launchArguments += ["-PerchLoggedOut", "YES"]
        } else if fixtures {
            app.launchArguments += ["-PerchFixtures", "YES"]
        }
        if let state { app.launchArguments += ["-PerchState", state] }
        if let open { app.launchArguments += ["-PerchOpen", open] }
        if let search { app.launchArguments += ["-PerchSearch", search] }
        if let watchLink { app.launchArguments += ["-PerchWatchLink", watchLink] }
        // Force the app's color scheme in DEBUG. `XCUIDevice.shared.appearance` is ignored
        // when tests run through `xcodebuild test-without-building` (Apple Developer
        // Forums thread 812656), which is why the first CI "-dark" shots were light.
        // It is still set for system chrome in case a runner honors it.
        app.launchArguments += ["-PerchAppearance", dark ? "dark" : "light"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launchArguments += extra
        XCUIDevice.shared.appearance = dark ? .dark : .light
        app.launch()
        return app
    }

    /// Launch once per appearance/text size, run `verify`, keep a screenshot, then run
    /// the accessibility audit and quit. A failure in `verify` or the audit still leaves
    /// the screenshot and does not stop the other configurations.
    @MainActor
    func checkAllAppearances(prefix: String, fixtures: Bool = true, open: String? = nil,
                             loggedOut: Bool = false, state: String? = nil,
                             watchLink: String? = nil, settle: TimeInterval = 1.5,
                             falseAlarms: [String] = [],
                             verify: @MainActor (XCUIApplication, String) -> Void) {
        for config in Self.allAppearances {
            let app = launch(fixtures: fixtures, state: state, open: open, dark: config.dark,
                             textSize: config.textSize, loggedOut: loggedOut, watchLink: watchLink)
            let label = "\(prefix)-\(config.suffix)"
            verify(app, label)
            shot(label, settle: settle)
            audit(app, label, falseAlarms: falseAlarms)
            app.terminate()
        }
    }

    // MARK: Screenshots and audits

    @MainActor
    func shot(_ name: String, settle: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Runs Xcode's accessibility audit on the current screen. Any issue fails this test
    /// with Apple's own description; the failure is caught so the screenshot stays.
    /// `falseAlarms`: full descriptions checked by hand on this screen; still printed.
    @MainActor
    func audit(_ app: XCUIApplication, _ label: String, falseAlarms: [String] = [], retryOnTimeout: Bool = true) {
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                // Name the element, or a failure says only "Contrast failed".
                if let e = issue.element {
                    print("AUDIT \(label) | \(issue.compactDescription) | \(e.label) | \(e.identifier) | \(e.elementType.rawValue) \(e.frame)")
                } else {
                    print("AUDIT \(label) | \(issue.compactDescription) | no element | \(issue.detailedDescription)")
                }
                // Printed above; these two are the system's own list rows and grey.
                return ["Contrast nearly passed", "Dynamic Type font sizes are partially unsupported"]
                    .contains(issue.compactDescription) || falseAlarms.contains(issue.detailedDescription)
            }
        } catch {
            // A slow simulator, not a finding: once more, then it counts.
            if retryOnTimeout, error.localizedDescription.contains("complete in time") {
                print("AUDIT \(label) | timed out, trying once more")
                return audit(app, label, falseAlarms: falseAlarms, retryOnTimeout: false)
            }
            XCTFail("\(label): accessibility audit: \(error.localizedDescription)")
        }
    }

    // MARK: Element queries

    func labelPredicate(_ labels: [String]) -> NSPredicate {
        NSCompoundPredicate(orPredicateWithSubpredicates: labels.flatMap { label in
            [NSPredicate(format: "label ==[cd] %@", label),
             NSPredicate(format: "identifier ==[cd] %@", label)]
        })
    }

    func containingPredicate(_ texts: [String]) -> NSPredicate {
        NSCompoundPredicate(orPredicateWithSubpredicates: texts.map { text in
            NSPredicate(format: "label CONTAINS[cd] %@", text)
        })
    }

    /// Any element whose label or identifier equals one of `labels`.
    @MainActor
    func element(_ app: XCUIApplication, any labels: [String]) -> XCUIElement {
        app.descendants(matching: .any).matching(labelPredicate(labels)).firstMatch
    }

    @MainActor
    func button(_ app: XCUIApplication, any labels: [String]) -> XCUIElement {
        app.buttons.matching(labelPredicate(labels)).firstMatch
    }

    /// Any element whose label contains one of `texts`.
    @MainActor
    func labelContaining(_ app: XCUIApplication, _ texts: [String]) -> XCUIElement {
        app.descendants(matching: .any).matching(containingPredicate(texts)).firstMatch
    }

    @MainActor
    func textContaining(_ app: XCUIApplication, _ texts: [String]) -> XCUIElement {
        app.staticTexts.matching(containingPredicate(texts)).firstMatch
    }

    @MainActor
    func waitForAnyText(_ app: XCUIApplication, _ texts: [String], timeout: TimeInterval = 12) -> Bool {
        guard !texts.isEmpty else { return false }
        return textContaining(app, texts).waitForExistence(timeout: timeout)
    }

    @MainActor
    func waitForAnyLabel(_ app: XCUIApplication, _ texts: [String], timeout: TimeInterval = 12) -> Bool {
        guard !texts.isEmpty else { return false }
        return labelContaining(app, texts).waitForExistence(timeout: timeout)
    }

    @MainActor
    func tabButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.tabBars.buttons.matching(labelPredicate([name])).firstMatch
    }

    @MainActor
    func tapTab(_ app: XCUIApplication, _ name: String, timeout: TimeInterval = 10) -> Bool {
        let tab = tabButton(app, name)
        if !tab.waitForExistence(timeout: min(timeout, 3)) {
            // iOS 26 folds the bar into one button on the Search tab and while reading:
            // the first tap only unfolds it.
            app.tabBars.buttons.firstMatch.tap()
            guard tab.waitForExistence(timeout: timeout) else { return false }
        }
        tab.tap()
        return true
    }

    /// Compose input is a text view (or a multiline text field depending on the sheet).
    @MainActor
    func waitForKeyboardInput(_ app: XCUIApplication, timeout: TimeInterval = 12) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.textViews.firstMatch.exists { return app.textViews.firstMatch }
            if app.textFields.firstMatch.exists { return app.textFields.firstMatch }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return nil
    }

    /// Types into an element and waits a moment for SwiftUI to commit the binding.
    @MainActor
    func type(_ text: String, into field: XCUIElement) {
        field.tap()
        field.typeText(text)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    }

    /// The navigation bar's leading (back) button.
    @MainActor
    func backButton(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars.buttons.firstMatch
    }
}
