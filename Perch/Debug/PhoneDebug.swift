#if DEBUG
import SwiftUI
import XKit

/// Fixture session for CI screenshots and UI tests: `-PerchFixtures YES`. Nothing here is
/// compiled into Release (see project.yml).
@MainActor
enum PhoneDebug {
    static func install() {
        guard UserDefaults.standard.bool(forKey: "PerchFixtures"), let library = FixtureLibrary.load() else { return }
        AppModel.shared.installDebugSession(client: FixtureXClient(library: library), viewer: library.viewer)
    }
}
#endif
