import Foundation
import SwiftProtobuf

/// One combo as this client holds it: the chord, the binding, and the three
/// fields the firmware stores without checking.
///
/// A value type with no protobuf in its signature, for the reason every other
/// document type here is one: the editor's decisions — is this inside the
/// keyboard's bounds, what does the layer mask mean, what does this chord read
/// as — are statements about one value that a unit test can build by hand, and a
/// view that paints it cannot grow protocol logic of its own.
///
/// ## The three unvalidated fields
///
/// `timeoutMs`, `requirePriorIdleMs`, `layers` and `slowRelease` are copied into
/// the firmware's slot **exactly as sent** (`combo_from_proto` assigns them and
/// `zmk_combos_set` never looks at them), so the only range-check they ever get
/// is this client's (`ComboValidation`). They are on this type rather than on the
/// draft because they are the combo: a combo with no timeout is not a combo.
struct ComboValue: Equatable, Sendable {
    /// The key **positions** the chord holds — indices into the Physical Layout,
    /// the same indices every layer's `bindings` uses. At least one, at most the
    /// keyboard's `max_keys_per_combo`.
    var keyPositions: [Int]

    /// What the chord does: a behaviour plus up to two parameters (glossary:
    /// **Binding**).
    var binding: BindingValue

    /// A **layer mask**; `0` means "every layer".
    ///
    /// Bit *n* is the layer whose id is *n*, which is the mask the wire carries
    /// (`zmk.combos.Combo.layers`) and the reading the Synthetic Device's own tests
    /// use when they call `0xFFFF_FFFF` "layers this keymap does not have". Zero is
    /// special and not "no layers": a combo with no layers would never fire, and
    /// the firmware treats zero as the unrestricted case.
    var layers: UInt32

    /// The chord window, in milliseconds: how long the firmware waits for every
    /// key of the combo to be held before it decides.
    var timeoutMs: Int32

    /// How long the keyboard must have been idle before this combo may fire, or
    /// **−1** for "disabled". The floor is −1 and not 0, exactly as the fork's own
    /// hold-tap descriptor declares the same field (`TemperForkPool`), so this
    /// client holds one opinion about the quantity rather than two.
    var requirePriorIdleMs: Int32

    /// Whether the keys are released in reverse order rather than together.
    var slowRelease: Bool

    /// The combo a new one starts as.
    ///
    /// The numbers are the firmware's devicetree defaults, not this client's taste:
    /// `zmk,combos`'s `timeout-ms` defaults to 50 and `require-prior-idle-ms` to 0
    /// (disabled), the layer mask to 0 (all layers), and slow release to off. A
    /// combo a user never tunes therefore behaves like a combo declared in a
    /// keymap file.
    static let standard = ComboValue(
        keyPositions: [],
        binding: BindingValue(behaviorID: 0, param1: 0, param2: 0),
        layers: 0,
        timeoutMs: 50,
        requirePriorIdleMs: 0,
        slowRelease: false
    )
}

// MARK: - Wire mapping

extension ComboValue {
    /// A combo exactly as the keyboard reported it.
    init(_ proto: Zmk_Combos_Combo) {
        self.init(
            keyPositions: proto.keyPositions.map(Int.init),
            binding: BindingValue(proto.binding),
            layers: proto.layers,
            timeoutMs: proto.timeoutMs,
            requirePriorIdleMs: proto.requirePriorIdleMs,
            slowRelease: proto.slowRelease
        )
    }

    /// The same combo as `set_combo`/`add_combo` carry it.
    var proto: Zmk_Combos_Combo {
        .with {
            $0.keyPositions = keyPositions.map(Int32.init)
            $0.binding = binding.proto
            $0.layers = layers
            $0.timeoutMs = timeoutMs
            $0.requirePriorIdleMs = requirePriorIdleMs
            $0.slowRelease = slowRelease
        }
    }

    /// The chord in words: "keys 0, 1" — positions, because a position is what the
    /// combo stores, and naming the keycap there would be a guess about a keymap
    /// this value does not hold.
    var chordSummary: String {
        keyPositions.isEmpty
            ? "no key positions"
            : "keys \(keyPositions.map(String.init).joined(separator: ", "))"
    }
}

/// One **Slot** of the combo pool: the index that identifies it, and the combo it
/// holds.
///
/// The index is the identity (glossary: *Slot* — "absent indices are empty slots,
/// not present-and-empty ones"). It is not a row number: the pool is sparse, a
/// `set_combo` can create a combo at any free index, and `add_combo` takes the
/// lowest free one — so a list that renumbered its rows would stop telling the
/// truth about which slot an edit lands in.
struct ComboSlot: Identifiable, Equatable, Sendable {
    /// The pool index — the NVS key and the argument every edit names.
    let index: UInt32

    /// What the slot holds.
    var combo: ComboValue

    var id: UInt32 { index }
}

/// The combo pool as the keyboard reports it: **sparse**, with its capacity.
///
/// The whole reason this type exists is that a gap must stay a gap. The firmware's
/// `encode_combos` skips every slot whose `combo_used` bit is clear, so
/// `get_combos` reports the *occupied* indices and nothing else; a client that
/// filled the holes — one row per index from 0 to the last one seen — would be
/// showing slots the keyboard does not have, and would make "how many combos do I
/// have" unanswerable from the list. So nothing here materialises a filler: the
/// slots are the device's entries, in the device's order, and the capacity is
/// reported separately.
struct ComboPool: Equatable, Sendable {
    /// The occupied slots, ordered by index. Never contains two entries for one
    /// index, and never contains an empty one.
    let slots: [ComboSlot]

    /// `max_combos`: how many slots the pool has in total, occupied ones included.
    let capacity: UInt32

    /// `max_keys_per_combo`: the widest chord this keyboard accepts.
    let maxKeysPerCombo: Int

    /// An empty pool of no capacity — what a session that has not read yet holds.
    static let empty = ComboPool(slots: [], capacity: 0, maxKeysPerCombo: 0)

    /// A pool from its parts: entries with duplicate indices collapse to the last
    /// one seen, and the order is the pool's own, so a caller cannot be handed a
    /// list that depends on the order a device happened to encode it in.
    init(slots: [ComboSlot], capacity: UInt32, maxKeysPerCombo: Int) {
        var byIndex: [UInt32: ComboValue] = [:]
        for slot in slots {
            byIndex[slot.index] = slot.combo
        }
        self.slots = byIndex
            .map { ComboSlot(index: $0.key, combo: $0.value) }
            .sorted { $0.index < $1.index }
        self.capacity = capacity
        self.maxKeysPerCombo = maxKeysPerCombo
    }

    /// The pool as `get_combos` reports it.
    init(_ proto: Zmk_Combos_Combos) {
        self.init(
            slots: proto.combos.map { ComboSlot(index: $0.index, combo: ComboValue($0.combo)) },
            capacity: proto.maxCombos,
            maxKeysPerCombo: Int(proto.maxKeysPerCombo)
        )
    }

    /// How many slots hold a combo.
    var count: Int { slots.count }

    /// Whether the keyboard holds no combos at all.
    var isEmpty: Bool { slots.isEmpty }

    /// Whether every slot is taken — the state in which a create must not be
    /// offered.
    var isFull: Bool { count >= Int(capacity) }

    /// How many slots are still empty.
    var freeSlotCount: Int { max(Int(capacity) - count, 0) }

    /// The occupied indices, in order — the slot identities, which is the list a
    /// reader needs to know which slot an edit will land in.
    var indices: [UInt32] { slots.map(\.index) }

    /// The occupied indices in one line: "0, 3, 10", or "none" for an empty pool.
    ///
    /// This is the sparse truth in one string: a gap shows up as a missing number
    /// rather than as an empty row, so a reader can see that slots 1 and 2 are free
    /// without the list inventing anything to say so.
    var indexSummary: String {
        slots.isEmpty ? "none" : indices.map(String.init).joined(separator: ", ")
    }

    /// Occupancy, in the keyboard's own numbers: "3 of 64 combo slots in use".
    var occupancy: String {
        "\(count) of \(capacity) combo slots in use"
    }

    /// The slot at `index`, or `nil` when that index is empty.
    func slot(at index: UInt32) -> ComboSlot? {
        slots.first { $0.index == index }
    }

    /// Whether `index` holds a combo.
    func contains(_ index: UInt32) -> Bool {
        slot(at: index) != nil
    }

    /// The lowest free index, or `nil` when the pool is full — what `add_combo`
    /// will claim, computed here so the route can say so before asking.
    var firstFreeIndex: UInt32? {
        guard !isFull else { return nil }
        let taken = Set(indices)
        return (0..<capacity).first { !taken.contains($0) }
    }
}
