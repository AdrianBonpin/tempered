import SwiftUI

/// The demo banner: the app's promise that a Synthetic Device is never mistaken
/// for the user's keyboard.
///
/// It is part of the shell's layout, above the routes, so there is no state in
/// which a demo session is on screen without it: no dismissal, no collapse, no
/// "hide for today". The only control is leaving Demo Mode — which ends the
/// session rather than hiding the fact — and it says so.
struct DemoBanner: View {
    @Environment(\.temperTheme) private var theme
    let session: EditorSession

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(theme.color(.accentMuted))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)

            Text("Demo Mode")
                .temperMicro()
                .foregroundStyle(theme.color(.accentMuted))
                .tracking(0.8)
                .accessibilityIdentifier("demo.banner")

            // The important words come first: a narrow window truncates the
            // explanation, never the fact that this is not the user's keyboard.
            Text(
                "This is not your keyboard — a synthetic \(session.deviceName.isEmpty ? "Temper" : session.deviceName) session. Nothing here touches real hardware."
            )
            .temperCaption()
            .foregroundStyle(theme.color(.textMuted))
            .lineLimit(2)
            .truncationMode(.tail)
            .accessibilityIdentifier("demo.banner.detail")
            // Two lines is all the banner's width buys at the window's minimum size;
            // the tooltip carries the sentence whole (VoiceOver reads the element's
            // value, which is the whole string, regardless).
            .help("This is not your keyboard: a synthetic session against a device in this app. Nothing here touches real hardware.")

            Spacer(minLength: 8)

            // The way out of a demo session asks the session rather than ending it
            // outright: leaving with RAM-only edits would lose them, so
            // `requestDisconnect()` ends a clean session at once and raises the
            // Save / Discard / Cancel warning when there is work in RAM.
            Button("Leave Demo Mode") {
                session.requestDisconnect()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .accessibilityIdentifier("demo.leave")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.color(.surfaceRaised))
        .overlay(alignment: .bottom) { TemperRule() }
    }
}

#Preview {
    DemoBanner(session: EditorSession())
        .temperTheme()
        .frame(width: 900)
}
