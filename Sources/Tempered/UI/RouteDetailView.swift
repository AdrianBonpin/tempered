import SwiftUI

/// The detail pane: one route's content view, or a closed route that explains
/// itself.
///
/// Every route has a content view of its own (`KeymapRouteView`, `CombosView`,
/// `BehavioursView`), so the switch below is exhaustive by route and has no
/// "nothing here yet" card: a new route case is a compile error in this view, which
/// is a better prompt than a note that named an internal ticket to whoever opened
/// it. What is left here is the frame those three live in, and the second state the
/// shell must get right on its own: unavailable, so the app degrades with copy
/// rather than with a blank pane.
struct RouteDetailView: View {
    let route: AppRoute
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    var body: some View {
        let unavailability = session.availability.unavailability(of: route)

        VStack(alignment: .leading, spacing: 0) {
            header(unavailability: unavailability)

            TemperRule()

            switch route {
            case .keymap:
                if let unavailability {
                    scrollable { closedCard(unavailability) }
                } else {
                    KeymapRouteView(session: session)
                }

            // The Keyboard Test is not a protocol surface at all (ADR 0004): it reads this
            // Mac's HID devices, so it has no capability gate and no closed card of its
            // own. It is either offered by the session, or it is not drawn at all; whether
            // it is offered is `RouteAvailability.draws`, the one place that decides it.
            case .keyboardTest:
                if session.availability.draws(.keyboardTest) {
                    KeyboardTestView(session: session)
                } else {
                    // Unreachable through the sidebar, which does not draw the row; said
                    // rather than left blank in case a selection outlives its session.
                    scrollable {
                        Text("The Keyboard Test is not offered in this session.")
                            .temperCaption()
                            .accessibilityIdentifier("detail.unavailable")
                    }
                }

            case .combos, .behaviours:
                scrollable {
                    if let unavailability {
                        closedCard(unavailability)
                    } else if route == .behaviours {
                        // Ticket 16: the runtime-behaviour pool, its
                        // per-kind availability and the form generated
                        // from the keyboard's own ConfigSchema.
                        BehavioursView(session: session)
                    } else {
                        // Ticket 15: the sparse combo pool and the add/edit
                        // form. Its model loads keyed on
                        // `session.documentGeneration`, because
                        // `combos.get_combos` is a **secured** handler too —
                        // a route that opened while the keyboard was locked got
                        // `UNLOCK_REQUIRED`, and the unlock has to re-read it.
                        CombosView(session: session)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.color(.canvas))
    }

    /// The pane's scrolling column, shared by every route that shows more than a
    /// canvas: the closed card, the combo pool and the behaviour pool.
    private func scrollable<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
        }
    }

    // MARK: - Header

    private func header(unavailability: RouteUnavailability?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(route.title)
                .temperTitle()
                .accessibilityIdentifier("detail.title")

            // Absent for the one route that is not a protocol surface at all: the Keyboard Test's
            // `IOHIDManager · observer only` line is developer-facing, and the header above the
            // canvas is the wrong place for it since the density pass. It lives in that route's
            // **About this test** popover, where someone can look for it (`KeyTestAbout.route`).
            if let probeDescription {
                Text(probeDescription)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("detail.probe-request")
            }

            Spacer(minLength: 8)

            // The lock, stated on every route: with the toolbar's read-out gone
            // (ticket 02), the Session section, this header and the lock modal are
            // what keep lock state in sight — and an unlocked keyboard says so
            // rather than saying nothing.
            Label(session.lockWord, systemImage: session.isLocked ? "lock.fill" : "lock.open")
                .temperCaption()
                .foregroundStyle(theme.color(session.isLocked ? .text : .textMuted))
                .accessibilityIdentifier("detail.lock")

            if let unavailability {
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

    /// The request that decides this route, named as the protocol names it — or `nil` for the one
    /// route no request decides.
    private var probeDescription: String? {
        switch route {
        case .keymap: "keymap.get_keymap"
        case .combos: "combos.get_combos"
        case .behaviours: "behaviors.get_custom_behaviors"
        // No request: this route is deliberately outside the wire. It used to say what it reads
        // instead (`IOHIDManager · observer only`); that line is for whoever wonders how the test
        // reads a keyboard at all, so it moved into the route's own **About this test** popover
        // rather than sitting above a canvas nobody opened the page to read.
        case .keyboardTest: nil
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

}

#Preview {
    RouteDetailView(route: .combos, session: EditorSession())
        .temperTheme()
        .frame(width: 720, height: 520)
}
