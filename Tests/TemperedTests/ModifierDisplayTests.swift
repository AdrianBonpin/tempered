import XCTest
@testable import Tempered

/// The three modifier conventions, and the one place that chooses between them.
///
/// The setting is a *rendering* choice, not a decoding one: the same usage value
/// has to read as `⌘`, `⊞` or `LGUI` depending on it, while everything else about
/// the label — which key it is, which page it is on, whether the catalogue can
/// name it at all — stays the label layer's own answer. These tests pin that
/// separation, from both ends: the convention changes the modifier words and
/// nothing else.
final class ModifierDisplayTests: XCTestCase {
    // MARK: - Which convention a launch starts with

    /// macOS glyphs on first run, with no settings action: the spec's own default
    /// (acceptance criterion 2). The raw values are what the preference stores, so
    /// they are pinned deliberately — a rename is a migration.
    func testTheAppDefaultsToMacOSGlyphs() {
        XCTAssertEqual(ModifierDisplay.appDefault, .macOS)
        XCTAssertEqual(ModifierDisplay.allCases, [.macOS, .windows, .text])
        XCTAssertEqual(ModifierDisplay.allCases.map(\.rawValue), ["macos", "windows", "text"])
    }

    /// The pane's three rows, in the order the spec lists them.
    func testEachConventionHasThePanesOwnWords() {
        XCTAssertEqual(ModifierDisplay.macOS.title, "Icons (macOS)")
        XCTAssertEqual(ModifierDisplay.windows.title, "Icons (Windows)")
        XCTAssertEqual(ModifierDisplay.text.title, "Text")
    }

    // MARK: - The eight modifier keys

    /// A modifier's own spelling, per convention. Both sides share a glyph —
    /// macOS and Windows have one symbol per role, not per physical key — and the
    /// text convention keeps v1's literal `LCTRL`/`Left Control` pair.
    func testEveryModifierHasASpellingInEachConvention() {
        let expected: [(HIDModifier, mac: String, windows: String, short: String, plain: String)] = [
            (.leftControl, "⌃", "Ctrl", "LCTRL", "Left Control"),
            (.rightControl, "⌃", "Ctrl", "RCTRL", "Right Control"),
            (.leftShift, "⇧", "Shift", "LSHFT", "Left Shift"),
            (.rightShift, "⇧", "Shift", "RSHFT", "Right Shift"),
            (.leftAlt, "⌥", "Alt", "LALT", "Left Alt"),
            (.rightAlt, "⌥", "Alt", "RALT", "Right Alt"),
            (.leftGUI, "⌘", "⊞", "LGUI", "Left GUI"),
            (.rightGUI, "⌘", "⊞", "RGUI", "Right GUI"),
        ]

        for (modifier, mac, windows, short, plain) in expected {
            XCTAssertEqual(ModifierDisplay.macOS.spelling(of: modifier).short, mac, "\(modifier)")
            XCTAssertEqual(ModifierDisplay.windows.spelling(of: modifier).short, windows, "\(modifier)")
            XCTAssertEqual(ModifierDisplay.text.spelling(of: modifier).short, short, "\(modifier)")
            XCTAssertEqual(ModifierDisplay.text.spelling(of: modifier).plain, plain, "\(modifier)")
        }
    }

    /// The two icon conventions name a modifier the same way on both surfaces: a
    /// glyph is the sentence's word for it too, which is what makes "Hold = ⌘"
    /// (the spec's own example) come out of the same table as the keycap.
    func testAGlyphIsBothOfTheIconConventionsSpellings() {
        for convention in [ModifierDisplay.macOS, .windows] {
            for modifier in HIDModifier.allCases {
                XCTAssertEqual(
                    convention.spelling(of: modifier).short,
                    convention.spelling(of: modifier).plain,
                    "\(convention) \(modifier): one glyph, both spellings"
                )
            }
        }
    }

    // MARK: - Through the catalogue, not beside it

    /// `&kp LEFT_GUI`, in all three spellings the wire may send it in: bare,
    /// page-prefixed, and as a mod-tap's hold parameter. Every reader agrees with
    /// the convention.
    func testAKeycapAndASentenceReadTheModifierTheSameWay() {
        let spellings: [(usage: UInt32, mac: String, windows: String, text: String, plain: String)] = [
            (0xE3, "⌘", "⊞", "LGUI", "Left GUI"),
            (0x700E3, "⌘", "⊞", "LGUI", "Left GUI"),
            (0x700E0, "⌃", "Ctrl", "LCTRL", "Left Control"),
            (0x700E5, "⇧", "Shift", "RSHFT", "Right Shift"),
            (0x700E6, "⌥", "Alt", "RALT", "Right Alt"),
        ]

        for (usage, mac, windows, text, plain) in spellings {
            XCTAssertEqual(HIDUsageName.label(usage, display: .macOS), mac, "macOS, \(usage)")
            XCTAssertEqual(HIDUsageName.label(usage, display: .windows), windows, "Windows, \(usage)")
            XCTAssertEqual(HIDUsageName.label(usage, display: .text), text, "text, \(usage)")
            XCTAssertEqual(
                HIDUsageName.sentence(usage, display: .macOS), mac,
                "the sentence reads the same table as the keycap"
            )
            XCTAssertEqual(HIDUsageName.sentence(usage, display: .text), plain)
        }
    }

    /// A wrapped keycode composes the convention with the key: macOS glues its
    /// glyphs to the key (`⌃A`), Windows joins its words with `+` (`Ctrl+A`), and
    /// text keeps v1's macro form (`LC(A)`) beside its words (`Left Control + A`).
    func testAWrappedKeyComposesTheConventionsOwnForm() {
        let controlA = HIDUsage.wrapping(0x70004, in: HIDModifier.leftControl.rawValue)

        XCTAssertEqual(HIDUsageName.label(controlA, display: .macOS), "⌃A")
        XCTAssertEqual(HIDUsageName.sentence(controlA, display: .macOS), "⌃A")
        XCTAssertEqual(HIDUsageName.label(controlA, display: .windows), "Ctrl+A")
        XCTAssertEqual(HIDUsageName.label(controlA, display: .text), "LC(A)")
        XCTAssertEqual(HIDUsageName.sentence(controlA, display: .text), "Left Control + A")

        let commandShiftA = HIDUsage.wrapping(
            0x70004,
            in: HIDModifier.leftGUI.rawValue | HIDModifier.leftShift.rawValue
        )
        XCTAssertEqual(
            HIDUsageName.label(commandShiftA, display: .macOS), "⇧⌘A",
            "ZMK's declaration order, glyphs glued"
        )
        XCTAssertEqual(HIDUsageName.label(commandShiftA, display: .windows), "Shift+⊞+A")
        XCTAssertEqual(HIDUsageName.label(commandShiftA, display: .text), "LS+LG(A)")
    }

    /// The convention is a *rendering* choice: it never changes what a value means.
    /// A shifted alias is the character it types in every convention, an unnamed
    /// usage is still unnamed, and a plain key is still its own name.
    func testTheConventionNeverChangesWhatAUsageMeans() {
        for convention in ModifierDisplay.allCases {
            XCTAssertEqual(HIDUsageName.label(0x0207001E, display: convention), "!")
            XCTAssertEqual(HIDUsageName.sentence(0x0207001E, display: convention), "Exclamation Mark")
            XCTAssertEqual(HIDUsageName.label(0x70014, display: convention), "Q")
            XCTAssertEqual(HIDUsageName.sentence(0x7002C, display: convention), "Space")
            XCTAssertEqual(HIDUsageName.label(0x10009, display: convention), HIDUsageName.unknownUsage)
            XCTAssertNil(HIDUsageName.technical(0x70014), "a named usage has no technical detail")
        }
    }

    /// A bare `0xE2` is Left Alt (the flat numbering), and the convention renames
    /// it without moving it: the page-aware lookup runs first.
    func testABareModifierIDResolvesAndThenRenders() {
        XCTAssertEqual(HIDUsageName.label(0xE2, display: .macOS), "⌥")
        XCTAssertEqual(HIDUsageName.label(0xE2, display: .text), "LALT")
        XCTAssertEqual(HIDUsageName.label(0x0C00E2, display: .macOS), "MUTE", "the consumer Mute is not a modifier")
    }

    /// The label layer's readers default to the app's own convention, so a surface
    /// that says nothing renders what a first-run user sees — and the tests that
    /// want the text convention have to ask for it.
    func testTheReadersDefaultToTheAppsConvention() {
        XCTAssertEqual(HIDUsageName.label(0x700E3), "⌘")
        XCTAssertEqual(HIDUsageName.sentence(0x700E3), "⌘")
        XCTAssertEqual(HIDUsageName.short(0x700E3), "⌘")
        XCTAssertEqual(HIDUsageName.plain(0x700E3), "⌘")
    }
}
