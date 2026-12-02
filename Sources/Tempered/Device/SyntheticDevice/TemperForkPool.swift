import SwiftProtobuf

/// The two pools the Temper's firmware adds to ZMK Studio: the runtime combo
/// pool and the runtime custom-behaviour pool.
///
/// Everything here is transcribed from the fork the Temper runs
/// (`danielsvane/zmk@504adc5b`, the revision `temper-case-and-config/config/
/// west.yml` pins), not invented — a Synthetic Device that disagrees with the
/// firmware tests the wrong thing (spec seam 3). Each number carries the file it
/// came from, because the client derives limits from these answers and a
/// plausible-looking guess would teach tickets 15 and 16 a bound the keyboard
/// does not have.
///
/// ## What the Temper's own config declares
///
/// `temper-case-and-config` declares **no combos at all** (`config/temper.keymap`
/// has no `zmk,combos` node), and no runtime behaviours either; the pools exist
/// purely because the shield enables `CONFIG_ZMK_STUDIO`
/// (`boards/shields/temper/Kconfig.defconfig`), which makes
/// `ZMK_STUDIO_RPC` select both runtime-editing features, so their Kconfig
/// defaults are the effective configuration:
///
/// | Reported fact | Value | Source |
/// | --- | --- | --- |
/// | combo pool size (`max_combos`) | 64 | `app/Kconfig`, `ZMK_COMBO_MAX_COMBOS` default |
/// | keys per combo (`max_keys_per_combo`) | 4 | `ZMK_COMBO_MAX_KEYS_PER_COMBO_RUNTIME` default, and `MAX(0, 4)` because no devicetree combo widens it |
/// | runtime-behaviour slots (`max`) | 12 | `app/dts/behaviors/runtime_hold_tap.dtsi` (8) plus `runtime_sticky_key.dtsi` (4) |
/// | hold-tap / sticky-key split | 8 / 4 | the two pool dtsi files |
///
/// The pool partition is **not** a wire field: `behaviors.get_custom_behaviors`
/// reports `max` as one total (`STRUCT_SECTION_COUNT(zmk_behavior_runtime_slot)`)
/// and lists only *claimed* slots, each carrying its `kind`. Splitting the total
/// per kind is the client's arithmetic (ticket 16), which is why the device must
/// report the total and never a pre-split number.
enum TemperForkPool {}

// MARK: - Combos

extension TemperForkPool {
    /// `CONFIG_ZMK_COMBO_MAX_COMBOS`'s default: the number of pool slots.
    ///
    /// Slot indices are sparse: an absent index is an *empty slot*, not a
    /// present-and-empty one (glossary: **Slot**), because the firmware's
    /// `get_combos` skips (`-ENOENT`) any slot whose `combo_used` bit is clear
    /// (`app/src/studio/combo_subsystem.c`, `encode_combos`).
    static let comboCapacity: UInt32 = 64

    /// `CONFIG_ZMK_COMBO_MAX_KEYS_PER_COMBO_RUNTIME`'s default, which is also
    /// `zmk_combos_get_max_keys()` here: no devicetree combos exist, so the
    /// devicetree-derived maximum is 0 and `MAX(0, 4)` is 4 (`app/src/combo.c`).
    static let comboMaxKeys: UInt32 = 4

    /// `ZMK_COMBO_MAX_KEYS` (`app/include/zmk/combos.h`): the size of the wire
    /// DTO's fixed `key_positions` array, and the first bound the RPC layer
    /// checks. Distinct from `comboMaxKeys` on purpose — the firmware reports two
    /// different limits in two places and a combo rejected at one of them says
    /// so with the same code.
    static let comboKeyPositionLimit = 16
}

// MARK: - Custom behaviours

extension TemperForkPool {
    /// The kinds the Temper's pool holds, in the order `behaviors.dtsi` includes
    /// them, with the number of spare instances each contributes.
    ///
    /// The order matters: pool local ids are handed out in it, and
    /// `add_custom_behavior` claims the first free spare *of the requested kind*,
    /// so the ids a client ends up holding are grouped by kind rather than
    /// consecutive in claim order (three hold-taps then a sticky key are 15, 16,
    /// 17, 23).
    static let customBehaviourKinds: [TemperCustomBehaviourKind] = [.holdTap, .stickyKey]

    /// Every slot in the pool — the total `get_custom_behaviors` reports as
    /// `max`. 8 hold-taps and 4 sticky keys.
    static var customBehaviourCapacity: UInt32 {
        UInt32(customBehaviourKinds.reduce(0) { $0 + $1.spareCount })
    }
}

/// One behaviour family in the runtime pool, with the config schema the fork's
/// driver registers for it.
///
/// The schema is the driver's, field for field (`ht_fields`/`ht_descriptor` in
/// `app/src/behaviors/behavior_hold_tap.c`, `sk_fields`/`sk_descriptor` in
/// `behavior_sticky_key.c`), including display names and bounds, because ticket
/// 16 renders its forms from exactly these and validates against exactly these
/// floors. The device reports them; it does not invent them.
enum TemperCustomBehaviourKind: String, Sendable, CaseIterable {
    /// `zmk,behavior-hold-tap` — `#binding-cells = <2>` (hold, tap).
    case holdTap = "hold-tap"

    /// `zmk,behavior-sticky-key` — `#binding-cells = <1>`.
    case stickyKey = "sticky-key"

    /// How many spare instances the pool holds for this kind: the number of
    /// `runtime-editable` nodes in the kind's pool dtsi (8 for hold-tap, 4 for
    /// sticky-key).
    var spareCount: Int {
        switch self {
        case .holdTap: 8
        case .stickyKey: 4
        }
    }

    /// The devicetree `display-name` prefix of an unclaimed spare, which the
    /// firmware falls back to while a slot has no user-given name
    /// (`runtime_slot_display_name`).
    var spareNamePrefix: String {
        switch self {
        case .holdTap: "Spare Hold-Tap"
        case .stickyKey: "Spare Sticky Key"
        }
    }

    /// The editable config fields, in the order the driver's descriptor lists
    /// them — which is the order the response reports and the order a form
    /// renders in. Unknown keys are what the client sends that this list does not
    /// contain: the firmware skips them rather than refusing the request.
    var fields: [TemperConfigFieldDescriptor] {
        switch self {
        case .holdTap: Self.holdTapFields
        case .stickyKey: Self.stickyKeyFields
        }
    }

    /// The field with this key, or `nil` when the key belongs to no schema —
    /// which the firmware treats as "ignore me", never as an error.
    func field(_ key: String) -> TemperConfigFieldDescriptor? {
        fields.first { $0.key == key }
    }

    /// The metadata a *claimed* pool behaviour reports from
    /// `get_behavior_details`.
    ///
    /// The firmware derives it from the slot's wrapped sub-binding rather than
    /// from the slot itself (`hold_tap_parameter_metadata`,
    /// `sticky_key_parameter_domains`): both pool nodes wrap `&kp`, so a hold-tap
    /// takes a key usage in each cell and a sticky key takes one in the first and
    /// nothing in the second. That is how a client can display the sub-bindings a
    /// runtime behaviour is fixed to.
    var parameterMetadata: [Zmk_Behaviors_BehaviorBindingParametersSet] {
        switch self {
        case .holdTap:
            [
                .with {
                    $0.param1 = [TemperBehaviour.keyUsage]
                    $0.param2 = [TemperBehaviour.keyUsage]
                }
            ]
        case .stickyKey:
            [
                .with {
                    $0.param1 = [TemperBehaviour.keyUsage]
                    $0.param2 = []
                }
            ]
        }
    }

    /// `ht_fields` — tapping term, quick tap, prior-idle (with its −1 floor),
    /// flavor, and the two boolean switches, plus the trigger-position array.
    ///
    /// The `hold_trigger_key_positions` array is capped at
    /// `ZMK_BEHAVIOR_RUNTIME_POSITIONS_MAX` (32), which is the bound ticket 16's
    /// picker has to respect.
    private static let holdTapFields: [TemperConfigFieldDescriptor] = [
        .intRange(
            key: "tapping_term_ms",
            displayName: "Tapping term (ms)",
            defaultValue: 200,
            min: 0,
            max: 5000
        ),
        .intRange(
            key: "quick_tap_ms",
            displayName: "Quick tap (ms)",
            defaultValue: 0,
            min: 0,
            max: 5000
        ),
        // The −1 floor: `int_min = -1` in the driver's descriptor, and the pool
        // node seeds it to 0. -1 means "disabled", which is why the floor is not
        // 0 and why the client must not clamp it away (spec: client-side
        // validation "including the −1 floor on require_prior_idle_ms").
        .intRange(
            key: "require_prior_idle_ms",
            displayName: "Require prior idle (ms)",
            defaultValue: 0,
            min: -1,
            max: 5000
        ),
        .enumOptions(
            key: "flavor",
            displayName: "Flavor",
            names: ["hold-preferred", "balanced", "tap-preferred", "tap-unless-interrupted"],
            defaultValue: 1
        ),
        .bool(
            key: "hold_trigger_on_release",
            displayName: "Hold trigger on release",
            defaultValue: false
        ),
        .bool(key: "retro_tap", displayName: "Retro tap", defaultValue: false),
        .positions(
            key: "hold_trigger_key_positions",
            displayName: "Hold trigger key positions",
            max: 32
        ),
    ]

    /// `sk_fields` — release-after, quick release, lazy, ignore modifiers.
    private static let stickyKeyFields: [TemperConfigFieldDescriptor] = [
        .intRange(
            key: "release_after_ms",
            displayName: "Release after (ms)",
            defaultValue: 1000,
            min: 0,
            max: 5000
        ),
        .bool(key: "quick_release", displayName: "Quick release", defaultValue: false),
        .bool(key: "lazy", displayName: "Lazy", defaultValue: false),
        .bool(key: "ignore_modifiers", displayName: "Ignore modifiers", defaultValue: false),
    ]
}

/// One editable config field: the machine key a `set_custom_behavior` matches on,
/// the label a form shows, the schema the client renders, and the value an
/// unclaimed spare starts with.
struct TemperConfigFieldDescriptor: Sendable {
    let key: String
    let displayName: String
    let schema: Zmk_Behaviors_ConfigSchema
    let defaultValue: Zmk_Behaviors_ConfigValue

    static func intRange(
        key: String,
        displayName: String,
        defaultValue: Int32,
        min: Int32,
        max: Int32
    ) -> TemperConfigFieldDescriptor {
        TemperConfigFieldDescriptor(
            key: key,
            displayName: displayName,
            schema: .with {
                $0.intRange = .with {
                    $0.min = min
                    $0.max = max
                }
            },
            defaultValue: .with { $0.intValue = defaultValue }
        )
    }

    static func enumOptions(
        key: String,
        displayName: String,
        names: [String],
        defaultValue: UInt32
    ) -> TemperConfigFieldDescriptor {
        TemperConfigFieldDescriptor(
            key: key,
            displayName: displayName,
            schema: .with { $0.enumOptions = .with { $0.names = names } },
            defaultValue: .with { $0.enumValue = defaultValue }
        )
    }

    static func bool(
        key: String,
        displayName: String,
        defaultValue: Bool
    ) -> TemperConfigFieldDescriptor {
        TemperConfigFieldDescriptor(
            key: key,
            displayName: displayName,
            schema: .with { $0.boolSchema = Zmk_Behaviors_BoolSchema() },
            defaultValue: .with { $0.boolValue = defaultValue }
        )
    }

    static func positions(
        key: String,
        displayName: String,
        max: UInt32
    ) -> TemperConfigFieldDescriptor {
        TemperConfigFieldDescriptor(
            key: key,
            displayName: displayName,
            schema: .with { $0.positions = .with { $0.max = max } },
            defaultValue: .with { $0.positions = Zmk_Behaviors_KeyPositions() }
        )
    }

    /// Whether `value` is of this field's type and inside its schema — the
    /// firmware's `config_field_valid`, case for case.
    ///
    /// This is a *server-side* check in the firmware, which is worth stating
    /// plainly because it is the mirror image of the combo rules below: the
    /// firmware does not range-check a combo's `timeout_ms`, but it does
    /// range-check a runtime behaviour's config against the descriptor bounds.
    /// The device therefore enforces these and the client's own validation
    /// (ticket 16) is a form bound, not a substitute.
    func accepts(_ value: Zmk_Behaviors_ConfigValue) -> Bool {
        switch schema.s {
        case .intRange(let range)?:
            guard case .intValue(let v)? = value.v else { return false }
            return v >= range.min && v <= range.max

        case .enumOptions(let options)?:
            // Unsigned on the wire, so only the upper bound can be exceeded.
            guard case .enumValue(let index)? = value.v else { return false }
            return Int(index) < options.names.count

        case .boolSchema?:
            guard case .boolValue? = value.v else { return false }
            return true

        case .positions(let array)?:
            guard case .positions(let positions)? = value.v else { return false }
            return positions.positions.count <= Int(array.max)

        case .behaviorRef?, nil:
            // No pooled kind in this pin registers a behaviour-reference field
            // (the fork's descriptor comments say sub-binding editing arrives in a
            // later milestone), so nothing can legitimately arrive as one.
            return false
        }
    }
}

/// One slot of the runtime-behaviour pool: the identity, the kind it belongs to,
/// whether it is claimed, and its live config.
///
/// An **unclaimed** slot is a spare: it is hidden from `list_all_behaviors` and
/// `get_custom_behaviors`, exactly as `runtime_local_id_hidden` hides it in the
/// firmware, because it is not yet a behaviour anything can bind. Claiming it
/// (`add_custom_behavior`) is what makes it real.
struct TemperCustomBehaviourSlot: Sendable, Equatable {
    /// The behaviour `local_id` the protocol uses — stable for the life of the
    /// profile, because a claimed slot must stay the NVS key and the binding
    /// target.
    let id: UInt32

    let kind: TemperCustomBehaviourKind

    /// The devicetree `display-name` of the spare ("Spare Hold-Tap 3").
    let spareName: String

    /// Whether the slot has been claimed. A spare takes no bindings and does not
    /// appear in either list.
    var isClaimed = false

    /// The user-given name from `add_custom_behavior`/`set_custom_behavior`. Empty
    /// means "none given", and the firmware then reports the spare's
    /// devicetree name.
    var name = ""

    /// Live config by field key, seeded from the kind's defaults. A key absent
    /// here has never been written; the reported value then falls back to the
    /// default, which is what "omitted fields keep their DT defaults" means.
    var values: [String: Zmk_Behaviors_ConfigValue] = [:]

    /// The name both lists report.
    var displayName: String { name.isEmpty ? spareName : name }

    /// The slot as `get_custom_behaviors` and `add_custom_behavior` report it.
    ///
    /// Fields are emitted in descriptor order — the firmware iterates
    /// `desc->fields` — so a client can rely on a stable order rather than on a
    /// dictionary's.
    var proto: Zmk_Behaviors_CustomBehavior {
        .with {
            $0.id = id
            $0.displayName = displayName
            $0.kind = kind.rawValue
            $0.config = kind.fields.map { field in
                .with {
                    $0.key = field.key
                    $0.displayName = field.displayName
                    $0.value = values[field.key] ?? field.defaultValue
                    $0.schema = field.schema
                }
            }
        }
    }

    /// This slot's value for `field`.
    func value(for field: TemperConfigFieldDescriptor) -> Zmk_Behaviors_ConfigValue {
        values[field.key] ?? field.defaultValue
    }
}
