import Foundation

/// What a combo is checked against before anything is written: the keyboard's
/// own bounds, plus the two millisecond rails this client owns.
///
/// ## Why this type exists at all
///
/// The firmware does **not** range-check a combo's `timeout_ms`,
/// `require_prior_idle_ms` or `layers`, does not look at `slow_release`, and
/// silently stores whatever arrived (`combo_from_proto` in
/// `app/src/studio/combo_subsystem.c` at the revision the Temper pins). The spec's
/// non-negotiable is that nothing invalid reaches the wire, so the check has to
/// live here — in a Foundation value a test can drive, not in a view and not in a
/// hope that the keyboard will complain.
///
/// The bounds are the keyboard's where the keyboard reports one (how many keys a
/// combo takes, how many keys it *is*), and this client's declared rails where the
/// protocol has none. Rails rather than "anything goes" because a nonsense number
/// is stored forever otherwise: a 90-second chord window does not make a slow
/// combo, it makes a keyboard that appears broken.
struct ComboBounds: Equatable, Sendable {
    /// How many key positions the Physical Layout has — the exclusive upper bound
    /// of a position, and so of a chord.
    let keyPositionCount: Int

    /// Every layer id `keymap.get_keymap` reported. A layer mask may only name
    /// these; zero means every layer and is always legal.
    let layerIDs: [UInt32]

    /// `max_keys_per_combo` from the keyboard — 4 on a Temper.
    let maxKeysPerCombo: Int

    /// `ZMK_COMBO_MAX_KEYS` (`app/include/zmk/combos.h`): the wire DTO's fixed
    /// `key_positions` array, which the RPC layer checks before anything else and
    /// which answers `INVALID_LOCATION` beyond. It is a protocol fact rather than a
    /// device setting, so it lives here; `TemperForkPool.comboKeyPositionLimit`
    /// models the same number, and a test pins the two together.
    static let wireKeyPositionCapacity = 16

    /// The chord window's rails, in milliseconds.
    ///
    /// `0` is allowed: it is a legal (unhelpfully tight) window the firmware honours,
    /// and refusing a number the keyboard will accept is not this client's place.
    /// The ceiling is the fork's own for the same quantity elsewhere — its hold-tap
    /// descriptor bounds `tapping_term_ms` to 0…5000 (`TemperForkPool`'s
    /// `TemperCustomBehaviourKind.holdTapFields`) — so the two millisecond fields in
    /// this client do not disagree about what a plausible timing is.
    static let timeoutMsRange: ClosedRange<Int32> = 0...5000

    /// Require-prior-idle's rails: **−1** means disabled and must never be clamped
    /// away, and the ceiling is the fork's `require_prior_idle_ms` bound (5000).
    static let requirePriorIdleMsRange: ClosedRange<Int32> = -1...5000

    /// The widest chord this keyboard accepts: its own `max_keys_per_combo`, capped
    /// by the wire array. A keyboard reporting more than the array can carry would
    /// otherwise be offered a length the encoder cannot produce.
    var maximumKeyCount: Int {
        min(maxKeysPerCombo, Self.wireKeyPositionCapacity)
    }

    /// The layer ids that can be set in a mask. A mask is 32 bits wide, so a
    /// keyboard numbering a layer 32 or above has an id no mask can name — nothing
    /// here can be validated against it, and pretending otherwise would refuse every
    /// mask on such a keyboard.
    var maskableLayerIDs: [UInt32] {
        layerIDs.filter { $0 < 32 }.sorted()
    }

    /// Every maskable layer, as a mask — the set a mask must be a subset of.
    var knownLayerMask: UInt32 {
        maskableLayerIDs.reduce(UInt32(0)) { $0 | (UInt32(1) << $1) }
    }

    /// The mask of exactly one layer.
    static func mask(ofLayer id: UInt32) -> UInt32 {
        id < 32 ? UInt32(1) << id : 0
    }

    /// A range as the form and its refusals spell it: `0…5000`, `−1…5000`.
    ///
    /// Typographic minus, because −1 is a *value* here (disabled) and not a
    /// subtraction, and a hyphen next to an en dash reads like a typo.
    static func describe(_ range: ClosedRange<Int32>) -> String {
        "\(spell(range.lowerBound))…\(spell(range.upperBound))"
    }

    /// One millisecond value as the form spells it.
    static func spell(_ value: Int32) -> String {
        value < 0 ? "−\(-value)" : "\(value)"
    }
}

/// One reason a combo may not be written, in the user's words and against the
/// field that carries it.
///
/// A field tag rather than a bare string, because the form shows the message
/// under the control it is about — the Behaviours route's `BehaviourFormIssue`
/// shape — and a message that has to be matched to a control by its text is a
/// message that will end up under the wrong one.
struct ComboIssue: Identifiable, Equatable, Sendable {
    /// Which part of a combo the issue is about.
    enum Field: String, Equatable, Sendable, CaseIterable {
        /// The key positions (the chord itself).
        case keyPositions

        /// The binding — a combo with no behaviour cannot exist on the wire.
        case binding

        /// `timeout_ms`.
        case timeoutMs

        /// `require_prior_idle_ms`.
        case requirePriorIdleMs

        /// The layer mask.
        case layers
    }

    let field: Field
    let message: String

    var id: String { field.rawValue }
}

/// The client's own opinion about a combo — the validation the firmware does not
/// do, written down once so a router, a form and a test cannot disagree.
///
/// Every rule names what the keyboard would otherwise store. Nothing here is
/// server-side: a rule that fires means no frame is written at all, which is
/// exactly what the ticket's "invalid parameters are refused with an explanation,
/// never written" is asking for.
enum ComboValidation {
    /// Everything wrong with `combo`, in field order, `[]` when it may be written.
    ///
    /// Order is the reading order of the form: the chord, its binding, then the
    /// three settings the firmware does not check.
    static func issues(in combo: ComboValue, bounds: ComboBounds) -> [ComboIssue] {
        chordIssues(in: combo, bounds: bounds)
            + timingIssues(in: combo)
            + layerIssues(in: combo, bounds: bounds)
    }

    /// The chord: at least one key, no more than the keyboard takes, every position
    /// on the layout.
    ///
    /// Duplicate positions are **not** refused. The firmware accepts them (each
    /// position is bounded, the set never is), no picker can produce one because a
    /// position is a toggle, and a rule against them would refuse to save a combo
    /// the keyboard already holds — blocking an edit of its timeout to punish a
    /// shape this client did not create.
    static func chordIssues(in combo: ComboValue, bounds: ComboBounds) -> [ComboIssue] {
        let positions = combo.keyPositions
        if positions.isEmpty {
            return [
                ComboIssue(
                    field: .keyPositions,
                    message: "A combo needs at least one key position: it fires when every key in it is held."
                )
            ]
        }

        var issues: [ComboIssue] = []
        let limit = bounds.maximumKeyCount
        if positions.count > limit {
            issues.append(
                ComboIssue(
                    field: .keyPositions,
                    message: "This keyboard's combos take at most \(limit) keys; \(positions.count) were chosen."
                )
            )
        }

        if let offLayout = positions.first(where: { $0 < 0 || $0 >= bounds.keyPositionCount }) {
            issues.append(
                ComboIssue(
                    field: .keyPositions,
                    message: bounds.keyPositionCount > 0
                        ? "Key position \(offLayout) is not on this keyboard's layout (0…\(bounds.keyPositionCount - 1))."
                        : "This keyboard reported no key positions, so no chord can be built."
                )
            )
        }

        return issues
    }

    /// The two millisecond fields, each against its rail.
    static func timingIssues(in combo: ComboValue) -> [ComboIssue] {
        var issues: [ComboIssue] = []
        if !ComboBounds.timeoutMsRange.contains(combo.timeoutMs) {
            issues.append(
                ComboIssue(
                    field: .timeoutMs,
                    message: """
                    The chord window must be \(ComboBounds.describe(ComboBounds.timeoutMsRange)) ms; \
                    \(ComboBounds.spell(combo.timeoutMs)) ms was given. The keyboard stores this field \
                    unchecked, so Tempered refuses it first.
                    """
                )
            )
        }
        if !ComboBounds.requirePriorIdleMsRange.contains(combo.requirePriorIdleMs) {
            issues.append(
                ComboIssue(
                    field: .requirePriorIdleMs,
                    message: """
                    Require prior idle must be \(ComboBounds.describe(ComboBounds.requirePriorIdleMsRange)) ms, \
                    where −1 means disabled; \(ComboBounds.spell(combo.requirePriorIdleMs)) ms was given.
                    """
                )
            )
        }
        return issues
    }

    /// The layer mask: zero is "all layers" and always legal; any other mask may
    /// only name layers the keymap reported.
    ///
    /// This is the rule that has to state **both** halves. "0 means all layers" is
    /// not the empty set, so a validator that required a set bit would refuse the
    /// most common combo there is; and a validator that accepted any mask would let
    /// a combo name a layer the keyboard does not have, which the firmware stores
    /// and then never fires.
    static func layerIssues(in combo: ComboValue, bounds: ComboBounds) -> [ComboIssue] {
        guard combo.layers != 0 else { return [] }
        let unknown = combo.layers & ~bounds.knownLayerMask
        guard unknown != 0 else { return [] }
        return [
            ComboIssue(
                field: .layers,
                message: """
                The layer mask names layers this keyboard does not have (mask \
                0x\(String(combo.layers, radix: 16, uppercase: true))). 0 means every layer; \
                any other mask may only name the \(bounds.maskableLayerIDs.count) layers the \
                keymap reported.
                """
            )
        ]
    }
}
