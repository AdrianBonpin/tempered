/// How one Synthetic Device behaves: which of the two firmwares it answers as,
/// whether it starts locked, how faithfully a locked keyboard refuses, and
/// whether a lock change is announced.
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
/// The fourth is not a fifth dimension either: `LockAnnouncement` says whether the
/// change travels on the wire, which is what the app used to depend on completely.
/// It exists because every fixture announced, so no test could see the defect a
/// real keyboard showed (ticket 17 follow-up 1).
///
/// The presets below exist for legibility in tests and Demo Mode, and are
/// nothing but those four fields.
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

    /// Whether a lock change reaches a connected client as
    /// `core.lock_state_changed`.
    ///
    /// Not a fourth device dimension: the keyboard's state changes either way, and
    /// `core.get_lock_state` reports the truth either way. This is a fact about
    /// the announcement, and it exists because an announcement that never arrived
    /// cost a real session its whole unlock (ticket 17 follow-up 1: the modal stood
    /// for 240 seconds after the keyboard was unlocked, and a fresh handshake
    /// straight afterwards said `Unlocked`).
    ///
    /// Nothing could tell the two causes apart — the firmware not emitting the
    /// notification, or the link dropping it — so `.silent` models the observation
    /// itself: the state changes on the device and the client is told nothing.
    /// Every preset before this field existed means `.announces`, which is why
    /// every one of them could not reproduce the defect.
    var lockAnnouncement: LockAnnouncement = .announces

    /// The name this keyboard reports in `core.get_device_info` — its
    /// `CONFIG_ZMK_KEYBOARD_NAME`, byte for byte.
    ///
    /// The field exists because **which keyboard this is** is a device dimension of
    /// its own, and the one nobody had made a knob: every preset until now was the
    /// Temper's board, so a fixture could not report a name a client would fail to
    /// recognise. Ticket 18's recognition keys on this string, so a test that a stock
    /// keyboard gets *no* Temper profile needs a device that reports someone else's
    /// name — which is what `.otherKeyboard` is.
    ///
    /// The default keeps every preset that existed before this field meaning what it
    /// meant: the Temper's `RanTemper`.
    var reportedName: String = TemperProfile.deviceName

    /// How a lock change travels.
    enum LockAnnouncement: Sendable, Equatable {
        /// The firmware's own behaviour: `core.lock_state_changed` goes out on the
        /// wire, and a client that reads its lock state updates needs no poll.
        case announces

        /// The change happens and nothing is emitted. The client only learns about
        /// it by asking `core.get_lock_state` again — which is legal while locked,
        /// because it is one of the three unsecured tags.
        case silent
    }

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

    /// The Temper as a real session met it on hardware: the fork, freshly booted
    /// and locked, refusing every secured tag — **and changing its lock state
    /// without announcing it**.
    ///
    /// This is the device that broke a live session (ticket 17 follow-up 1) and
    /// the only fixture that can: every other persona in this file announces, so a
    /// client that only listened to `lock_state_changed` passed all of them while
    /// failing the owner's keyboard. Pair it with a session that re-reads
    /// `core.get_lock_state`.
    static let silentLockTemper = SyntheticDevicePersona(
        firmware: .temperFork,
        initialLockState: .locked,
        lockGate: .securedHandlers,
        lockAnnouncement: .silent
    )

    /// A stock keyboard that has not been unlocked.
    static let lockedStockUpstream = SyntheticDevicePersona(
        firmware: .stockUpstream,
        initialLockState: .locked
    )

    /// **Someone else's keyboard**: stock ZMK Studio, and a name that is not the
    /// Temper's.
    ///
    /// Every other preset here is the Temper's board — `.stockUpstream` included,
    /// which is the same hardware running stock ZMK firmware, and so still reports
    /// `RanTemper` and still recognises (ticket 18's profile is a fact about the
    /// keyboard, not about its firmware). This one is the negative case: a board with
    /// its own name, which must get no Temper profile, no bundled layout and no Temper
    /// picker defaults, while the upstream Studio surface stays answerable.
    static let otherKeyboard = SyntheticDevicePersona(
        firmware: .stockUpstream,
        initialLockState: .unlocked,
        reportedName: "Lucky65"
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
