import SwiftUI

/// The Session section's battery: one row per Battery Service instance, one Refresh
/// control, and the two honest absences.
///
/// Deliberately dumb. Every verdict — a level, a 0% that may mean the other half is
/// not connected, "Battery not reported by this firmware", "No battery channel over
/// this connection" — comes from `BatteryReport`, which is pure and tested (the
/// ticket's seam 3 in the spec). Nothing here decides what a number means, whether a
/// read may happen, or which instance is which; the button asks the read-out and the
/// read-out's gate refuses when it must.
///
/// It is in the sidebar rather than a route because the spec puts battery in
/// **Session**: it is a fact about the keyboard in front of you, beside its device and
/// its lock, not something you edit. It is also not a protocol capability — battery is
/// read outside the Studio protocol ([ADR 0004](../../../../docs/adr/0004-non-rpc-device-surfaces.md)) —
/// so it never gates or opens a route.
struct BatterySessionView: View {
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    private var readout: BatteryReadout { session.battery }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Label("Battery", systemImage: "battery.100percent")
                    .labelStyle(.titleAndIcon)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("sidebar.battery")

                Spacer(minLength: 4)

                // One read per session for free; this is the user's own ask, and the
                // only control the row offers. It is hidden for a connection that has no
                // battery channel at all — a Refresh that cannot work is worse than no
                // button.
                if readout.isReading {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityIdentifier("sidebar.battery.reading")
                } else if readout.canRead {
                    Button {
                        Task { await readout.read() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: TemperTypeScale.small))
                    }
                    .buttonStyle(.borderless)
                    .help("Read battery again")
                    .accessibilityLabel("Read battery again")
                    .accessibilityIdentifier("sidebar.battery.refresh")
                }
            }

            content
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var content: some View {
        switch readout.report {
        case .notShown:
            // No session, or a Synthetic Device: a demo keyboard must not pretend to
            // have a battery, so there is no row to draw.
            EmptyView()

        case .noChannel(let absence):
            Text(absence.message)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidebar.battery.absence")

        case .notReadYet:
            Text("Not read yet")
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("sidebar.battery.pending")

        case .levels(let levels):
            // One row per Battery Service instance, in enumeration order: the keyboard's
            // own level and each proxied half, never one number standing in for all.
            ForEach(levels) { level in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(level.label)
                            .temperCaption()
                            .foregroundStyle(theme.color(.textMuted))

                        Spacer(minLength: 4)

                        Text(level.levelText)
                            .temperCaption()
                            .monospacedDigit()
                    }

                    // A bare 0% would be a claim ZMK's split battery reporting cannot
                    // support, so the ambiguity is part of the row, not a tooltip.
                    if let note = level.ambiguityNote {
                        Text(note)
                            .temperMicro()
                            .foregroundStyle(theme.color(.textMuted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(level.spokenSummary)
                // Identified by the instance it is, not by its row: two halves are two
                // elements, and a query for one must not land on the other.
                .accessibilityIdentifier(
                    "sidebar.battery.channel.\(level.channel.characteristic.service).\(level.channel.characteristic.index)"
                )
            }
        }
    }
}
