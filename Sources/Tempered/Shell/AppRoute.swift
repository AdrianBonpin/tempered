import Foundation

/// The sidebar's Editor-section routes — Keychron Launcher's shell, with ZMK's
/// vocabulary.
///
/// A route is a *place in the app*, not a protocol subsystem: `behaviours` in the
/// UI is the fork's runtime-custom-behaviour surface (`StudioSubsystem.behaviors`
/// on the wire), and the Combos route is `StudioSubsystem.combos`. The mapping
/// lives here once, so a route cannot quietly point at the wrong subsystem when
/// tickets 09–16 fill them in.
enum AppRoute: String, CaseIterable, Identifiable, Sendable {
    /// The keymap canvas. Always available: every ZMK Studio keyboard has a
    /// keymap.
    case keymap

    /// Combo slots. Fork-only.
    case combos

    /// Runtime behaviours. Fork-only.
    case behaviours

    /// The Keyboard Test (ticket 16): the canvas lit by the keys actually pressed.
    ///
    /// The one route that is not a protocol subsystem at all — it reads the platform's HID
    /// side (ADR 0004) — which is why `subsystem` is optional and this answers `nil`. It is
    /// also the one route a session can be **absent**: a Synthetic Device has no HID device,
    /// and a session with no link has no keyboard, so `KeyboardTestOffer` decides whether the
    /// row is drawn at all. A live session over a cable or over Bluetooth draws it.
    case keyboardTest

    var id: String { rawValue }

    /// The sidebar label.
    var title: String {
        switch self {
        case .keymap: "Keymap"
        case .combos: "Combos"
        case .behaviours: "Behaviours"
        case .keyboardTest: "Keyboard Test"
        }
    }

    /// SF Symbol for the sidebar row. Native iconography — no custom glyph is
    /// invented for a route.
    var symbolName: String {
        switch self {
        case .keymap: "keyboard"
        case .combos: "square.grid.3x3.square"
        case .behaviours: "slider.horizontal.3"
        // A trace, not a keycap: this route watches what the keyboard sends rather than
        // editing it, and the symbol says so beside the Keymap route's keyboard.
        case .keyboardTest: "waveform.path.ecg"
        }
    }

    /// The protocol subsystem whose capability gate applies to this route.
    ///
    /// Keymap has no fork-only gate, so it maps to its own subsystem for
    /// symmetry; `RouteAvailability` only consults the fork-only two. The Keyboard Test is
    /// not a protocol subsystem at all — it reads IOKit HID, deliberately and outside the
    /// wire (ADR 0004) — so it has none, and an optional return is what keeps that from
    /// being a lie dressed as a mapping.
    var subsystem: StudioSubsystem? {
        switch self {
        case .keymap: .keymap
        case .combos: .combos
        case .behaviours: .behaviors
        case .keyboardTest: nil
        }
    }

    /// The capability a keyboard must prove before this route opens, or `nil`
    /// for a route every keyboard has.
    var requiredCapability: StudioCapability? {
        switch self {
        case .keymap: nil
        case .combos: .combos
        case .behaviours: .customBehaviors
        // No firmware capability in or out of the fork's set: whether this route exists
        // for a session is `KeyboardTestOffer`'s question, not the Capability Probe's.
        case .keyboardTest: nil
        }
    }
}

/// Why a route is not open, in the words the shell uses.
///
/// Two cases rather than a bool so the copy can tell "the keyboard said no" apart
/// from "we have not asked yet" — both keep the route closed, and neither may be
/// dressed up as a firmware version problem (ADR 0002: the app can only ever say
/// "this keyboard does not do that").
enum RouteUnavailability: Equatable, Sendable {
    /// The Capability Probe was answered `RPC_NOT_FOUND`: the keyboard does not
    /// have the subsystem.
    case notOnThisKeyboard

    /// No probe has answered yet, so nothing is assumed.
    case notConfirmed

    /// The one-word state shown beside a disabled sidebar row.
    var badge: String {
        switch self {
        case .notOnThisKeyboard: "Unavailable"
        case .notConfirmed: "Not confirmed"
        }
    }

    /// The explanatory copy for a route's detail pane — graceful, and specific
    /// about what happened rather than about versions.
    ///
    /// The copy names the surface (Combos, Behaviours), never "this route": the
    /// sidebar section is **Editor** and "Routes" is retired from user-facing copy
    /// (GLOSSARY.md).
    func explanation(for route: AppRoute) -> String {
        switch (self, route) {
        case (.notOnThisKeyboard, .combos):
            """
            This keyboard has no combos subsystem. Tempered asked it directly and the request \
            came back as not found — which is how a keyboard says a feature is absent. Nothing \
            is broken: your keymap is unaffected, and Combos needs the ZMK fork the Temper runs.
            """
        case (.notOnThisKeyboard, .behaviours):
            """
            This keyboard has no runtime behaviours. Tempered asked for the custom-behaviour \
            list and the request came back as not found, so Behaviours needs the ZMK fork the \
            Temper runs. Your keymap, including the behaviours it already binds, is unaffected.
            """
        case (.notConfirmed, .combos):
            """
            Tempered has not confirmed that this keyboard has combos yet. It asks when a session \
            connects, and Combos opens only once the keyboard answers that it does.
            """
        case (.notConfirmed, .behaviours):
            """
            Tempered has not confirmed that this keyboard has runtime behaviours yet. It asks when \
            a session connects, and Behaviours opens only once the keyboard answers that it does.
            """
        case (_, .keymap):
            // Keymap has no capability gate, so this is unreachable through
            // `RouteAvailability`; the string exists so the switch is total.
            "The keymap is always available."
        case (_, .keyboardTest):
            // Likewise unreachable: the Keyboard Test has no capability gate, and whether
            // its row exists at all is `KeyboardTestOffer`'s decision. Said honestly
            // rather than left to a placeholder.
            "The Keyboard Test reads this Mac's HID devices; no protocol capability gates it."
        }
    }
}

/// Which routes a session may open, derived from what the keyboard proved.
///
/// The whole point of ADR 0002 in one type: availability is a function of a
/// Capability Probe result, never of a firmware version, a device name, or a
/// persona. The Synthetic Device's stock persona disables Combos and Behaviours
/// because it answers `RPC_NOT_FOUND` to both probes — the same path a real stock
/// ZMK keyboard takes.
struct RouteAvailability: Equatable, Sendable {
    /// What the session probed. A fresh session has probed nothing, so nothing
    /// fork-only is open.
    var capabilities: ProbedCapabilities

    /// Whether the Keyboard Test exists in this session at all.
    ///
    /// The second gate, and the only route it applies to: capability decides whether a route
    /// *can* open on this keyboard, and the offer decides whether its row exists in this
    /// session. It is part of availability rather than a view's filter so that "may open" and
    /// "is drawn" cannot disagree — a route that is not offered is not enabled, and
    /// `enabledRoutes` stays the honest answer to "what can I open right now".
    var keyboardTest: KeyboardTestOffer

    init(
        capabilities: ProbedCapabilities = ProbedCapabilities(),
        keyboardTest: KeyboardTestOffer = .absentNoSession
    ) {
        self.capabilities = capabilities
        self.keyboardTest = keyboardTest
    }

    /// Whether this session draws a row for `route` at all.
    ///
    /// **The one place "which routes this session draws" is decided.** The sidebar's row list
    /// (`SidebarRoutes.draws`, `EditorSidebarSection.drawn`), its selectability
    /// (`SidebarRoutes.selected`), the detail pane
    /// (`RouteDetailView`) and this type's own `isEnabled` all read it, so they
    /// cannot drift into a row that draws but cannot be selected, a selection that
    /// survives into a session that no longer draws it, or a pane drawn for a route the sidebar
    /// does not offer.
    ///
    /// Every route is drawn from the moment its section exists; the Keyboard Test is the one
    /// exception, and it is drawn only where the session offers it (`KeyboardTestOffer`) —
    /// absent, not disabled, in Demo Mode and with no link, because there is no HID device to
    /// test and a row with a reason would imply the person could change something.
    func draws(_ route: AppRoute) -> Bool {
        route != .keyboardTest || keyboardTest.isOffered
    }

    /// Whether the route may open. Only `.supported` counts for a capability: one that
    /// was not probed is not supported. The Keyboard Test has no capability gate — it reads
    /// the platform's HID side instead (ADR 0004) — and is enabled exactly when this session
    /// draws it.
    func isEnabled(_ route: AppRoute) -> Bool {
        guard draws(route) else { return false }
        guard let capability = route.requiredCapability else { return true }
        return capabilities.supports(capability)
    }

    /// Why the route is closed, or `nil` when it is open.
    func unavailability(of route: AppRoute) -> RouteUnavailability? {
        guard let capability = route.requiredCapability else { return nil }
        switch capabilities.support(for: capability) {
        case .supported: return nil
        case .unsupported: return .notOnThisKeyboard
        case .unprobed: return .notConfirmed
        }
    }

    /// The routes that may open, in sidebar order.
    var enabledRoutes: [AppRoute] {
        AppRoute.allCases.filter(isEnabled)
    }

    /// The one sentence the sidebar shows when a route is closed, or `nil` when
    /// every route is open.
    ///
    /// A disabled row cannot be selected, so the reason has to be readable without
    /// clicking it. Short enough to wrap in a 210pt sidebar; each row's tooltip
    /// (`rowHelp(for:)`) carries the full explanation.
    var unavailableSummary: String? {
        let closed = AppRoute.allCases.compactMap { route -> (AppRoute, RouteUnavailability)? in
            guard let unavailability = unavailability(of: route) else { return nil }
            return (route, unavailability)
        }
        guard !closed.isEmpty else { return nil }

        let names = closed.map(\.0.title).joined(separator: " and ")
        if closed.contains(where: { $0.1 == .notConfirmed }) {
            return "\(names) open once the keyboard confirms it has them."
        }
        return "\(names) are not available: this keyboard answered not found."
    }

    /// The tooltip a route's sidebar row carries: the full explanation when it is
    /// closed, and one plain sentence when it is open.
    func rowHelp(for route: AppRoute) -> String {
        unavailability(of: route)?.explanation(for: route)
            ?? "\(route.title) is available on this keyboard."
    }
}
