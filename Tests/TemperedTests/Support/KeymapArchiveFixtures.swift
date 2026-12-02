import SwiftProtobuf
@testable import Tempered

/// Small keyboards, documents and device facts for the keymap-document tests.
///
/// Deliberately tiny — two layers of three keys, one combo, one runtime behaviour —
/// because the questions these tests ask are about *shape* (order, refusal, landing
/// state), and a 7 × 36 Temper would bury the one binding that matters. The live
/// round-trip against the real Synthetic Temper is in
/// `KeymapArchiveImportTests`, which is where the full-size device belongs.
enum KeymapArchiveFixtures {
    /// `&kp A` — a binding the Temper knows, with a HID usage in its first cell.
    static let keyPress = KeymapArchive.Binding(
        behaviorID: Int32(TemperBehaviour.keyPress.localID),
        param1: 0x04,
        param2: 0
    )

    /// `&none` — the binding a claimed-but-unwritten key carries.
    static let none = KeymapArchive.Binding(
        behaviorID: Int32(TemperBehaviour.none.localID),
        param1: 0,
        param2: 0
    )

    /// The local id the first hold-tap spare gets on a Temper (the built-in table ends
    /// at 14, so the pool starts at 15).
    static let firstPoolID = TemperProfile.customBehaviourLocalIDs.first ?? 15

    /// A `hold-tap` form as the keyboard reports it for a claimed instance — the real
    /// schema from `TemperCustomBehaviourKind`, so a validator test bound-checks values
    /// against the bounds the firmware actually has.
    static var holdTapForm: BehaviourForm {
        BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)
    }

    /// The same for a `sticky-key`.
    static var stickyKeyForm: BehaviourForm {
        BehaviourForm(reported: TemperCustomBehaviourKind.stickyKey.reportedBehaviour)
    }

    /// A config field at a value, in the document's shape.
    static func field(_ key: String, _ value: KeymapArchive.ConfigValue) -> KeymapArchive.ConfigField {
        KeymapArchive.ConfigField(key: key, value: value)
    }

    /// Every writable field of the hold-tap descriptor, at the document's defaults.
    static func holdTapConfig() -> [KeymapArchive.ConfigField] {
        [
            field("tapping_term_ms", .integer(200)),
            field("quick_tap_ms", .integer(0)),
            field("require_prior_idle_ms", .integer(0)),
            field("flavor", .choice(1)),
            field("hold_trigger_on_release", .toggle(false)),
            field("retro_tap", .toggle(false)),
            field("hold_trigger_key_positions", .keyPositions([])),
        ]
    }

    /// One layer of `bindingCount` keys, all `&none` except the first.
    static func layer(
        id: UInt32,
        name: String,
        bindingCount: Int = 3
    ) -> KeymapArchive.Layer {
        KeymapArchive.Layer(
            id: id,
            name: name,
            bindings: (0..<bindingCount).map { $0 == 0 ? keyPress : none }
        )
    }

    /// The same layer as the keyboard reports it.
    static func deviceLayer(
        id: UInt32,
        name: String,
        bindingCount: Int = 3
    ) -> KeymapArchiveDevice.Layer {
        let layer = layer(id: id, name: name, bindingCount: bindingCount)
        return KeymapArchiveDevice.Layer(id: layer.id, name: layer.name, bindings: layer.bindings)
    }

    /// A combo in one slot, firing `&kp A` on keys 0 and 1 of every layer.
    static func combo(
        index: UInt32 = 0,
        keyPositions: [Int] = [0, 1],
        layers: UInt32 = 0,
        timeoutMs: Int32 = 50
    ) -> KeymapArchive.Combo {
        KeymapArchive.Combo(
            index: index,
            keyPositions: keyPositions,
            binding: keyPress,
            layers: layers,
            timeoutMs: timeoutMs,
            requirePriorIdleMs: 0,
            slowRelease: false
        )
    }

    /// A claimed `hold-tap`, as a document records one.
    static func holdTap(
        id: UInt32 = firstPoolID,
        name: String = "Home Row",
        config: [KeymapArchive.ConfigField]? = nil
    ) -> KeymapArchive.CustomBehaviour {
        KeymapArchive.CustomBehaviour(
            id: id,
            kind: TemperCustomBehaviourKind.holdTap.rawValue,
            displayName: name,
            config: config ?? holdTapConfig()
        )
    }

    /// A claimed `sticky-key`.
    static func stickyKey(
        id: UInt32 = firstPoolID + 8,
        name: String = "Sticky Shift",
        config: [KeymapArchive.ConfigField] = [
            field("release_after_ms", .integer(1000)),
            field("quick_release", .toggle(false)),
            field("lazy", .toggle(false)),
            field("ignore_modifiers", .toggle(false)),
        ]
    ) -> KeymapArchive.CustomBehaviour {
        KeymapArchive.CustomBehaviour(
            id: id,
            kind: TemperCustomBehaviourKind.stickyKey.rawValue,
            displayName: name,
            config: config
        )
    }

    /// A Temper-shaped keyboard as Import reads one, with everything overridable so a
    /// test can break exactly one fact.
    static func device(
        deviceName: String = TemperProfile.deviceName,
        layoutName: String = TemperLayout.name,
        layers: [KeymapArchiveDevice.Layer]? = nil,
        keyPositionCount: Int = 3,
        supportsCombos: Bool = true,
        combos: ComboPool? = nil,
        supportsCustomBehaviours: Bool = true,
        behaviourPoolTotal: Int = Int(TemperForkPool.customBehaviourCapacity),
        behaviourIDs: [UInt32]? = nil,
        claimedBehaviours: [KeymapArchive.CustomBehaviour] = [],
        behaviourForms: [String: BehaviourForm]? = nil
    ) -> KeymapArchiveDevice {
        let layers = layers ?? [
            deviceLayer(id: 0, name: "KEY"),
            deviceLayer(id: 1, name: "CTL"),
        ]
        return KeymapArchiveDevice(
            deviceName: deviceName,
            layoutName: layoutName,
            layers: layers,
            keyPositionCount: keyPositionCount,
            supportsCombos: supportsCombos,
            combos: combos ?? ComboPool(slots: [], capacity: TemperForkPool.comboCapacity, maxKeysPerCombo: 4),
            supportsCustomBehaviours: supportsCustomBehaviours,
            behaviourPoolTotal: behaviourPoolTotal,
            behaviourIDs: behaviourIDs ?? TemperBehaviour.allCases.map(\.localID),
            claimedBehaviours: claimedBehaviours,
            behaviourForms: behaviourForms ?? [:]
        )
    }

    /// The document for a keyboard — the same transcription Export makes, with each
    /// part overridable so a test can change exactly one thing.
    static func archive(
        device: KeymapArchiveDevice? = nil,
        layers: [KeymapArchive.Layer]? = nil,
        combos: [KeymapArchive.Combo]? = nil,
        customBehaviours: [KeymapArchive.CustomBehaviour]? = nil
    ) -> KeymapArchive {
        let transcribed = KeymapArchive(device: device ?? Self.device())
        return KeymapArchive(
            device: transcribed.device,
            physicalLayout: transcribed.physicalLayout,
            layers: layers ?? transcribed.layers,
            combos: combos ?? transcribed.combos,
            customBehaviours: customBehaviours ?? transcribed.customBehaviours
        )
    }
}
