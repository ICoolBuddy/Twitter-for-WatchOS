import Foundation

/// Facts about this copy of Perch: its version and, for sideloaded builds, when the
/// signing profile stops working. A sideloaded profile can last a year, so the normal
/// screens mention the expiry only during its last 30 days; Diagnostics shows the date.
enum InstallInfo {
    private static let noticeDays = 30

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        switch (short.isEmpty, build.isEmpty) {
        case (false, false): return "\(short) (\(build))"
        case (false, true): return short
        case (true, false): return build
        default: return "Unknown"
        }
    }

    /// True once fewer than 30 days remain on the signing profile (or it has expired).
    static var isExpiringSoon: Bool {
        guard let expiresAt = ProvisioningInfo.current.expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow < Double(noticeDays) * 86_400
    }

    /// Plain words for the last month before the app stops launching; nil the rest of
    /// the time and for a store build (no embedded profile).
    static var expiryNotice: String? {
        guard isExpiringSoon, let left = ProvisioningInfo.current.daysLeft else { return nil }
        if left < 0 { return "Expired — reinstall Perch" }
        if left == 0 { return "Expires today — reinstall Perch" }
        return "Expires in \(left) day\(left == 1 ? "" : "s") — reinstall Perch"
    }

    static var expiryIsUrgent: Bool { ProvisioningInfo.isUrgent(urgentBelow: 2) }

    /// The profile's exact end date and time, for Diagnostics; nil for a store build.
    static var expiresAtText: String? {
        ProvisioningInfo.current.expiresAt?.formatted(date: .abbreviated, time: .shortened)
    }

    /// The endpoint config's ISO `updatedAt` string as a local date and time.
    static func configDate(_ raw: String) -> String {
        guard !raw.isEmpty else { return "Bundled" }
        guard let date = ISO8601DateFormatter().date(from: raw) else { return raw }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
