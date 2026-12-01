import Foundation

/// The app's identity, written down once in Swift.
///
/// `project.yml` writes the same bundle identifier and display name into the
/// built product; `AppInfoTests` fails if the two drift apart.
enum AppInfo {
    /// Working bundle identifier (spec open question 1, settled in ticket 24).
    static let bundleIdentifier = "com.adrianbonpin.tempered"

    /// User-visible name of the app.
    static let displayName = "Tempered"

    /// Short tagline shown on the first screen.
    static let tagline = "A native macOS client for ZMK Studio."

    /// "Tempered 0.1.0 (1)" — name, marketing version, build number.
    static func versionLine(for bundle: Bundle = .main) -> String {
        versionLine(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// The formatting half of `versionLine(for:)`, free of any bundle.
    static func versionLine(version: String?, build: String?) -> String {
        switch (version, build) {
        case let (version?, build?):
            return "\(displayName) \(version) (\(build))"
        case let (version?, nil):
            return "\(displayName) \(version)"
        case let (nil, build?):
            return "\(displayName) (\(build))"
        case (nil, nil):
            return displayName
        }
    }
}
