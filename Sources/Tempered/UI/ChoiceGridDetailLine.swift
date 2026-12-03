import SwiftUI

/// The line under a choice grid: what the square a person is pointing at, tabbed onto or
/// arrowed to actually does.
///
/// Both grids draw it, and both must draw it the same way, because it is the affordance the
/// squares exist for:
///
/// - **It is never blank and never moves.** The state word (`HOVER` / `FOCUS` / `CURSOR` /
///   `CURRENT`) and the sentence are one line, drawn in a fixed 16-point frame with a tail
///   truncation, so moving the pointer across the squares cannot push the grid around under
///   the pointer. A reading that has nothing to say falls back to the value the parameter
///   holds (`ChoiceGridDetail.State.resting`) rather than to an empty line.
/// - **It says what a tooltip cannot.** A square keeps `.help()` as a supplement, but the
///   line is the affordance: a tooltip arrives late, and neither a keyboard user nor
///   VoiceOver ever sees one.
///
/// The words are the caller's: `ChoiceGridDetail` is resolved from the grid (pointer, then
/// focus, then cursor, then resting), and this view draws whatever it is handed. That split
/// is what lets a test pin the four states without a window.
struct ChoiceGridDetailLine: View {
    /// Which claim the line is making, and the sentence it draws.
    let detail: ChoiceGridDetail

    /// The accessibility identifier the *text* carries. A sheet puts its own here so a UI
    /// test can read one grid's line and not another's.
    let identifier: String

    /// The left margin's width — one column for the same four words in every sheet.
    var labelWidth: Double = 58

    @Environment(\.temperTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(detail.label)
                .temperMicro()
                .tracking(0.6)
                .foregroundStyle(theme.color(.accentMuted))
                .frame(width: labelWidth, alignment: .leading)

            Text(detail.text)
                .temperCaption()
                .foregroundStyle(theme.color(.text))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(identifier)

            Spacer(minLength: 0)
        }
        .frame(height: 16)
    }
}

// MARK: - Previews

#Preview("Detail line") {
    VStack(alignment: .leading, spacing: 8) {
        ChoiceGridDetailLine(
            detail: ChoiceGridDetail(
                state: .hovered,
                text: "KPSPC · Keypad Space · Keypad — the space bar on the numeric keypad"
            ),
            identifier: "preview.detail"
        )
        ChoiceGridDetailLine(
            detail: ChoiceGridDetail(state: .resting, text: "VOL+ · Volume Up · Media"),
            identifier: "preview.detail"
        )
    }
    .padding()
    .frame(width: 560)
    .temperTheme()
}
