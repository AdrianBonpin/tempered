import AppKit
import Foundation

/// The About window — the platform's own panel, with Tempered's facts in it.
///
/// macOS has one About surface, and HIG asks an app to use it rather than to
/// invent a second. `orderFrontStandardAboutPanel(options:)` shows the icon, the
/// name, the version and the build from what is handed to it, which is why this
/// type exists as data and not as a view: the values can be asserted by a unit
/// test instead of by looking at a panel.
enum AboutPanel {
    /// Opens the standard About panel for the running app.
    @MainActor
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: options())
    }

    /// What the panel shows.
    ///
    /// The icon is the bundle's own (`NSApp.applicationIconImage`, compiled from
    /// the asset catalog), so the About panel cannot show a different picture
    /// from the Dock. The credits carry the tagline and, when a gridline face is
    /// missing, a plain sentence saying which system font stands in — the font
    /// decision is never silent.
    @MainActor
    static func options(
        bundle: Bundle = .main,
        fontCatalog: TemperFontCatalog? = nil
    ) -> [NSApplication.AboutPanelOptionKey: Any] {
        let versions = versionAndBuild(from: bundle)
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: AppInfo.displayName,
            .credits: credits(fontCatalog: fontCatalog ?? TemperFontCatalog.onThisMachine)
        ]
        if let version = versions.version {
            options[.applicationVersion] = version
        }
        if let build = versions.build {
            options[.version] = build
        }
        if let icon = NSApp?.applicationIconImage {
            options[.applicationIcon] = icon
        }
        return options
    }

    /// `CFBundleShortVersionString` and `CFBundleVersion`, read once.
    static func versionAndBuild(from bundle: Bundle = .main) -> (version: String?, build: String?) {
        (
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// The panel's credits: what the app is, in one line, plus any font
    /// substitution it is making.
    static func credits(fontCatalog: TemperFontCatalog) -> NSAttributedString {
        let text = NSMutableAttributedString(string: AppInfo.tagline)
        if let note = fontCatalog.substitutionNote {
            text.append(NSAttributedString(string: "\n\n" + note))
        }
        text.addAttribute(
            .font,
            value: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            range: NSRange(location: 0, length: text.length)
        )
        return text
    }
}
