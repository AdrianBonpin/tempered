import SwiftUI

/// Placeholder content proving the app target launches a native window.
/// Ticket 08 replaces this with the connect screen and sidebar routes.
///
/// Accessibility identifiers stay on the individual elements: an identifier
/// on a SwiftUI container is inherited by its children and clobbers theirs.
struct RootView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "keyboard")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)

            Text(AppInfo.displayName)
                .font(.largeTitle.weight(.semibold))
                .accessibilityIdentifier("app.title")

            Text(AppInfo.tagline)
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("app.tagline")

            Text(AppInfo.versionLine())
                .font(.footnote.monospaced())
                .foregroundStyle(.tertiary)
                .accessibilityIdentifier("app.version")
        }
        .padding(48)
        .frame(minWidth: 480, minHeight: 320)
    }
}

#Preview {
    RootView()
}
