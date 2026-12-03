import XCTest
@testable import Tempered

/// What the Key Selector's explanation line says, and which keys get a sentence at all.
///
/// The catalogue carries what ZMK publishes — a short spelling, a plain spelling and every
/// alias — and for `VOL+` that is the whole answer. For `KPSPC`, `INT4` or `SEP` it is not:
/// the short is an abbreviation of a word most people have never met, and the plain spelling
/// only expands it. `KeycodeNotes` is that missing sentence, and it is **authored prose**, so
/// these tests pin both halves of the judgement: the exact set of keys that carry a note, and
/// the keys whose own spellings must stay bare.
final class KeycodeNotesTests: XCTestCase {
    /// The Synthetic Temper's `&kp` parameter: keyboard usages to 0xE7, consumer to 0x29C.
    private static let temperKeycode = BehaviourParameterEditor.hidUsage(
        keyboardMax: 0xE7,
        consumerMax: 0x29C
    )

    /// A keyboard that takes the whole catalogue, spelled with a page — what a real firmware
    /// writes, and the only spelling that can name a keypad key (`0x700CD`) as itself.
    private static let everything = BehaviourParameterEditor.hidUsage(
        keyboardMax: UInt32.max,
        consumerMax: UInt32.max
    )

    private static func model(
        _ editor: BehaviourParameterEditor = everything,
        usageEncoding: HIDUsageEncoding = .pagePrefixed,
        display: ModifierDisplay = .text
    ) -> KeySelectorModel {
        KeySelectorModel(editor: editor, usageEncoding: usageEncoding, modifierDisplay: display)
    }

    // MARK: - The explanation line

    /// The line names the key, its plain spelling and its group — and then the note, where
    /// the catalogue's own words do not say what the key does.
    func testTheDetailLineNamesTheKeyItsGroupAndItsNote() throws {
        let model = Self.model()

        // A key whose two spellings already answer the question: no note.
        let volumeUp = try XCTUnwrap(model.option(for: 0x70080))
        XCTAssertNil(volumeUp.note)
        XCTAssertEqual(volumeUp.explanation, "VOL+ · Volume Up · Media")
        XCTAssertEqual(volumeUp.actionHint(parameter: "Key Press"), "Writes Volume Up to Key Press")

        // A key whose short spelling is an abbreviation nobody reads: the note is the answer.
        let keypadSpace = try XCTUnwrap(model.option(for: 0x700CD))
        XCTAssertEqual(keypadSpace.short, "KPSPC")
        XCTAssertEqual(
            keypadSpace.explanation,
            "KPSPC · Keypad Space · Keypad — the space bar on the numeric keypad"
        )
        XCTAssertEqual(
            keypadSpace.actionHint(parameter: "Key Press"),
            "Writes Keypad Space to Key Press — the space bar on the numeric keypad",
            "the explanation is not only a line of text a screen reader skips over"
        )

        // A row whose two spellings are the same word is named once.
        let letterA = try XCTUnwrap(model.option(for: 0x70004))
        XCTAssertEqual(letterA.explanation, "A · Letters")

        // The language keys say which layout they belong to, because the keycode cannot.
        let henkan = try XCTUnwrap(model.option(for: 0x7008A))
        XCTAssertEqual(
            henkan.explanation,
            "INT4 · International 4 · Language — converts the composed characters of a Japanese layout (Henkan)"
        )
    }

    /// The set of keys that carry a note, pinned.
    ///
    /// A note is for a key whose short spelling does not tell a person what pressing it
    /// does — the keypad's calculator keys, the international and language keys, the
    /// 101-key era's leftovers, and the consumer page's remote-control usages. Pinning the
    /// set is what keeps a later "let's add notes everywhere" from burying the ones that
    /// matter, and it is what makes a note on `VOL+` a failing test rather than a taste.
    func testTheNoteSetIsPinned() {
        let pinned: Set<UInt32> = [
            0x70053, // KPNUM
            0x70065, // APP
            0x70074, // EXEC
            0x70078, // STOP, the keyboard page's
            0x70079, // AGAIN
            0x70086, // KP=AS
            0x70087, 0x70088, 0x70089, 0x7008A, 0x7008B, 0x7008C, // INT1…INT6
            0x70090, 0x70091, 0x70092, 0x70093, 0x70094, // LANG1…LANG5
            0x70099, // AERASE
            0x7009A, // SYSREQ
            0x7009D, // PRIOR
            0x7009E, // RET2
            0x7009F, // SEP
            0x700A0, // OUT
            0x700A1, // OPER
            0x700A2, // CLRAGN
            0x700A3, // CRSEL
            0x700A4, // EXSEL
            0x700B4, // CURU
            0x700B6, 0x700B7, // KP( and KP)
            0x700CD, // KPSPC
            0x700D8, // KPCLR
            0xC0060, // DOS
            0xC0082, // STEP
            0xC0083, // RECALL
            0xC0183, // CCC
        ]

        XCTAssertEqual(Set(KeycodeNotes.byUsage.keys), pinned, "the note set is pinned, keycode for keycode")
        XCTAssertEqual(KeycodeNotes.byUsage.count, 36)

        for usage in pinned {
            let note = KeycodeNotes.note(for: usage)
            let entry = KeycodeCatalogue.entry(for: usage)
            XCTAssertNotNil(entry, "0x\(String(usage, radix: 16)) is a catalogue row, or its note can never be read")
            let phrase = note ?? ""
            XCTAssertFalse(phrase.isEmpty, "0x\(String(usage, radix: 16)) is pinned as noted")
            XCTAssertEqual(
                phrase.first, phrase.first?.lowercased().first,
                "a note is a phrase the detail line continues: \(phrase)"
            )
            XCTAssertFalse(phrase.hasSuffix("."), "a note takes no full stop in the middle of a line: \(phrase)")
            XCTAssertLessThan(phrase.count, 90, "a note longer than the line it sits on is a note nobody reads: \(phrase)")
        }
    }

    /// The keys whose own spellings answer the question must stay bare. A note on `VOL+`
    /// or `⌘` is the noise the pinned set above exists to prevent.
    func testTheKeysThatNeedNoNoteHaveNone() {
        let bare: [UInt32] = [
            0x70004, // A
            0x7001E, // 1
            0x7002C, // SPC
            0x70028, // ENT
            0x70029, // ESC
            0x7003A, // F1
            0x70080, // VOL+
            0x7007F, // MUTE
            0x700E8, // Play/Pause
            0x700EC, // EJECT
            0x700E3, // LGUI
            0xC00E9, // the consumer page's VOL+
        ]
        for usage in bare {
            XCTAssertNil(
                KeycodeCatalogue.entry(for: usage)?.note,
                "0x\(String(usage, radix: 16)) says what it does already"
            )
        }
    }

    /// The line is never blank: every offered keycode composes a line with a name and a
    /// group, and the resting line describes the binding — or says plainly that the
    /// parameter holds a keycode it would not offer back.
    func testTheLineIsNeverBlank() {
        let model = Self.model()
        for option in model.options {
            XCTAssertFalse(option.explanation.isEmpty)
            XCTAssertTrue(option.explanation.contains(" · "), "\(option.short) reads \(option.explanation)")
            XCTAssertTrue(option.explanation.hasPrefix(option.short), "the line starts with the keycap's own word")
            XCTAssertTrue(option.explanation.contains(option.group.title), "and names the group it is filed under")
        }

        XCTAssertEqual(model.restingExplanation(for: 0x70014), "Q · Letters", "at rest the line describes the binding")

        // A value this parameter would not read back as itself is not marked in the grid,
        // and the resting line says so rather than going blank.
        let pageZeroOne = Self.model(Self.temperKeycode, usageEncoding: .bare)
        XCTAssertFalse(pageZeroOne.options.contains { $0.usage == 0x10081 })
        XCTAssertTrue(pageZeroOne.restingExplanation(for: 0x10081).hasSuffix("not one of the keycodes offered here"))
    }

    /// The explanation follows the row, not the spelling: under the macOS convention the
    /// same key reads `⌘` in the line as on the keycap beside it, and its group and note
    /// are unchanged.
    func testTheLineIsDrawnInTheDocumentsConvention() throws {
        let model = Self.model(Self.temperKeycode, usageEncoding: .bare, display: .macOS)
        let gui = try XCTUnwrap(model.option(for: 0xE3))
        XCTAssertEqual(gui.explanation, "⌘ · Modifiers")
        XCTAssertEqual(gui.actionHint(parameter: "Modifiers"), "Writes ⌘ to Modifiers")

        let text = Self.model(Self.temperKeycode, usageEncoding: .bare, display: .text)
        XCTAssertEqual(text.option(for: 0xE3)?.explanation, "LGUI · Left GUI · Modifiers")
    }

}
