import SwiftUI

/// The detail pane: one route, either as a shell waiting for its ticket or as a
/// closed route that explains itself.
///
/// The Keymap route is no longer a shell: ticket 09 fills it with the canvas
/// (`KeymapRouteView`), and Combos (15) and Behaviours (16) will fill their own
/// the same way — one branch each, inside the frame this view owns. What is left
/// here is that frame, and the two states the shell must get right on its own:
/// available (so the route is open and says what will fill it) and unavailable
/// (so the app degrades with copy rather than with a blank pane).
struct RouteDetailView: View {
    let route: AppRoute
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    var body: some View {
        let unavailability = session.availability.unavailability(of: route)

        VStack(alignment: .leading, spacing: 0) {
            header(unavailability: unavailability)

            TemperRule()

            if route == .keymap, unavailability == nil {
                KeymapRouteView(session: session)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let unavailability {
                            closedCard(unavailability)
                        } else if route == .behaviours {
                            // Ticket 16: the runtime-behaviour pool, its
                            // per-kind availability and the form generated
                            // from the keyboard's own ConfigSchema.
                            BehavioursView(session: session)
                        } else if route == .combos {
                            // Ticket 15: the sparse combo pool and the add/edit
                            // form. Its model loads keyed on
                            // `session.documentGeneration`, because
                            // `combos.get_combos` is a **secured** handler too —
                            // a route that opened while the keyboard was locked got
                            // `UNLOCK_REQUIRED`, and the unlock has to re-read it.
                            CombosView(session: session)
                        } else {
                            // Every route now has a content view of its own
                            // (`KeymapRouteView`, `CombosView`, `BehavioursView`),
                            // so this card is the shell's fallback for a route that
                            // is open but has nothing to fill it yet. It stays
                            // deliberately: a new route case must open onto an
                            // honest note rather than a blank pane.
                            openCard
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.color(.canvas))
    }

    // MARK: - Header

    private func header(unavailability: RouteUnavailability?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(route.title)
                .temperTitle()
                .accessibilityIdentifier("detail.title")

            Text(probeDescription)
                .temperTechnical(size: TemperTypeScale.micro)
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("detail.probe-request")

            Spacer(minLength: 8)

            if session.isLocked {
                Label("Locked", systemImage: "lock.fill")
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("detail.lock")
            } else if let unavailability {
                Text(unavailability.badge)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay {
                        Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                    }
                    .accessibilityIdentifier("detail.badge")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    /// The request that decides this route, named as the protocol names it.
    private var probeDescription: String {
        switch route {
        case .keymap: "keymap.get_keymap"
        case .combos: "combos.get_combos"
        case .behaviours: "behaviors.get_custom_behaviors"
        }
    }

    // MARK: - Closed

    private func closedCard(_ unavailability: RouteUnavailability) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: unavailability == .notOnThisKeyboard ? "info.circle" : "clock")
                    .font(.system(size: TemperTypeScale.body))
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityHidden(true)

                Text(headline(for: unavailability))
                    .temperBody()
                    .foregroundStyle(theme.color(.text))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(unavailability.explanation(for: route))
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.unavailable")

            Text("Your keymap is unaffected.")
                .temperMicro()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private func headline(for unavailability: RouteUnavailability) -> String {
        switch unavailability {
        case .notOnThisKeyboard: "This keyboard does not have \(route.title.lowercased())."
        case .notConfirmed: "\(route.title) are not confirmed yet."
        }
    }

    // MARK: - Open

    private var openCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("ROUTE SHELL")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Spacer(minLength: 8)

                capabilityChip
            }

            Text(route.contentNote)
                .temperBody()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.content.note")

            TemperRule()

            Text(capabilitySentence)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.capability")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private var capabilityChip: some View {
        Text(capabilityStateLabel)
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
            .accessibilityIdentifier("detail.capability-chip")
    }

    private var capabilityStateLabel: String {
        guard let capability = route.requiredCapability else { return "always available" }
        switch session.capabilities.support(for: capability) {
        case .supported: return "probed: supported"
        case .unsupported: return "probed: not found"
        case .unprobed: return "probed: not yet"
        }
    }

    /// The Capability Probe, in one sentence — the app's whole feature-detection
    /// story, visible in the pane it decides.
    private var capabilitySentence: String {
        guard let capability = route.requiredCapability else {
            return "Every ZMK Studio keyboard has a keymap, so this route is not gated on a capability probe."
        }
        switch session.capabilities.support(for: capability) {
        case .supported:
            return "Tempered asked \(probeDescription) when the session connected, and this keyboard answered. Support is what the keyboard proved, never a firmware version."
        case .unsupported:
            return "Tempered asked \(probeDescription) when the session connected, and the keyboard answered not found."
        case .unprobed:
            return "Tempered has not asked this keyboard for \(probeDescription) yet, so nothing is assumed."
        }
    }
}

#Preview {
    RouteDetailView(route: .combos, session: EditorSession())
        .temperTheme()
        .frame(width: 720, height: 520)
}
