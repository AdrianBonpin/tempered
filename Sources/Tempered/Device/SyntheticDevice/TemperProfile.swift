import Foundation
import SwiftProtobuf

/// The Temper profile: everything a Synthetic Device reports that is a fact
/// about the keyboard rather than a session.
///
/// The device name, the keymap, the behaviour table and the layer bounds are
/// transcribed from the Temper firmware, not invented, because a Synthetic
/// Device that disagrees with the firmware tests the wrong thing (spec seam 3:
/// "its own fidelity is tested against recorded protocol expectations").
///
/// | Reported fact | Source |
/// | --- | --- |
/// | device name `RanTemper` | `boards/shields/temper/Kconfig.defconfig`, `CONFIG_ZMK_KEYBOARD_NAME` |
/// | 36 key positions | `firmware/temper.dtsi`, `matrix_transform0` |
/// | the Physical Layout | `TemperLayout.physicalLayout`, generated from the same dtsi |
/// | layer names, bindings | `config/temper.keymap` |
/// | 4 free layers | the four `status = "reserved"` nodes in the same keymap |
///
/// Bindings are named the way the devicetree names them (`&kp Q`,
/// `&mt LEFT_GUI A`, `&lt 1 ESCAPE`) so the table below can be read against the
/// firmware's own keymap line by line — with two deliberate exceptions, both on
/// the `NAV` layer: `&bspc_del` (a `zmk,behavior-mod-morph`:
/// Shift+Backspace → Delete) and `&super_bspc` (Shift+Backspace → Cmd+Backspace)
/// are stored as their primary `&kp BACKSPACE`, because this profile's behaviour
/// table has no mod-morph entry to name them with and a mod-morph binding carries
/// no cells of its own. Every other cell is the keymap's.
enum TemperProfile {
    /// What `core.get_device_info` reports — the firmware's keyboard name, which is
    /// what connect-time Temper recognition (ticket 18) matches on. Read from the
    /// profile that does the recognising, so the fixture and the rule cannot drift:
    /// `DeviceProfile.KeyboardModel.temper` is the single definition of the string.
    static var deviceName: String { DeviceProfile.KeyboardModel.temper.reportedName }

    /// The `serial_number` bytes a keyboard sends: on real hardware a hardware
    /// id, stable for the life of the board. A Synthetic Device has no board, so
    /// it reports a fixed, obviously synthetic id rather than nothing — the
    /// field is populated so a client that reads it is not surprised by absence.
    static let serialNumber = Data("TMPR-SYNTH-0001".utf8)

    /// Key positions in one layer: the 10 × 4 matrix with a 36-entry `RC()` map.
    static let keyPositionCount = TemperLayout.keys.count

    /// `CONFIG_ZMK_KEYMAP_LAYER_NAME_MAX_LEN`'s default, which is what bounds
    /// `set_layer_props` names.
    static let maxLayerNameLength: UInt32 = 32

    /// The layer slots the devicetree declares beyond the seven it binds: the
    /// **Reserved Layers** that make runtime layer creation possible. Their slot
    /// ids are fixed by the devicetree, and they are what `available_layers`
    /// counts.
    static let reservedLayerIDs: [UInt32] = [7, 8, 9, 10]

    /// Every declared layer slot: seven bound layers plus four reserved.
    static let declaredLayerCount = 11

    /// The one Physical Layout the firmware declares, already in the shape the
    /// protocol reports and ready to compare against what the device sends.
    static var physicalLayouts: Zmk_Keymap_PhysicalLayouts {
        .with {
            $0.activeLayoutIndex = 0
            $0.layouts = [TemperLayout.physicalLayout]
        }
    }

    /// The behaviour table, in the order the device hands out ids.
    static let behaviours = TemperBehaviour.allCases

    /// Whether `localID` names a behaviour this keyboard knows.
    ///
    /// Two sources, because a binding may target either: the built-in table, and
    /// the runtime pool's twelve slots. The pool's devices are in the firmware's
    /// local-id map from boot — `zmk_behavior_find_behavior_name_from_local_id`
    /// does not care whether a spare has been claimed — so a keymap or combo that
    /// quotes a pool id resolves, and one that quotes nothing this keyboard has
    /// does not.
    static func isKnownBehaviour(localID: Int32) -> Bool {
        guard localID >= 0 else { return false }
        let id = UInt32(localID)
        if TemperBehaviour(rawValue: id) != nil { return true }
        let poolIDs = customBehaviourLocalIDs
        return poolIDs.contains(id)
    }

    /// The local ids the runtime pool occupies: `spareCount` per kind, in
    /// `TemperForkPool.customBehaviourKinds` order, following the built-in table.
    static var customBehaviourLocalIDs: [UInt32] {
        let first = (behaviours.map(\.localID).max() ?? 0) + 1
        return (0..<TemperForkPool.customBehaviourCapacity).map { first + $0 }
    }

    /// The bindings a newly created layer starts with: `&none` everywhere, which
    /// is what a layer that has just claimed a Reserved Layer holds.
    static let reservedLayerBindings = Array(
        repeating: TemperBinding.none.proto,
        count: keyPositionCount
    )

    /// The keymap the firmware's `config/temper.keymap` declares, layer by layer.
    static func stockLayers() -> [TemperLayer] {
        [
            TemperLayer(id: 0, name: "KEY", bindings: baseLayer.map(\.proto)),
            TemperLayer(id: 1, name: "CTL", bindings: controlLayer.map(\.proto)),
            TemperLayer(id: 2, name: "NAV", bindings: navigationLayer.map(\.proto)),
            TemperLayer(id: 3, name: "NUM", bindings: numberLayer.map(\.proto)),
            TemperLayer(id: 4, name: "FUN", bindings: functionLayer.map(\.proto)),
            TemperLayer(id: 5, name: "FPS", bindings: gamingLayer.map(\.proto)),
            TemperLayer(id: 6, name: "FRG", bindings: gamingUpperLayer.map(\.proto)),
        ]
    }

    // MARK: - The default keymap
    //
    // One `bindings` array per layer, 36 entries each, in key-position order:
    // three rows of ten, then six thumbs. The line breaks follow the firmware
    // keymap's rows, so a reader can hold the two side by side.

    /// `BASE` — QWERTY with home-row mod-taps, and layer-taps on the thumbs.
    static let baseLayer: [TemperBinding] = [
        .kp(.q), .kp(.w), .kp(.e), .kp(.r), .kp(.t),
        .kp(.y), .kp(.u), .kp(.i), .kp(.o), .mt(.backslash, .p),

        .mt(.leftGui, .a), .mt(.leftAlt, .s), .mt(.leftControl, .d), .mt(.leftShift, .f), .kp(.g),
        .kp(.h), .mt(.rightShift, .j), .mt(.rightControl, .k), .mt(.rightAlt, .l), .mt(.rightGui, .semicolon),

        .kp(.z), .kp(.x), .kp(.c), .kp(.v), .kp(.b),
        .kp(.n), .kp(.m), .kp(.comma), .kp(.period), .mt(.slash, .apostrophe),

        .lt(1, .escape), .lt(2, .tab), .kp(.space),
        .kp(.enter), .lt(3, .backspace), .lt(4, .delete),
    ]

    /// `MISC` — the unlock gesture, host and power controls, media keys.
    static let controlLayer: [TemperBinding] = [
        .studioUnlock, .none, .none, .none, .none,
        .out(.toggle), .bt(.clear), .bt(.select, 0), .bt(.select, 1), .bt(.select, 2),

        .kp(.leftGui), .kp(.leftAlt), .kp(.leftControl), .kp(.leftShift), .none,
        .kp(.playPause), .kp(.brightnessDown), .kp(.volumeDown), .kp(.volumeUp), .kp(.brightnessUp),

        .none, .none, .none, .none, .none,
        .tog(5), .none, .none, .none, .none,

        .none, .none, .none,
        .none, .none, .none,
    ]

    /// `NAV` — modifiers, navigation and editing.
    static let navigationLayer: [TemperBinding] = [
        .studioUnlock, .none, .none, .none, .none,
        .none, .none, .none, .none, .none,

        .kp(.leftGui), .kp(.leftAlt), .kp(.leftControl), .kp(.leftShift), .none,
        .kp(.capsLock), .kp(.left), .kp(.down), .kp(.up), .kp(.right),

        .none, .none, .none, .none, .kp(.backspace),
        .kp(.insert), .kp(.home), .kp(.pageDown), .kp(.pageUp), .kp(.end),

        .none, .none, .none,
        .kp(.enter), .kp(.backspace), .kp(.delete),
    ]

    /// `NUM` — digits around the left hand, punctuation around the right.
    static let numberLayer: [TemperBinding] = [
        .kp(.grave), .kp(.n1), .kp(.n2), .kp(.n3), .kp(.minus),
        .none, .none, .none, .none, .none,

        .kp(.leftBracket), .kp(.n4), .kp(.n5), .kp(.n6), .kp(.equal),
        .none, .kp(.rightShift), .kp(.rightControl), .kp(.rightAlt), .kp(.rightGui),

        .kp(.rightBracket), .kp(.n7), .kp(.n8), .kp(.n9), .kp(.n0),
        .none, .none, .none, .none, .none,

        .none, .none, .none,
        .none, .none, .none,
    ]

    /// `FUN` — function keys and editing, with the escapes on the thumbs.
    static let functionLayer: [TemperBinding] = [
        .kp(.f1), .kp(.f2), .kp(.f3), .kp(.f4), .kp(.f5),
        .none, .none, .none, .none, .none,

        .kp(.f6), .kp(.f7), .kp(.f8), .kp(.f9), .kp(.f10),
        .none, .kp(.rightShift), .kp(.rightControl), .kp(.rightAlt), .kp(.rightGui),

        .kp(.f11), .kp(.f12), .kp(.printScreen), .kp(.scrollLock), .kp(.pause),
        .none, .none, .none, .none, .none,

        .kp(.escape), .kp(.tab), .kp(.space),
        .none, .none, .none,
    ]

    /// `FPS` — a game-friendly layer with the modifier row on the left hand.
    static let gamingLayer: [TemperBinding] = [
        .kp(.tab), .kp(.q), .kp(.w), .kp(.e), .kp(.r),
        .mt(.t, .y), .kp(.u), .kp(.i), .kp(.o), .kp(.p),

        .kp(.leftShift), .kp(.a), .kp(.s), .kp(.d), .kp(.f),
        .mt(.g, .h), .kp(.j), .kp(.k), .kp(.l), .kp(.semicolon),

        .kp(.leftControl), .kp(.z), .kp(.x), .kp(.c), .kp(.v),
        .mt(.b, .n), .kp(.m), .kp(.comma), .kp(.period), .kp(.apostrophe),

        .kp(.leftAlt), .mo(6), .kp(.space),
        .kp(.enter), .kp(.backspace), .kp(.rightGui),
    ]

    /// `FPS_UPPER` — the few keys the gaming layer overrides, transparent
    /// everywhere else.
    static let gamingUpperLayer: [TemperBinding] = [
        .kp(.escape), .kp(.n1), .trans, .kp(.n2), .kp(.n3),
        .trans, .trans, .trans, .trans, .trans,

        .trans, .trans, .trans, .trans, .kp(.n4),
        .trans, .trans, .trans, .trans, .trans,

        .trans, .trans, .trans, .kp(.b), .kp(.g),
        .trans, .trans, .trans, .trans, .trans,

        .trans, .trans, .trans,
        .trans, .trans, .trans,
    ]
}

/// One layer of the default keymap, in the shape the device edits it.
struct TemperLayer: Sendable, Equatable {
    /// The layer's stable identity: its keymap slot in the devicetree, which is
    /// also the `layer_id` the protocol's layer RPCs take.
    var id: UInt32

    /// `display-name`, which `set_layer_props` edits. Empty for a layer created
    /// at runtime until it is named.
    var name: String

    /// One binding per key position, in position order.
    var bindings: [Zmk_Keymap_BehaviorBinding]

    /// The protocol's view of this layer.
    var proto: Zmk_Keymap_Layer {
        .with {
            $0.id = id
            $0.name = name
            $0.bindings = bindings
        }
    }
}

/// One binding in the default keymap, written the way the firmware writes it.
///
/// A behaviour plus up to two parameters — the glossary's **Binding**, never a
/// bare keycode: `&kp` is a behaviour whose parameter happens to be a keycode,
/// and `&mt` is a different behaviour with two.
struct TemperBinding: Sendable {
    let behaviour: TemperBehaviour
    let param1: UInt32
    let param2: UInt32

    /// The binding as the protocol carries it.
    var proto: Zmk_Keymap_BehaviorBinding {
        .with {
            $0.behaviorID = Int32(behaviour.localID)
            $0.param1 = param1
            $0.param2 = param2
        }
    }

    // The constructors below are named after the devicetree's behaviour nodes,
    // so the layer tables read like `temper.keymap`.

    /// `&kp KEYCODE`.
    static func kp(_ usage: Keycode) -> TemperBinding {
        TemperBinding(behaviour: .keyPress, param1: usage.rawValue, param2: 0)
    }

    /// `&mo LAYER`.
    static func mo(_ layer: UInt32) -> TemperBinding {
        TemperBinding(behaviour: .momentaryLayer, param1: layer, param2: 0)
    }

    /// `&tog LAYER`.
    static func tog(_ layer: UInt32) -> TemperBinding {
        TemperBinding(behaviour: .toggleLayer, param1: layer, param2: 0)
    }

    /// `&to LAYER`.
    static func to(_ layer: UInt32) -> TemperBinding {
        TemperBinding(behaviour: .toLayer, param1: layer, param2: 0)
    }

    /// `&sl LAYER`.
    static func sl(_ layer: UInt32) -> TemperBinding {
        TemperBinding(behaviour: .stickyLayer, param1: layer, param2: 0)
    }

    /// `&lt LAYER KEYCODE`.
    static func lt(_ layer: UInt32, _ usage: Keycode) -> TemperBinding {
        TemperBinding(behaviour: .layerTap, param1: layer, param2: usage.rawValue)
    }

    /// `&mt MODIFIER KEYCODE`.
    static func mt(_ modifier: Keycode, _ usage: Keycode) -> TemperBinding {
        TemperBinding(behaviour: .modTap, param1: modifier.rawValue, param2: usage.rawValue)
    }

    /// `&sk KEYCODE`.
    static func sk(_ usage: Keycode) -> TemperBinding {
        TemperBinding(behaviour: .stickyKey, param1: usage.rawValue, param2: 0)
    }

    /// `&bt COMMAND` or `&bt BT_SEL PROFILE`.
    static func bt(_ command: BluetoothCommand, _ profile: UInt32 = 0) -> TemperBinding {
        TemperBinding(behaviour: .bluetooth, param1: command.rawValue, param2: profile)
    }

    /// `&out COMMAND`.
    static func out(_ command: OutputCommand) -> TemperBinding {
        TemperBinding(behaviour: .output, param1: command.rawValue, param2: 0)
    }

    /// `&studio_unlock`.
    static let studioUnlock = TemperBinding(behaviour: .studioUnlock, param1: 0, param2: 0)

    /// `&sys_reset`.
    static let sysReset = TemperBinding(behaviour: .sysReset, param1: 0, param2: 0)

    /// `&bootloader`.
    static let bootloader = TemperBinding(behaviour: .bootloader, param1: 0, param2: 0)

    /// `&none` — a key that does nothing.
    static let none = TemperBinding(behaviour: .none, param1: 0, param2: 0)

    /// `&trans` — a key that defers to the layer below.
    static let trans = TemperBinding(behaviour: .transparent, param1: 0, param2: 0)
}

/// One behaviour of the Temper profile, with the metadata the Behaviour Picker
/// is built from.
///
/// Ids are the behaviour's `local_id` on the wire: stable for the life of the
/// profile, handed out in devicetree order. `list_all_behaviors` reports them
/// and `get_behavior_details` describes one.
///
/// Parameter metadata follows the firmware's
/// `behavior_parameter_value_metadata` shapes as the protos carry them: a HID usage
/// (with the bounds that separate the keyboard page from the consumer page), a layer
/// id, or a bounded integer range. `&bt` is the one behaviour here that reports
/// **two alternative sets** and per-value names, because that is what
/// `behavior_bt.c` sends — a Synthetic Device that disagreed would make the
/// alternatives, and the choice grid they feed, untestable.
///
enum TemperBehaviour: UInt32, Sendable, CaseIterable {
    case keyPress = 0
    case none = 1
    case transparent = 2
    case momentaryLayer = 3
    case toggleLayer = 4
    case toLayer = 5
    case layerTap = 6
    case modTap = 7
    case stickyKey = 8
    case stickyLayer = 9
    case bluetooth = 10
    case output = 11
    case studioUnlock = 12
    case sysReset = 13
    case bootloader = 14

    /// The `local_id` the protocol uses.
    var localID: UInt32 { rawValue }

    /// The label the Behaviour Picker shows.
    var displayName: String {
        switch self {
        case .keyPress: "Key Press"
        case .none: "None"
        case .transparent: "Transparent"
        case .momentaryLayer: "Momentary Layer"
        case .toggleLayer: "Toggle Layer"
        case .toLayer: "To Layer"
        case .layerTap: "Layer Tap"
        case .modTap: "Mod Tap"
        case .stickyKey: "Sticky Key"
        case .stickyLayer: "Sticky Layer"
        case .bluetooth: "Bluetooth"
        case .output: "Output Selection"
        case .studioUnlock: "Studio Unlock"
        case .sysReset: "Reset"
        case .bootloader: "Bootloader"
        }
    }

    /// `get_behavior_details`'s `metadata`: the parameter **sets** that describe what
    /// each of the binding's two parameters may hold, in the order the firmware reports
    /// them. An empty list means the binding takes no such parameter.
    ///
    /// `&bt` reports two, and that is not a detail to tidy away: the firmware's
    /// `no_args_set` (four commands, no profile) and `profile_index_metadata_set` (the
    /// two commands that take a profile, and the profile itself) are **alternatives**,
    /// and ZMK accepts a binding that either one admits. A client that read only the
    /// first could not offer Select Profile at all. The values carry the names
    /// `behavior_bt.c` gives them, because the firmware sends them.
    var metadata: [Zmk_Behaviors_BehaviorBindingParametersSet] {
        switch self {
        case .bluetooth:
            return [
                // `no_args_set`.
                .with {
                    $0.param1 = [
                        Self.bluetoothValue(.clear, "Clear Selected Profile"),
                        Self.bluetoothValue(.next, "Next Profile"),
                        Self.bluetoothValue(.previous, "Previous Profile"),
                        Self.bluetoothValue(.clearAll, "Clear All Profiles"),
                    ]
                },
                // `profile_index_metadata_set`.
                .with {
                    $0.param1 = [
                        Self.bluetoothValue(.select, "Select Profile"),
                        Self.bluetoothValue(.disconnect, "Disconnect Profile"),
                    ]
                    $0.param2 = [
                        .with {
                            $0.name = "Profile"
                            $0.range = .with {
                                $0.min = 0
                                $0.max = Int32(BluetoothCommand.profileCount)
                            }
                        },
                    ]
                },
            ]
        case .keyPress, .none, .transparent, .studioUnlock, .sysReset, .bootloader,
             .momentaryLayer, .toggleLayer, .toLayer, .stickyLayer, .layerTap, .modTap,
             .stickyKey, .output:
            let (param1, param2) = parameters
            return [
                .with {
                    $0.param1 = param1
                    $0.param2 = param2
                }
            ]
        }
    }

    /// One `&bt` command as its set describes it: a constant with the name the firmware
    /// gave that value.
    private static func bluetoothValue(
        _ command: BluetoothCommand,
        _ name: String
    ) -> Zmk_Behaviors_BehaviorParameterValueDescription {
        .with {
            $0.name = name
            $0.constant = command.rawValue
        }
    }

    private var parameters: (
        [Zmk_Behaviors_BehaviorParameterValueDescription],
        [Zmk_Behaviors_BehaviorParameterValueDescription]
    ) {
        switch self {
        case .keyPress:
            ([Self.keyUsage], [])
        case .none, .transparent, .studioUnlock, .sysReset, .bootloader:
            ([], [])
        case .momentaryLayer, .toggleLayer, .toLayer, .stickyLayer:
            ([Self.layer], [])
        case .layerTap:
            ([Self.layer], [Self.keyUsage])
        case .modTap:
            ([Self.modifierUsage], [Self.keyUsage])
        case .stickyKey:
            ([Self.keyUsage], [])
        case .bluetooth:
            // Never reached: `metadata` answers `&bt` from its own two sets. Kept so this
            // switch stays exhaustive, and so a stray call cannot report the profile cell
            // without the commands that give it a meaning.
            ([], [])
        case .output:
            ([
                .with {
                    $0.name = "Output"
                    $0.range = .with {
                        $0.min = Int32(OutputCommand.toggle.rawValue)
                        $0.max = Int32(OutputCommand.ble.rawValue)
                    }
                }
            ], [])
        }
    }

    /// A HID-usage parameter accepting both pages: keyboard usages up to
    /// `HID_USAGE_KEY_KEYBOARD_MAX` (0xE7), then consumer usages up to
    /// `HID_USAGE_KEY_CONSUMER_MAX` (0x29C).
    ///
    /// Not private because a *runtime pool* behaviour borrows it: a hold-tap and a
    /// sticky key both wrap `&kp`, so both report this same description for the
    /// cells their sub-binding takes (`hold_tap_parameter_metadata`,
    /// `sticky_key_parameter_domains`).
    static let keyUsage = Zmk_Behaviors_BehaviorParameterValueDescription.with {
        $0.name = "Key"
        $0.hidUsage = .with {
            $0.keyboardMax = 0xE7
            $0.consumerMax = 0x29C
        }
    }

    /// A modifiers-only parameter: the HID modifier usages, ending at
    /// `HID_USAGE_KEY_KEYBOARD_RIGHT_GUI` (0xE7), with no consumer page.
    private static let modifierUsage = Zmk_Behaviors_BehaviorParameterValueDescription.with {
        $0.name = "Modifiers"
        $0.hidUsage = .with {
            $0.keyboardMax = 0xE7
            $0.consumerMax = 0
        }
    }

    /// A layer-id parameter: a value the device bounds, not the parameter here.
    private static let layer = Zmk_Behaviors_BehaviorParameterValueDescription.with {
        $0.name = "Layer"
        $0.layerID = Zmk_Behaviors_BehaviorParameterLayerId()
    }
}

/// `&bt` commands, numbered as `dt-bindings/zmk/bt.h` numbers them:
/// `BT_CLR 0`, `BT_NXT 1`, `BT_PRV 2`, `BT_SEL 3`, `BT_CLR_ALL 4`, `BT_DISC 5`.
///
/// The order looks arbitrary and is not: it is ZMK's, and the keymap's
/// `&bt BT_SEL 1` only writes the profile the firmware reads if this numbering
/// matches it.
enum BluetoothCommand: UInt32, Sendable {
    case clear = 0
    case next = 1
    case previous = 2
    case select = 3
    case clearAll = 4
    case disconnect = 5

    /// `ZMK_BLE_PROFILE_COUNT`, which is the bound `&bt`'s profile cell reports
    /// (`prof_index_param2_values`: `.range = {.min = 0, .max = ZMK_BLE_PROFILE_COUNT}`).
    /// The firmware sends the count rather than the last index, and this profile follows it
    /// rather than tidying it: the client's job is to describe the keyboard, not to correct it.
    static let profileCount: UInt32 = 5
}

/// `&out` commands, numbered as `dt-bindings/zmk/outputs.h` numbers them.
enum OutputCommand: UInt32, Sendable {
    case toggle = 0
    case usb = 1
    case ble = 2
}

/// HID usage values — the glossary's **Keycode** — named as ZMK's
/// `dt-bindings/zmk/keys.h` names them, so the default keymap can be read
/// against the firmware's.
///
/// Values are HID Usage Tables entries: the keyboard page (0x07) for keys and
/// modifiers, the consumer page (0x0C) for media and brightness, which is why
/// they share one namespace on the wire and are separated by `keyboardMax`.
enum Keycode: UInt32, Sendable {
    // Letters.
    case a = 0x04, b = 0x05, c = 0x06, d = 0x07, e = 0x08, f = 0x09
    case g = 0x0A, h = 0x0B, i = 0x0C, j = 0x0D, k = 0x0E, l = 0x0F
    case m = 0x10, n = 0x11, o = 0x12, p = 0x13, q = 0x14, r = 0x15
    case s = 0x16, t = 0x17, u = 0x18, v = 0x19, w = 0x1A, x = 0x1B
    case y = 0x1C, z = 0x1D

    // Digits, in keyboard order (1 … 9, 0).
    case n1 = 0x1E, n2 = 0x1F, n3 = 0x20, n4 = 0x21, n5 = 0x22
    case n6 = 0x23, n7 = 0x24, n8 = 0x25, n9 = 0x26, n0 = 0x27

    // Whitespace and editing.
    case enter = 0x28, escape = 0x29, backspace = 0x2A, tab = 0x2B, space = 0x2C
    case insert = 0x49, home = 0x4A, pageUp = 0x4B, delete = 0x4C, end = 0x4D, pageDown = 0x4E

    // Punctuation.
    case minus = 0x2D, equal = 0x2E
    case leftBracket = 0x2F, rightBracket = 0x30, backslash = 0x31
    case semicolon = 0x33, apostrophe = 0x34, grave = 0x35
    case comma = 0x36, period = 0x37, slash = 0x38

    case capsLock = 0x39

    // Function row and its neighbours.
    case f1 = 0x3A, f2 = 0x3B, f3 = 0x3C, f4 = 0x3D, f5 = 0x3E, f6 = 0x3F
    case f7 = 0x40, f8 = 0x41, f9 = 0x42, f10 = 0x43, f11 = 0x44, f12 = 0x45
    case printScreen = 0x46, scrollLock = 0x47, pause = 0x48

    // Navigation.
    case right = 0x4F, left = 0x50, down = 0x51, up = 0x52

    // Modifiers.
    case leftControl = 0xE0, leftShift = 0xE1, leftAlt = 0xE2, leftGui = 0xE3
    case rightControl = 0xE4, rightShift = 0xE5, rightAlt = 0xE6, rightGui = 0xE7

    // Consumer page.
    case brightnessUp = 0x6F, brightnessDown = 0x70
    case playPause = 0xCD
    case volumeUp = 0xE9, volumeDown = 0xEA
}
