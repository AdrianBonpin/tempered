/// How one Synthetic Device behaves: which of the two firmwares it answers as,
/// whether it starts locked, and how faithfully a locked keyboard refuses.
///
/// A persona is **composed**, not chosen from a fixed menu — a locked
/// stock-upstream device is a perfectly ordinary combination, and so is an
/// unlocked fork. The two device dimensions are the ones the spec's seam names
/// (spec seam 3: "scriptable personas (Temper-fork, stock-upstream, locked)");
/// the keymap, layout and behaviour table do not vary, because they are facts
/// about the keyboard rather than about the firmware's feature set.
///
/// The third field is not a fourth device dimension: it is how *faithfully* the
/// fixture models a locked keyboard, and it exists because ticket 07 modelled the
/// lock gate as "writes are refused, reads always answer" — a simplification that
/// hid a real client defect. `LockGate` says which rule the device enforces.
///
/// The presets below exist for legibility in tests and Demo Mode, and are
/// nothing but three fields.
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

    /// Which requests a locked keyboard refuses.
    ///
    /// The two options are not two opinions about the same keyboard: one is the
    /// firmware's own rule, and the other is this fixture's long-standing
    /// simplification, kept because ticket 07's tests pin it and because an
    /// "unlocked reads" device is still a legal scripted peer.
    enum LockGate: Sendable, Equatable {
        /// A locked keyboard refuses **writes** and answers every read.
        ///
        /// Ticket 07's simplification, and what every preset below except the
        /// `faithful` pair uses. It is not what ZMK does.
        case writesOnly

        /// A locked keyboard refuses every request whose handler is tagged
        /// `ZMK_STUDIO_RPC_HANDLER_SECURED`, and answers the three unsecured
        /// ones.
        ///
        /// The firmware's rule (`app/src/studio/rpc.c` at the revision
        /// `temper-case-and-config/config/west.yml` pins): the check runs before
        /// the handler, so a secured tag answers `UNLOCK_REQUIRED` even when the
        /// subsystem does not exist at all. Unsecured means exactly
        /// `core.get_device_info`, `core.get_lock_state` and
        /// `behaviors.list_all_behaviors`; **every** keymap and combos handler is
        /// secured, so a locked Temper refuses `get_keymap` and `get_combos` too.
        case securedHandlers
    }

    var firmware: Firmware

    /// Whether the keyboard refuses writes until its `studio_unlock` gesture is
    /// done. A freshly booted keyboard is locked, so this is the state a real
    /// session usually starts in.
    var initialLockState: StudioLockState

    /// What a locked keyboard refuses. Defaults to ticket 07's simplification,
    /// so a persona written before this field existed means what it meant then.
    var lockGate: LockGate = .writesOnly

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

    /// The Temper answered through the firmware's own SECURED gate, unlocked:
    /// the same device on the wire as `.temper`, because the gate only bites
    /// while locked. Present so the *other* half of the gate is testable.
    static let faithfulTemper = SyntheticDevicePersona(
        firmware: .temperFork,
        initialLockState: .unlocked,
        lockGate: .securedHandlers
    )

    /// The Temper as a real session meets it: the fork, freshly booted and
    /// locked, refusing every secured tag — the whole keymap and combos surface
    /// included, and answering only device info, lock state and
    /// `list_all_behaviors`.
    ///
    /// This is the persona a locked connect sequence is proved against. Demo Mode
    /// keeps `.temper`.
    static let faithfulLockedTemper = SyntheticDevicePersona(
        firmware: .temperFork,
        initialLockState: .locked,
        lockGate: .securedHandlers
    )
}
