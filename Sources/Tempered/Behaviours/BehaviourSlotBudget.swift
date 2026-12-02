import Foundation

/// How many runtime-behaviour slots are left, per kind — the arithmetic the wire
/// does not do for the client.
///
/// `behaviors.get_custom_behaviors` reports `max` as **one total**
/// (`STRUCT_SECTION_COUNT(zmk_behavior_runtime_slot)` in the firmware) and lists
/// only *claimed* slots, each carrying its own `kind`. The partition — 8
/// hold-taps and 4 sticky keys on the Temper, one `runtime-*` pool dtsi each — is
/// **not** a wire field, so the client derives per-kind availability from the
/// reported total plus the claimed slots it can see.
///
/// The naive derivation, `free = max − claimed`, is wrong in the way that
/// matters: with eight hold-taps claimed it says four slots are free, and every
/// one of them is a sticky key, so the next hold-tap create would be refused with
/// `NO_SPACE` after the user had been told there was room. Counting per kind is
/// what keeps `NO_SPACE` from ever being a surprise (spec: "per-kind slot
/// counting from the total `max`").
///
/// ## Where the per-kind capacities come from
///
/// The client knows the fork's declared partition (`declaredPartition`, from the
/// two pool dtsi files) — and *checks it against the reported total* before
/// trusting it. A keyboard that reports a total the partition does not add up to
/// is a keyboard this client does not understand, and it says so rather than
/// guessing: `free(of:)` becomes `nil`, availability reads "capacity not
/// reported", and a create is offered only while the pool as a whole has room.
/// If such a keyboard then refuses one with `NO_SPACE`, `learningNoSpace(for:)`
/// records that kind's real capacity, so the refusal cannot repeat.
///
/// Foundation only, and a value type: the tests pin the arithmetic, the 8/4
/// split, the exhaustion case and the fallback without a device or a window.
///
/// ## The limitation this accepts, on purpose
///
/// The firmware reports **one total** and nothing per kind, so *any* per-kind
/// number in this client is an assumption: the declared 8/4 split is a constant
/// read out of the fork's own dtsi, and a split derived from the claimed slots
/// would be an assumption of the same size wearing a different hat (it would
/// call the pool's empty tail whatever kind was claimed first). Neither is a
/// fact from the keyboard, and pretending otherwise would be the version
/// guessing ADR 0002 forbids in another costume.
///
/// So the design does not claim to know: the **total** is the only number
/// checked against the device, the split is trusted only while it adds up to
/// that total, a keyboard that disagrees makes the per-kind number `nil`
/// ("capacity not reported") rather than wrong, and a `NO_SPACE` the client
/// did not predict is recorded as that kind's real capacity — the device
/// correcting the assumption, at most once per kind. What a user sees is the
/// worst case of that: a create offered while the pool has room at all, and a
/// refusal that cannot repeat once the keyboard has taught the client its
/// partition.
struct BehaviourSlotBudget: Equatable, Sendable {
    /// One kind's share of the declared pool, as the fork declares it.
    struct DeclaredKind: Equatable, Sendable {
        /// The devicetree family, e.g. `hold-tap`, exactly as the device names it.
        let kind: String

        /// How many spares the pool holds for it.
        let capacity: Int
    }

    /// One kind's share of the pool as this budget has it.
    struct Entry: Equatable, Sendable, Identifiable {
        /// The devicetree family, e.g. `hold-tap`, exactly as the device names it.
        let kind: String

        /// How many slots of this kind the pool holds, or `nil` when the client
        /// cannot tell (an unreconciled partition, or a kind it has never seen).
        let capacity: Int?

        /// How many of them are claimed, counted from the reported slots.
        let claimed: Int

        var id: String { kind }

        /// Slots of this kind that can still be claimed, or `nil` when unknown.
        var free: Int? {
            guard let capacity else { return nil }
            return max(0, capacity - claimed)
        }
    }

    /// The fork's declared partition of the runtime pool: `runtime_hold_tap.dtsi`
    /// holds eight `runtime-editable` spares and `runtime_sticky_key.dtsi` four,
    /// in `behaviors.dtsi` include order.
    ///
    /// Order matters twice: it is the order slots get their local ids in, and the
    /// order the route lists the kinds in. `SyntheticDeviceCustomBehaviourTests`
    /// pins the Synthetic Device's reply to the same split, so a client that
    /// drifts from the fixture — or a fixture that drifts from the fork — fails a
    /// test rather than a user's create.
    static let declaredPartition: [DeclaredKind] = [
        DeclaredKind(kind: "hold-tap", capacity: 8),
        DeclaredKind(kind: "sticky-key", capacity: 4),
    ]

    /// The partition this budget was built from.
    let partition: [DeclaredKind]

    /// The pool's total, as `get_custom_behaviors` reported it.
    let totalCapacity: Int

    /// One entry per kind: the declared kinds in order, then any claimed kind the
    /// client did not expect.
    let entries: [Entry]

    /// Capacities the client has *learned* from the device, by kind — the record
    /// of a `NO_SPACE` refusal, which is more authoritative than any declared
    /// partition.
    let learnedCapacities: [String: Int]

    /// Builds the budget from what the device reported.
    ///
    /// - Parameters:
    ///   - totalCapacity: `CustomBehaviors.max`.
    ///   - claimedKinds: one entry per claimed slot, carrying its `kind` — the
    ///     order does not matter, the count per kind does.
    ///   - learnedCapacities: capacities pinned by an earlier `NO_SPACE`.
    ///   - partition: the declared split, injectable so a test can prove the
    ///     unreconciled fallback without inventing a device.
    init(
        totalCapacity: Int,
        claimedKinds: [String],
        learnedCapacities: [String: Int] = [:],
        partition: [DeclaredKind] = BehaviourSlotBudget.declaredPartition
    ) {
        self.partition = partition
        self.totalCapacity = totalCapacity
        self.learnedCapacities = learnedCapacities

        let claimed = claimedKinds.reduce(into: [String: Int]()) { counts, kind in
            counts[kind, default: 0] += 1
        }

        // The declared partition is only trusted if it accounts for the whole
        // pool: half a partition would hand the user a number the keyboard does
        // not share.
        let partitionReconciles = partition.reduce(0) { $0 + $1.capacity } == totalCapacity

        var entries: [Entry] = partition.map { declared in
            Entry(
                kind: declared.kind,
                capacity: learnedCapacities[declared.kind]
                    ?? (partitionReconciles ? declared.capacity : nil),
                claimed: claimed[declared.kind] ?? 0
            )
        }
        // A claimed kind outside the declared partition is still shown: it takes
        // pool slots, so hiding it would make the totals lie. Its capacity is
        // only known if the device has told us.
        for kind in claimed.keys.sorted() where !partition.contains(where: { $0.kind == kind }) {
            entries.append(
                Entry(kind: kind, capacity: learnedCapacities[kind], claimed: claimed[kind] ?? 0)
            )
        }
        self.entries = entries
    }

    /// Slots claimed across every kind.
    var claimedTotal: Int {
        entries.reduce(0) { $0 + $1.claimed }
    }

    /// Slots still claimable across the whole pool — the figure that would be
    /// *wrong* on its own, and is reported only as context.
    var totalFree: Int {
        max(0, totalCapacity - claimedTotal)
    }

    /// Whether the declared partition accounted for the reported total.
    var isPartitionReconciled: Bool {
        partition.reduce(0) { $0 + $1.capacity } == totalCapacity
    }

    /// The kinds a create may be offered for, in pool order.
    var creatableKinds: [String] { partition.map(\.kind) }

    /// One kind's entry, or `nil` for a kind the pool does not have.
    func entry(for kind: String) -> Entry? {
        entries.first { $0.kind == kind }
    }

    /// Slots of `kind` that can still be claimed, or `nil` when the client
    /// cannot tell.
    func free(of kind: String) -> Int? {
        entry(for: kind)?.free
    }

    /// Whether a create of `kind` may be offered.
    ///
    /// `false` is the contract that matters: the route must never show a create
    /// the device is going to refuse. When the per-kind capacity is unknown, the
    /// honest answer is "only if the pool is not full" — and a refusal then pins
    /// the capacity (see `learningNoSpace(for:)`).
    ///
    /// A kind the pool does not *declare* is never creatable, however the total
    /// reads: nothing describes its schema, so no form could be rendered for it
    /// even if the keyboard had room.
    func canCreate(_ kind: String) -> Bool {
        guard let entry = entry(for: kind) else { return false }
        guard let free = entry.free else {
            return creatableKinds.contains(kind) && totalFree > 0
        }
        return free > 0
    }

    /// Records that the device refused a create of `kind` with `NO_SPACE`.
    ///
    /// The refusal *is* the capacity: no spare of that kind was left, so the
    /// claimed count is the whole of its share. Recording it turns "the keyboard
    /// refused once" into "the control is closed from now on".
    func learningNoSpace(for kind: String) -> BehaviourSlotBudget {
        var learned = learnedCapacities
        learned[kind] = entry(for: kind)?.claimed ?? 0
        return BehaviourSlotBudget(
            totalCapacity: totalCapacity,
            claimedKinds: entries.flatMap { entry in Array(repeating: entry.kind, count: entry.claimed) },
            learnedCapacities: learned,
            partition: partition
        )
    }

    /// One kind's availability as a sentence: "3 of 8 hold-tap slots free".
    ///
    /// The copy lives here, next to the arithmetic, so a test can pin the number
    /// the user reads against the number the arithmetic produced.
    func summary(for kind: String) -> String {
        guard let entry = entry(for: kind) else {
            return "This keyboard has no \(kind) slots."
        }
        guard let capacity = entry.capacity, let free = entry.free else {
            return "\(entry.claimed) \(kind) \(entry.claimed == 1 ? "slot" : "slots") claimed; this keyboard does not report how many it has."
        }
        let noun = capacity == 1 ? "slot" : "slots"
        return "\(free) of \(capacity) \(kind) \(noun) free"
    }

    /// The pool in one sentence, for the route's header.
    var totalSummary: String {
        "\(totalCapacity) runtime-behaviour \(totalCapacity == 1 ? "slot" : "slots") on this keyboard"
    }

    /// A name for a new instance of `kind`, derived from the kind alone so no
    /// behaviour family is named in code: `"Hold-Tap 1"`.
    func defaultName(for kind: String) -> String {
        let pretty = kind
            .split(separator: "-")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: "-")
        return "\(pretty) \(entry(for: kind).map { $0.claimed + 1 } ?? 1)"
    }
}
