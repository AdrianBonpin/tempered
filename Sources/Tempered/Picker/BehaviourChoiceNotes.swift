import Foundation

/// The sentences a behaviour parameter's fixed choice needs, and the names it needs with them.
///
/// ## Why this table exists at all
///
/// A behaviour's metadata describes an enumeration as a closed set of **numbers** — the
/// pinned `behaviors.proto` carries `constant = 3` and no per-value name (`name` on a
/// description names the *parameter*, not the option). So a keyboard that says "this
/// parameter is one of 0…5" leaves a client able to draw `0`, `1`, …, `5` and nothing more.
/// That is what the menu in the Behaviours form drew before this table, and it is the whole
/// reason a person could not tell `&bt`'s commands apart.
///
/// This table is the missing meaning, and it is **authored prose rather than device data**,
/// which is why it lives here and not in `BehaviourParameterEditor`: the editor stays a
/// projection of the metadata (and its test stays a completeness check against it), while
/// what each value *does* is a judgement this app makes and a person can read.
///
/// ## What earns an entry, and what does not
///
/// An entry exists only for a **well-known ZMK built-in** whose command values are fixed by
/// the firmware's own `dt-bindings` headers, quoted at each entry. Those numbers are the
/// reason a note can attach to a value at all: they are not this app's invention and they
/// have not moved between ZMK v0.1 and the revision the Temper pins.
///
/// Three sets are known, and each is matched against the **behaviour's display name** — the
/// only identity the protocol carries for a built-in behaviour:
///
/// | Behaviour | Display name | Values |
/// | --- | --- | --- |
/// | `&bt` | `Bluetooth` | `dt-bindings/zmk/bt.h` |
/// | `&out` | `Output Selection` | `dt-bindings/zmk/outputs.h` |
/// | `&rgb_ug` | `Underglow` | `dt-bindings/zmk/rgb.h` |
///
/// Anything else gets **no** entry, deliberately:
///
/// - Any other behaviour, because the protocol reports no name for its options and this app
///   cannot know what a number means on a keyboard it has never seen. Guessing is the same
///   class of lie as a hex keycap, and `BehaviourChoiceOption.explanation` says so in words
///   rather than filling the line with a plausible sentence.
/// - `&ext_power`, which the task's brief named. ZMK's `behavior_ext_power.c` registers **no**
///   `parameter_metadata` at all (checked at v0.3.0 and on `main`), so its `EP_ON`/`EP_OFF`/
///   `EP_TOG` values never arrive as an enumeration: the client sees a cell with no domain
///   and draws no control. There is no option set to describe, so there is nothing to know —
///   and a table entry would be for a screen that cannot open.
/// - A value the device reports that is **not** in a known set. A keyboard is free to number
///   its own behaviour's commands differently; the note is attached per value, so an unknown
///   number falls back to the honest line instead of borrowing its neighbour's sentence.
///
/// Each note is written as a **phrase**, lower-case first and without a closing full stop,
/// because that is how it is read: the detail line puts it after an em dash
/// (`Next · Bluetooth — switch to the next paired Bluetooth profile`), and a square's
/// accessibility hint puts it after the write it makes.
enum BehaviourChoiceNotes {
    /// One known option: what to call it on a square or in a menu, and what it does.
    struct Option: Equatable, Sendable {
        /// The short word the square draws. It has to fit a square at the grid's caption
        /// size, so it is a command's own abbreviation spelled out — never a sentence.
        let label: String

        /// What picking it does, as a phrase the detail line continues.
        let note: String
    }

    /// One behaviour's command set, recognised by the names a keyboard reports for it.
    struct CommandSet: Equatable, Sendable {
        /// The display names that identify this behaviour, normalised (lower case, single
        /// spaces). More than one because ZMK's own devicetree name and a fork's may differ:
        /// the Temper reports `Bluetooth` where an older build's node label was `BT`.
        let behaviours: [String]

        /// The command values, by the firmware's own numbering.
        let commands: [UInt32: Option]
    }

    /// `dt-bindings/zmk/bt.h`: `BT_CLR 0`, `BT_NXT 1`, `BT_PRV 2`, `BT_SEL 3`,
    /// `BT_CLR_ALL 4`, `BT_DISC 5` — unchanged from v0.1 through v0.3 and in the fork the
    /// Temper pins.
    ///
    /// A keyboard reports a *set* of these, not necessarily all six: upstream's `&bt` has
    /// two metadata sets — the four commands that take no profile, and the two that do — and
    /// this client reads the first (`BehaviourMetadata.init`, which takes `metadata.first`).
    /// The table therefore covers values rather than a set, so whichever of them a keyboard
    /// offers is named correctly and nothing is invented for the rest.
    private static let bluetooth = CommandSet(
        behaviours: ["bluetooth", "bt"],
        commands: [
            0: Option(label: "Clear", note: "clear the pairing of the active Bluetooth profile"),
            1: Option(label: "Next", note: "switch to the next paired Bluetooth profile"),
            2: Option(label: "Previous", note: "switch to the previous paired Bluetooth profile"),
            3: Option(label: "Select", note: "select which Bluetooth profile is active"),
            4: Option(label: "Clear All", note: "clear the pairing of every Bluetooth profile"),
            5: Option(label: "Disconnect", note: "disconnect the active Bluetooth profile"),
        ]
    )

    /// `dt-bindings/zmk/outputs.h`: `OUT_TOG 0`, `OUT_USB 1`, `OUT_BLE 2` — and `OUT_NONE 3`
    /// where the firmware defines it.
    private static let outputs = CommandSet(
        behaviours: ["output selection", "outputs", "output"],
        commands: [
            0: Option(label: "Toggle", note: "switch the output between Bluetooth and USB"),
            1: Option(label: "USB", note: "send keystrokes over USB"),
            2: Option(label: "BLE", note: "send keystrokes over Bluetooth"),
            3: Option(label: "None", note: "stop sending keystrokes to either output"),
        ]
    )

    /// `dt-bindings/zmk/rgb.h`: `RGB_TOG 0`, `RGB_ON 1`, `RGB_OFF 2`, `RGB_HUI 3`,
    /// `RGB_HUD 4`, `RGB_SAI 5`, `RGB_SAD 6`, `RGB_BRI 7`, `RGB_BRD 8`, `RGB_SPI 9`,
    /// `RGB_SPD 10`, `RGB_EFF 11`, `RGB_EFR 12`. (`RGB_EFS` and `RGB_COLOR_HSB` sit above
    /// the set `&rgb_ug`'s first metadata set reports, which is these thirteen; a keyboard
    /// that reports them too gets the honest fallback for the two, not a guessed sentence.)
    private static let underglow = CommandSet(
        behaviours: ["underglow", "rgb underglow", "rgb_ug"],
        commands: [
            0: Option(label: "Toggle", note: "turn the underglow on or off"),
            1: Option(label: "On", note: "turn the underglow on"),
            2: Option(label: "Off", note: "turn the underglow off"),
            3: Option(label: "Hue +", note: "rotate the underglow's hue forward"),
            4: Option(label: "Hue −", note: "rotate the underglow's hue backward"),
            5: Option(label: "Sat +", note: "increase the underglow's colour saturation"),
            6: Option(label: "Sat −", note: "decrease the underglow's colour saturation"),
            7: Option(label: "Bright +", note: "increase the underglow's brightness"),
            8: Option(label: "Bright −", note: "decrease the underglow's brightness"),
            9: Option(label: "Speed +", note: "make the underglow effect run faster"),
            10: Option(label: "Speed −", note: "make the underglow effect run slower"),
            11: Option(label: "Next FX", note: "switch to the next underglow effect"),
            12: Option(label: "Previous FX", note: "switch to the previous underglow effect"),
        ]
    )

    /// Every known command set. A test pins this list and each set's numbers, because a note
    /// attached to the wrong number is a sentence about a key somebody does not have.
    static let commandSets: [CommandSet] = [bluetooth, outputs, underglow]

    /// What is known about one option of one behaviour: `nil` when the set or the value is
    /// not one this app can describe, which is the case the fallback line exists for.
    static func option(behaviour: String, value: UInt32) -> Option? {
        let name = normalised(behaviour)
        return commandSets.first { $0.behaviours.contains(name) }?.commands[value]
    }

    /// The behaviour name as the table matches it: trimmed, lower case, inner runs of
    /// whitespace collapsed — a device's display name is its own copy, and `Output  Selection`
    /// is the same behaviour as `Output Selection`.
    static func normalised(_ name: String) -> String {
        name
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
