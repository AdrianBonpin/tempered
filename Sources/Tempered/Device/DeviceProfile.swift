import Foundation

/// What Tempered already knows about a keyboard, applied the moment the keyboard
/// reports a name it recognises.
///
/// Not to be confused with `TemperProfile` (in `SyntheticDevice/`), which is the
/// *fixture's* transcription of the Temper's firmware: the keymap, the behaviour
/// table, the device name a Synthetic Device answers with. This type is the
/// client's half — what a **connected** keyboard called `RanTemper` gains on top of
/// what it reports for itself, and nothing else.
///
/// ## What a profile may and may not do
///
/// A profile is additive, and never authoritative. It supplies
///
/// - the **bundled Physical Layout** (`bundledLayout`), generated from the
///   firmware's own devicetree by `scripts/layout-codegen.sh` and checked for
///   staleness by the build — the known-good copy the canvas prefers *where it
///   agrees with the keyboard*, and the fallback where the keyboard reports no
///   layout at all (`PhysicalLayoutChoice.choose` spells out which of the two wins,
///   case by case);
/// - the **Behaviour Picker's defaults** (`pickerDefaults`), the pre-fill a freshly
///   chosen behaviour starts with, used only where the behaviour's own metadata
///   admits the value (`BehaviourParameterEditor.preferredParameter(from:...)`).
///
/// It never overrides what the keyboard says about itself, it adds no capability
/// the keyboard did not confirm (ADR 0002 — recognition is a name, not a version
/// check and not a promise about features), and it is a value the session **holds
/// and drops**: leaving the session leaves nothing behind, so a keyboard connected
/// afterwards starts from its own facts again.
struct DeviceProfile: Equatable, Sendable {
    /// The keyboard model this profile is for.
    let keyboard: KeyboardModel

    /// The Physical Layout Tempered ships for this model.
    let bundledLayout: PhysicalLayoutShape

    /// The Behaviour Picker's pre-fill for this model.
    let pickerDefaults: PickerDefaults

    /// The one profile Tempered knows: the Temper.
    static let temper = DeviceProfile(
        keyboard: .temper,
        bundledLayout: PhysicalLayoutShape(
            name: TemperLayout.name,
            keys: TemperLayout.keys.map(KeyPhysicalAttributes.init)
        ),
        pickerDefaults: .temper
    )

    /// The profile that applies to a keyboard reporting `name`, or `nil` when none
    /// does — the whole recognition rule, in one place.
    ///
    /// - **Exact match on the name the keyboard reports** in
    ///   `core.get_device_info`: `RanTemper`, the firmware's
    ///   `CONFIG_ZMK_KEYBOARD_NAME`, which is what a Temper announces. Not the BLE
    ///   advertisement (a radio's local name is whatever the host last called it)
    ///   and not the serial port's product string — the reported name is the one
    ///   the firmware compiles in.
    /// - **Case-sensitive.** The name is a literal C string that travels byte for
    ///   byte, so `rantemper` is a different string; a keyboard reporting one is a
    ///   different build that chose its own name. Folding case would also fold two
    ///   different boards together.
    /// - **Surrounding whitespace is ignored.** A Kconfig string with a stray
    ///   trailing newline is the same board, and no other keyboard is called
    ///   `RanTemper`, so trimming cannot turn one keyboard into another. Nothing
    ///   else about the string is normalised: inner spacing, punctuation and case
    ///   are the keyboard's own.
    /// - **No prefixes, suffixes or revision matching.** A board reporting
    ///   `RanTemper-1` is **not** recognised: a suffix is someone else's build, and a
    ///   profile that guessed would draw the Temper's 36 keys over a board that may
    ///   have a different geometry. A second revision gets its own exact name — and
    ///   its own generated layout — when it exists.
    /// - **A stock keyboard gets nothing.** Any other name — `Lucky65`, `Corne`, an
    ///   empty string — yields `nil`, and that is the negative half of the feature:
    ///   no bundled layout, no picker defaults, and the canvas draws exactly what the
    ///   keyboard reported.
    static func applied(toReportedName name: String) -> DeviceProfile? {
        let reported = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch KeyboardModel(reportedName: reported) {
        case .temper: return .temper
        case nil: return nil
        }
    }
}

extension DeviceProfile {
    /// A keyboard model Tempered recognises by the name it reports.
    ///
    /// The cases are models, not firmware builds: the profile is a fact about the
    /// keyboard, so a Temper running stock ZMK firmware still is one (it reports the
    /// same name) and still gets the same layout. `stockUpstream` in
    /// `SyntheticDevicePersona` is exactly that device, which is why it recognises.
    enum KeyboardModel: String, Equatable, Sendable, CaseIterable {
        case temper = "Temper"

        /// The exact string this model's firmware compiles into
        /// `CONFIG_ZMK_KEYBOARD_NAME`, and so the string `core.get_device_info`
        /// reports. The single definition of it: the Synthetic Device's own
        /// `TemperProfile.deviceName` reads this, so a fixture and the recognition
        /// rule cannot drift apart.
        var reportedName: String {
            switch self {
            case .temper: "RanTemper"
            }
        }

        /// The model reporting `reportedName`, or `nil` when Tempered does not know
        /// a keyboard by that name. Exact, case-sensitive comparison: see
        /// `DeviceProfile.applied(toReportedName:)` for why nothing is folded.
        init?(reportedName: String) {
            guard let match = Self.allCases.first(where: { $0.reportedName == reportedName }) else {
                return nil
            }
            self = match
        }
    }
}

/// The Behaviour Picker's pre-fill, as a profile supplies it.
///
/// The picker's defaults are otherwise derived from the behaviour's metadata alone
/// (`BehaviourParameterEditor.defaultParameter(layerIDs:usageEncoding:)`): a range
/// starts at its lower bound, an enumeration at its lowest value, a layer at the
/// first layer the keyboard listed, a usage at the lowest bindable usage its domain
/// admits. A profile only ever **narrows** that, never widens it: it names the value
/// it knows is right for this keyboard, and the picker uses it only when the
/// metadata's own bounds admit it. A profile default is therefore a preference, not
/// an override, and it can never put a number on the wire the keyboard would refuse.
struct PickerDefaults: Equatable, Sendable {
    /// The layer a layer parameter starts on: the keyboard's base layer.
    ///
    /// The metadata's own answer is "the first layer the keyboard listed", which is
    /// the base layer only while the list happens to start there. Layers are
    /// addressed by id precisely because their order can change (`keymap.move_layer`,
    /// ticket 12), and a `&mo`-style binding pre-filled with whichever layer is
    /// first is a binding the user then has to correct.
    let layerID: UInt32

    /// The keyboard-page HID usage a key parameter starts on: `A` (`0x04`), the
    /// first usage on the keyboard page a Keymap can bind. A parameter whose domain
    /// is on the consumer page only is not what this names, so the metadata's own
    /// answer stands there.
    let keyboardUsageID: UInt32

    /// The Temper's defaults: layer id `0` — `KEY`, the base layer
    /// `config/temper.keymap` binds first — and `A`, the lowest bindable usage (the
    /// metadata's floor too, so on a stock Temper the two sources agree and the
    /// profile's value is the one a later layer reorder cannot move).
    static let temper = PickerDefaults(
        layerID: 0,
        keyboardUsageID: HIDUsageName.firstKeyboardUsage
    )
}
