import XCTest
@testable import Tempered

/// The Key Selector's **drawn keyboard** (ticket 10): the second rendering of the
/// same catalogue, and the same write path, that ticket 09's list established.
///
/// Two halves, both about the seam the two modes share — *Keycode naming +
/// selection*:
///
/// - **The board is drawn from the catalogue, not beside it.** Every key on the
///   keyboard is a catalogue row (`KeycodeCatalogue.entry(for:)`), every row a
///   parameter can offer is a key on the board, and every key's click resolves to
///   the *same* value the list row would pick. The expectations below are derived
///   from `KeycodeCatalogue` — never from the geometry table the app draws — so a
///   key invented in the layout, or a catalogue row the board forgets, fails here
///   rather than going quietly missing.
/// - **A key is a key exactly when the list offers it.** The board may not offer a
///   keycode the list would refuse (F20 on a bare-speaking keyboard, a consumer id
///   above the metadata bound) and may not hide one the list would write. Where the
///   two differ the board draws the key **disabled, with the reason**, rather than
///   leaving a hole in a keyboard picture — a hole reads as "this keyboard has no F
///   row" which is a different and wrong claim.
///
/// What this file does *not* assert is the geometry: pixel positions are the
/// ticket's stated gap ("misses pixel layout"), and the layout is authored data
/// with no generated form to check it against.
final class KeySelectorKeyboardTests: XCTestCase {
    /// A parameter that bounds both pages at their maxima: the whole catalogue,
    /// minus the rows a keycode parameter cannot carry at all. Written in the
    /// page-prefixed spelling, so every page-0x01 key is refused here too.
    private static let everything = BehaviourParameterEditor.hidUsage(
        keyboardMax: UInt32.max,
        consumerMax: UInt32.max
    )

    /// The `&kp` parameter the Synthetic Temper reports, in the flat numbering the
    /// demo fixtures use — the editor every demo-mode pick goes through, where a
    /// bare id may read back as a different key.
    private static let temperKeycode = BehaviourParameterEditor.hidUsage(
        keyboardMax: 0xE7,
        consumerMax: 0x29C
    )

    /// The groups the ticket names as drawn rows: modifier, function, letter,
    /// digit, navigation and keypad. They are **closed sets** — 8 modifiers, F1–F24,
    /// 26 letters, 10 digits, the eight navigation keys, the 24 keypad keys — so the
    /// board carries every one of them, and the coverage assertion is an equality
    /// against the catalogue rather than a spot check.
    private static let geometricGroups: [KeycodeCatalogue.Group] = [
        .modifiers, .function, .letters, .digits, .navigation, .keypad,
    ]

    private func temper() -> KeySelectorModel {
        KeySelectorModel(editor: Self.temperKeycode, usageEncoding: .bare)
    }

    private func pagePrefixed() -> KeySelectorModel {
        KeySelectorModel(editor: Self.everything, usageEncoding: .pagePrefixed)
    }

    /// Every usage the board draws, blocks and media strip alike.
    private var drawnUsages: [UInt32] {
        KeySelectorKeyboardLayout.allKeys.map(\.usage)
    }

    // MARK: - Criterion 3: nothing on the drawn keyboard is fictional

    /// Every key the board draws is a row of the keycode catalogue. The board may
    /// not name a usage the catalogue does not have — that would be a key the app
    /// can draw and cannot spell, which is the same class of lie as a hex keycap.
    func testEveryDrawnKeyIsACatalogueRow() {
        let model = temper()

        XCTAssertFalse(KeySelectorKeyboardLayout.allKeys.isEmpty, "the board draws keys")
        for key in KeySelectorKeyboardLayout.allKeys {
            XCTAssertNotEqual(
                model.drawnKeyState(for: key), .fictional,
                "0x\(String(key.usage, radix: 16, uppercase: true)) is a catalogue row, not a key the layout invented"
            )
            XCTAssertNotNil(KeycodeCatalogue.entry(for: key.usage))
        }
    }

    /// A keycode is drawn once. Two keys for one usage would be one catalogue row
    /// wearing two positions, and a board where "which A is A" has no answer.
    func testNoKeycodeIsDrawnTwice() {
        let usages = drawnUsages
        XCTAssertEqual(Set(usages).count, usages.count, "every drawn usage is drawn once")
    }

    /// Every row carries at least one key, and every key has a positive width — the
    /// two facts a layout has to have before it can be drawn at all.
    func testEveryRowCarriesKeysAndAPositiveWidth() {
        let rows = KeySelectorKeyboardLayout.blocks.flatMap(\.rows) + [KeySelectorKeyboardLayout.mediaStrip]

        for row in rows {
            XCTAssertFalse(row.keys.isEmpty, "an empty row is not a row")
            XCTAssertGreaterThanOrEqual(row.leadingGap, 0)
            for key in row.keys {
                XCTAssertGreaterThan(key.width, 0, "a key wider than nothing")
            }
        }
    }

    // MARK: - Criterion 2: the board carries the catalogue's geometric entries

    /// The closed geometric groups are on the board **in full**: all 26 letters, all
    /// ten digits, every modifier, F1–F24, the navigation cluster, and the keypad.
    ///
    /// The expectation is `KeycodeCatalogue.entries(in:)` — the catalogue's own rows —
    /// so this fails when a keycode is added upstream and the board is not extended,
    /// and it cannot be satisfied by moving the goalposts in the layout table.
    func testTheDrawnKeyboardCarriesEveryGeometricCatalogueRow() {
        let drawn = Set(drawnUsages)

        for group in Self.geometricGroups {
            let expected = Set(KeycodeCatalogue.entries(in: group).map(\.usage))
            XCTAssertFalse(expected.isEmpty, "\(group.title) has rows to cover")
            XCTAssertEqual(
                drawn.intersection(expected), expected,
                "every \(group.title) keycode is on the drawn keyboard"
            )
        }
    }

    /// The media strip carries the catalogue's own keyboard-page media keys: mute,
    /// the two volume keys, and ZMK's transport extensions (`K_PLAY_PAUSE` through
    /// `K_EJECT`). Derived by page and id from the catalogue — the strips a keyboard
    /// actually prints — rather than from a list in the layout file.
    func testTheMediaStripCarriesTheCataloguesKeyboardPageMediaKeys() {
        let expected = KeycodeCatalogue.entries(in: .media).filter { entry in
            entry.page == HIDUsage.keyboardPage
                && ((0x7F...0x81).contains(entry.id) || (0xE8...0xEC).contains(entry.id))
        }
        XCTAssertEqual(expected.map(\.short), ["MUTE", "VOL+", "VOL-", "Play/Pause", "STOP", "PREV", "NEXT", "EJECT"])

        let strip = Set(KeySelectorKeyboardLayout.mediaStrip.keys.map(\.usage))
        XCTAssertTrue(
            expected.allSatisfy { strip.contains($0.usage) },
            "the strip carries mute, volume and the transport keys the catalogue names on the keyboard page"
        )
    }

    /// The board stays inside the groups a keyboard picture has a place for: the
    /// closed geometric ones, the number row's symbols, the editing keys that are
    /// printed on one (Escape, Tab, Backspace, Space, Caps Lock, Enter), and the
    /// media strip.
    ///
    /// Deliberately absent: **Power** (the generic-desktop keys are page 0x01, which
    /// ZMK's `validate_hid_usage` refuses — no keyboard will take them as a binding,
    /// and the list does not offer them either) and **Language** (the international
    /// row is the spec's own open question 5, settled here as *not drawn*).
    func testTheDrawnKeyboardCarriesOnlyKeysAKeyboardPictureHasAPlaceFor() {
        let drawnGroups = Set([
            KeycodeCatalogue.Group.letters, .digits, .symbols, .editing,
            .navigation, .function, .keypad, .modifiers, .media,
        ])

        for usage in drawnUsages {
            let entry = KeycodeCatalogue.entry(for: usage)
            XCTAssertNotNil(entry, "0x\(String(usage, radix: 16, uppercase: true)) is a catalogue row")
            if let entry {
                XCTAssertTrue(
                    drawnGroups.contains(entry.group),
                    "\(entry.short) is filed under \(entry.group.title), which has no place on the drawn keyboard"
                )
                XCTAssertNotEqual(entry.page, HIDUsage.genericDesktopPage, "\(entry.short) is on a page no ZMK binding accepts")
            }
        }
    }

    // MARK: - Criterion 2: a drawn key offers exactly what the list offers

    /// For every key on the board, the drawn view is pickable exactly when the list
    /// has a row for it, and the value it writes is that row's value.
    ///
    /// This is the "one catalogue, one write path" rule in one assertion: the board
    /// cannot offer a keycode the list refuses, and cannot resolve one to a different
    /// number than the list would write.
    func testADrawnKeyIsPickableExactlyWhenTheListOffersItAndWritesTheListsValue() {
        for model in [temper(), pagePrefixed()] {
            for key in KeySelectorKeyboardLayout.allKeys {
                let listed = model.option(forUsage: key.usage)
                let drawn = model.drawnKeyState(for: key)

                switch drawn {
                case .pickable(let option):
                    XCTAssertNotNil(listed, "\(option.short) is drawn as pickable, so the list offers it")
                    XCTAssertEqual(option.value, listed?.value, "and both write the same value")
                    XCTAssertEqual(option.usage, key.usage)
                case .unavailable(_, let reason):
                    XCTAssertNil(listed, "\(key.usage) is drawn as unavailable, so the list has no row for it")
                    XCTAssertEqual(reason, .notAdmitted, "an unfiltered board is only unavailable for the parameter's own reason")
                case .fictional:
                    XCTFail("the layout drew a usage the catalogue does not have")
                }
            }
        }
    }

    /// On a keyboard that spells its usages with a page, every drawn key is
    /// pickable — it writes the catalogue's whole value (`0x70014` for `Q`), not the
    /// flat id — because the only rows the list refuses there are the page-0x01
    /// power keys, which the board does not draw.
    func testAPagePrefixedKeyboardDrawsEveryKeyAsPickableWithThePagePrefixedValue() {
        let model = pagePrefixed()

        for key in KeySelectorKeyboardLayout.allKeys {
            guard case .pickable(let option) = model.drawnKeyState(for: key) else {
                XCTFail("\(key.usage) should be pickable on a page-prefixed keyboard")
                continue
            }
            XCTAssertEqual(option.value, key.usage, "the catalogue's own value, page prefix and all")
        }
    }

    /// The Temper's flat numbering is why the board draws disabled keys at all: its
    /// bare `0x6F` is Brightness Up, so the keyboard page's F20 cannot be offered —
    /// the list does not have it, so the board must not offer it either. It is drawn
    /// (a keyboard picture has an F row), disabled, and the reason is sayable.
    func testTheTemperDrawsTheKeysItCannotBindAsDisabledRatherThanOmittingThem() {
        let model = temper()

        let f20 = KeycodeCatalogue.entry(for: 0x7006F)
        XCTAssertEqual(f20?.short, "F20")
        let key = KeySelectorKeyboardLayout.allKeys.first { $0.usage == 0x7006F }
        XCTAssertNotNil(key, "the function row carries F20")
        guard let key, case .unavailable(let entry, let reason) = model.drawnKeyState(for: key) else {
            return XCTFail("F20 is drawn and not offerable")
        }
        XCTAssertEqual(entry.short, "F20")
        XCTAssertEqual(reason, .notAdmitted)
        XCTAssertNil(model.option(forUsage: 0x7006F), "and the list agrees")

        // The keys either side of it are offered, so the disabled key is the rule
        // rather than an excuse for a hole in the row.
        guard case .pickable(let f19) = model.drawnKeyState(for: KeySelectorKeyboardLayout.allKeys.first { $0.usage == 0x7006E }!) else {
            return XCTFail("F19 is offered")
        }
        XCTAssertEqual(f19.value, 0x6E)
    }

    /// A search narrows the board the same way it narrows the list: the matches stay
    /// pickable and everything else becomes an explicit "hidden by the search" rather
    /// than a quiet absence — so typing `cmd` on the drawn keyboard leaves two live
    /// keys and a reason for the rest.
    ///
    /// The rows it leaves live are asserted in the **catalogue's** spelling, so the
    /// model here is asked for `.text` (ticket 08). What this test is about is which
    /// rows the search keeps, and that answer must not move with a preference: the
    /// search matches the catalogue's own words under every convention. The *drawn*
    /// spelling is a different question, pinned in
    /// `KeySelectorTests.testTheRowsAreDrawnInTheDocumentsConvention` — and it has to
    /// be pinned there, because the default convention draws one `⌘` for both GUI
    /// keys, so a set of drawn labels could not tell two live rows from one.
    func testTheSearchDisablesTheKeysItExcludes() {
        var model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .text
        )
        model.setQuery("cmd")

        let gui = Set(["LGUI", "RGUI"])
        var pickable: [String] = []
        for key in KeySelectorKeyboardLayout.allKeys {
            switch model.drawnKeyState(for: key) {
            case .pickable(let option):
                pickable.append(option.short)
            case .unavailable(let entry, let reason):
                // The parameter's own verdict outranks the search's: a keycode this
                // keyboard will not take stays unavailable for that reason however it
                // is searched for.
                let admitted = model.option(forUsage: entry.usage) != nil
                XCTAssertEqual(
                    reason, admitted ? .filteredOut : .notAdmitted,
                    "\(entry.short) is hidden by the search only when the parameter admits it"
                )
            case .fictional:
                XCTFail("the layout drew a usage the catalogue does not have")
            }
        }
        XCTAssertEqual(Set(pickable), gui, "`cmd` leaves the GUI keys live and nothing else")
    }

    /// An empty search disables nothing the parameter admits: the board is the full
    /// board when nothing is typed.
    func testAnEmptySearchLeavesEveryAdmittedKeyPickable() {
        let model = temper()
        let pickable = KeySelectorKeyboardLayout.allKeys.filter {
            if case .pickable = model.drawnKeyState(for: $0) { return true }
            return false
        }

        XCTAssertEqual(pickable.count, model.options.filter { key in
            drawnUsages.contains(key.usage)
        }.count, "every offered key the board draws is live")
    }

    // MARK: - Criterion 1: the mode is the model's

    /// The drawn board is a *mode*, not a second modal: the sheet keeps one model,
    /// so the toggle cannot lose the catalogue, the search, or itself.
    func testTheModeSurvivesAndTheBoardIsTheSameCatalogueAsTheList() {
        var model = pagePrefixed()
        let listValues = model.options.map(\.value)

        model.setMode(.keyboard)
        model.setQuery("")
        XCTAssertEqual(model.mode, .keyboard)
        XCTAssertEqual(model.options.map(\.value), listValues, "the board reads the same offered values")

        let boardValues = KeySelectorKeyboardLayout.allKeys.compactMap { key -> UInt32? in
            guard case .pickable(let option) = model.drawnKeyState(for: key) else { return nil }
            return option.value
        }
        XCTAssertTrue(
            boardValues.allSatisfy(listValues.contains),
            "every value the board can write is a value the list offers"
        )
    }
}
