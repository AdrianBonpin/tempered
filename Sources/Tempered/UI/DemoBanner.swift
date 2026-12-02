import SwiftUI

/// The demo banner: the app's promise that a Synthetic Device is never mistaken
/// for the user's keyboard.
///
/// It is part of the shell's layout, above the editor's routes, so there is no state in
/// which a demo session is on screen without it: no dismissal, no collapse, no "hide for
/// today". This banner's one control is leaving Demo Mode — which ends the session rather
/// than hiding the fact — and it says so.
///
/// That control is not the only way out of a demo session: the toolbar's exit and the app
/// menu's item offer the same verb, because they are the same session verb
/// (`EditorSession.requestDisconnect`, labelled from `disconnectTitle`). The banner keeps
/// its own button anyway, and deliberately: it is the surface that marks the Synthetic
/// Device, and an exit *here* is what makes the marking actionable at the moment a person
/// reads it. What it must not gain is a way to make the marking go away — no Dismiss, no
/// Hide, no close box — so the button ends the session and nothing else.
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
            // The session's own word, not a literal: `disconnectTitle` is what the toolbar
            // and the app menu read, so the same verb cannot be spelled two ways here.
            Button(session.disconnectTitle) {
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
