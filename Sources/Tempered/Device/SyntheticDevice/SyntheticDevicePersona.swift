/// How one Synthetic Device behaves: which of the two firmwares it answers as,
/// and whether it starts locked.
///
/// A persona is **composed**, not chosen from a fixed menu — a locked
/// stock-upstream device is a perfectly ordinary combination, and so is an
/// unlocked fork. The two dimensions are the ones the spec's seam names (spec
/// seam 3: "scriptable personas (Temper-fork, stock-upstream, locked)"); the
/// keymap, layout and behaviour table do not vary, because they are facts about
/// the keyboard rather than about the firmware's feature set.
///
/// The presets below exist for legibility in tests and Demo Mode, and are
/// nothing but two fields.
struct SyntheticDevicePersona: Sendable, Equatable {
    /// Which firmware the device answers as.
    enum Firmware: Sendable, Equatable {
        /// `danielsvane/zmk@customkeyboards` — the firmware the Temper runs.
        /// Answers the fork-only surface: the `combos` subsystem and the
        /// runtime-custom-behaviour RPCs.
        case temperFork

        /// Stock ZMK Studio. Those requests answer `RPC_NOT_FOUND`, which is the
        /// only signal a Capability Probe has (ADR 0002).
        case stockUpstream
    }

    var firmware: Firmware

    /// Whether the keyboard refuses writes until its `studio_unlock` gesture is
    /// done. A freshly booted keyboard is locked, so this is the state a real
    /// session usually starts in.
    var initialLockState: StudioLockState

    /// The Temper as it ships: the fork, unlocked, so a Demo Mode session can
    /// edit immediately.
    static let temper = SyntheticDevicePersona(
        firmware: .temperFork,
        initialLockState: .unlocked
    )

    /// The Temper as it ships, freshly booted: the fork, locked.
    static let lockedTemper = SyntheticDevicePersona(
        firmware: .temperFork,
        initialLockState: .locked
    )

    /// A keyboard on stock ZMK Studio: no combos, no runtime behaviours.
    static let stockUpstream = SyntheticDevicePersona(
        firmware: .stockUpstream,
        initialLockState: .unlocked
    )

    /// A stock keyboard that has not been unlocked.
    static let lockedStockUpstream = SyntheticDevicePersona(
        firmware: .stockUpstream,
        initialLockState: .locked
    )
}
