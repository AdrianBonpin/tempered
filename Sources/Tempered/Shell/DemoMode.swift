import Foundation

/// A Synthetic Device the connect screen can start Demo Mode against.
///
/// Demo Mode is one feature with a persona dimension, not three demo modes: the
/// persona is what the Synthetic Device answers as, and the shell reads only
/// what the device proved (capabilities) or announced (lock state). Offering
/// more than one persona here is what makes the capability-driven routes and the
/// unlock flow reachable without hardware — and reachable in a UI test.
struct DemoDeviceOption: Identifiable, Equatable, Sendable {
    /// Stable identifier, used as the accessibility identifier's suffix.
    let id: String

    /// The label on the option.
    let title: String

    /// One line about what the option demonstrates.
    let detail: String

    /// The persona the Synthetic Device runs.
    let persona: SyntheticDevicePersona

    /// The Temper as it ships, unlocked — the default, because a first-run
    /// visitor wants to edit something, not to hunt for an unlock key.
    static let temper = DemoDeviceOption(
        id: "temper",
        title: "Temper",
        detail: "The ZMK fork the Temper runs: keymap, combos and runtime behaviours, unlocked.",
        persona: .temper
    )

    /// The same keyboard, freshly booted and locked — what a real session usually
    /// starts as, and the only way to see the unlock modal in Demo Mode.
    static let lockedTemper = DemoDeviceOption(
        id: "locked-temper",
        title: "Temper, freshly booted",
        detail: "The same keyboard with its lock engaged, so the studio_unlock flow can be walked through.",
        persona: .lockedTemper
    )

    /// A keyboard on stock ZMK Studio: both fork-only probes answer not found,
    /// which closes the Combos and Behaviours routes.
    static let stockUpstream = DemoDeviceOption(
        id: "stock-zmk",
        title: "Stock ZMK Studio",
        detail: "A keyboard without the fork's combos or runtime behaviours, to see the app degrade gracefully.",
        persona: .stockUpstream
    )

    /// Every option, in the order the connect screen lists them.
    static let all: [DemoDeviceOption] = [temper, lockedTemper, stockUpstream]
}
