import SwiftProtobuf
import XCTest
@testable import Tempered

/// The Key Selector: the list it offers, the search that narrows it, and the write
/// a pick makes.
///
/// Two halves, both about the seam ticket 09 owns — *Keycode naming + selection*:
///
/// - **The list is a projection of `KeycodeCatalogue`.** Same rows, under the
///   catalogue's own names, filed under the catalogue's own headings. The
///   completeness test below derives its expectation from the catalogue rather
///   than from the selector, so a keycode that exists and is not offered fails
///   here instead of going quietly missing.
/// - **A pick is a parameter write.** `KeymapModel.setParameter` is the path the
///   flat menu used, so a keycode chosen in the modal is one immediate write,
///   one undo step, and no advance — asserted against the Synthetic Temper's own
///   keymap rather than against the model's belief about it.
final class KeySelectorTests: XCTestCase {
    /// The whole catalogue, as one parameter: a keyboard whose metadata bounds both
    /// pages at their maxima. What the selector offers for this editor is the
    /// catalogue itself, minus the rows a keycode parameter cannot carry (below).
    private static let everything = BehaviourParameterEditor.hidUsage(
        keyboardMax: UInt32.max,
        consumerMax: UInt32.max
    )

    /// The `&kp` parameter the Synthetic Temper reports — keyboard usages to 0xE7,
    /// consumer usages to 0x29C — written in the flat numbering the demo fixtures
    /// use. The editor every demo-mode pick actually goes through.
    private static let temperKeycode = BehaviourParameterEditor.hidUsage(
        keyboardMax: 0xE7,
        consumerMax: 0x29C
    )

    /// The catalogue's own headings, in the order `Group.allCases` lists them.
    private static let headings = [
        "Letters", "Digits", "Symbols", "Editing", "Navigation",
        "Function keys", "Keypad", "Modifiers", "Media", "Power", "Language",
    ]

    /// What the device itself holds at one position — read afresh each time, because
    /// the keymap is a value snapshot and an undo changes the device, not the snapshot.
    ///
    /// `@MainActor` like the tests that call it: an XCTestCase is not `Sendable`, so a
    /// helper on it must not cross an isolation boundary.
    @MainActor
    private func deviceBinding(
        _ session: SyntheticDeviceSession,
        layer layerID: UInt32,
        key position: Int
    ) async throws -> BindingValue {
        let keymap = await session.device.keymap
        let layer = try XCTUnwrap(keymap.layers.first { $0.id == layerID })
        return BindingValue(layer.bindings[position])
    }

    // MARK: - Criterion 2: the whole catalogue, in the catalogue's groups

    /// Every keycode ZMK defines is offered, under the catalogue's name, in the
    /// catalogue's group — with the **three** exceptions no keyboard will take as a
    /// runtime binding.
    ///
    /// The exceptions are the generic-desktop power keys (`SYSTEM_POWER` and its two
    /// siblings, page `0x01`). ZMK's binding validation is per page
    /// (`validate_hid_usage` in `app/src/behavior.c`, which every Studio write goes
    /// through): it accepts the keyboard page and the consumer page and refuses every
    /// other page with "Unsupported HID usage page". Offering those three would be a
    /// row whose every click the keyboard refuses.
    func testTheListIsTheCataloguesEveryKeycodeTheKeyboardAccepts() {
        // The rows are drawn in whichever convention the document carries; this test is
        // about **which rows there are**, so it asks for the text one, where a row's
        // label and the catalogue's spelling are the same string. Drawing is pinned by
        // `testTheRowsAreDrawnInTheDocumentsConvention`.
        let model = KeySelectorModel(
            editor: Self.everything,
            usageEncoding: .pagePrefixed,
            modifierDisplay: .text
        )

        let refusedPage: Set<UInt32> = [0x10081, 0x10082, 0x10083]
        let expected = KeycodeCatalogue.entries.filter { !refusedPage.contains($0.usage) }
        XCTAssertEqual(refusedPage.count, 3, "the generic-desktop power keys")
        XCTAssertEqual(expected.count, 370, "373 catalogue keycodes, of which 370 are writable")

        XCTAssertEqual(model.options.map(\.usage), expected.map(\.usage), "every catalogue row, in the catalogue's order")
        XCTAssertEqual(model.options.map(\.short), expected.map(\.short), "under the catalogue's short spelling")
        XCTAssertEqual(model.options.map(\.group), expected.map(\.group), "in the catalogue's own group")
        XCTAssertEqual(
            model.options.map(\.value), expected.map(\.usage),
            "page-prefixed: the value a pick writes is the catalogue's own"
        )
        XCTAssertEqual(
            Set(model.options.map(\.value)).count, model.options.count,
            "and no value is offered twice — two rows that shared a value would write one key under two names"
        )
    }

    /// ZMK's 24 shifted aliases are offered as the keycodes they are: `EXCLAMATION`
    /// *is* `LS(NUMBER_1)`, `0x0207001E`, and a page-prefixed keyboard takes that as a
    /// single value — so a pick writes the wrapped usage and the keycap reads `!`.
    ///
    /// They were the one class of row the flat menu could never carry: it wrote one
    /// page id, which dropped the wrapping on the way (and the client's old clamp did
    /// the same, turning `&kp EXCL` into `&kp NUMBER_1`).
    func testAModifierWrappedAliasIsOfferedWithItsWrapping() {
        let model = KeySelectorModel(editor: Self.everything, usageEncoding: .pagePrefixed)

        let exclamation = model.options.first { $0.usage == 0x0207001E }
        XCTAssertEqual(exclamation?.short, "!")
        XCTAssertEqual(exclamation?.plain, "Exclamation Mark")
        XCTAssertEqual(exclamation?.value, 0x0207001E, "the whole wrapped value, not the `1` it wraps")
        XCTAssertEqual(HIDUsageName.label(0x0207001E), "!", "and it reads back as itself")

        XCTAssertTrue(model.options.contains { $0.usage == 0x7001E }, "the `1` it wraps is a keycode too")
    }

    /// A bare-speaking device cannot express a wrapping — its value carries the id
    /// alone — so the aliases are not offered there, rather than being offered as a
    /// plain `1` under a `!` label.
    func testAModifierWrappedAliasIsNotOfferedToABareKeyboard() {
        let model = KeySelectorModel(editor: Self.temperKeycode, usageEncoding: .bare)

        XCTAssertFalse(model.options.contains { $0.usage == 0x0207001E })
        XCTAssertFalse(model.options.contains { $0.short == "!" })
        XCTAssertTrue(model.options.contains { $0.usage == 0x7001E }, "the `1` it wraps is still offered")
    }

    /// The headings are the catalogue's, in the catalogue's order, and every
    /// offered row is filed under exactly one of them.
    func testTheGroupsAreTheCataloguesHeadings() {
        let model = KeySelectorModel(editor: Self.temperKeycode, usageEncoding: .bare)

        XCTAssertEqual(model.sections.map(\.title), Self.headings)
        XCTAssertEqual(model.sections.map(\.group), KeycodeCatalogue.Group.allCases)
        XCTAssertEqual(
            model.sections.flatMap(\.options).count, model.options.count,
            "every offered keycode is filed under a heading"
        )
        for section in model.sections {
            XCTAssertFalse(section.options.isEmpty, "\(section.title) has rows to draw")
            XCTAssertEqual(Set(section.options.map(\.value)).count, section.options.count)
        }
    }

    /// A bare-speaking device is offered only keycodes its own spelling reads back
    /// as itself — the same rule ticket 01 applied to the flat menu, now the gate
    /// for the whole modal: 0x6F is Brightness Up in the flat numbering, so F20 is
    /// not offered there, and the generic-desktop power keys have no bare spelling
    /// at all.
    func testTheTemperIsOfferedNothingItsSpellingWouldRename() {
        let model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .text
        )

        XCTAssertFalse(model.options.isEmpty)
        for option in model.options {
            // Read back in the catalogue's own spelling: this is the identity guard, and
            // it must say the same thing under every convention (see
            // `testReadingBackIsTheCataloguesQuestionWhateverTheRowsDraw`).
            XCTAssertEqual(
                HIDUsageName.label(option.value, display: .text), option.entry.short,
                "\(option.short) (0x\(String(option.value, radix: 16, uppercase: true))) reads back as itself"
            )
        }

        XCTAssertFalse(model.options.contains { $0.short == "F20" }, "bare 0x6F is Brightness Up")
        XCTAssertTrue(model.options.contains { $0.short == "BRI+" })
        XCTAssertFalse(
            model.options.contains { $0.usage == 0x10081 },
            "the generic-desktop power keys are page 0x01, which a bare value cannot name"
        )
        XCTAssertTrue(
            model.options.contains { $0.short == "Play/Pause" },
            "ZMK's keyboard-page extension is inside the flat numbering's reach"
        )
    }

    // MARK: - The modifier convention, and what it does and does not change

    /// The list **draws** the document's convention: the same row reads `⌘`, `⊞` or
    /// `LGUI` depending on the setting, and the sheet says `⌘` for the key the parameter
    /// currently holds, exactly as the keycap behind it does.
    ///
    /// This is the disagreement ticket 08 exists to prevent. A list that spelled `LGUI`
    /// beside a keycap drawing ⌘ would be two surfaces, one key, two names.
    func testTheRowsAreDrawnInTheDocumentsConvention() {
        let lgui = { (display: ModifierDisplay) -> KeySelectorOption? in
            KeySelectorModel(
                editor: Self.temperKeycode,
                usageEncoding: .bare,
                modifierDisplay: display
            ).option(for: 0xE3)
        }

        // Bare 0xE3 is `&kp LGUI` — the modifier row every convention renames.
        XCTAssertEqual(lgui(.macOS)?.short, "⌘", "the default draws macOS ligatures")
        XCTAssertEqual(lgui(.macOS)?.plain, "⌘", "and the icon convention spells both columns as the glyph")
        XCTAssertEqual(lgui(.macOS)?.voiceOverName, "⌘", "so the row is announced as the keycap reads")

        XCTAssertEqual(lgui(.windows)?.short, "⊞", "the Windows convention draws ⊞")
        XCTAssertEqual(lgui(.windows)?.voiceOverName, "⊞")

        XCTAssertEqual(lgui(.text)?.short, "LGUI", "text keeps v1's literal spelling")
        XCTAssertEqual(lgui(.text)?.plain, "Left GUI")
        XCTAssertEqual(lgui(.text)?.voiceOverName, "LGUI, Left GUI", "and says both of them")

        // The convention renames modifiers and nothing else: under macOS the rows whose
        // drawn spelling differs from the catalogue's are exactly the eight keycodes of
        // ⌃⌥⇧⌘, so no ordinary key is renamed by a preference.
        let model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .macOS
        )
        let renamed = model.options.filter { $0.short != $0.entry.short }
        XCTAssertEqual(
            Set(renamed.map(\.value)), [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7],
            "only the modifier rows are drawn in the glyph convention"
        )
        XCTAssertEqual(
            model.options.first { $0.usage == 0x700E8 }?.short, "Play/Pause",
            "an ordinary key keeps its catalogue spelling under every convention"
        )
    }

    /// **The bug this reconciliation fixes.** Which rows are offered is a question about
    /// the catalogue, so it must not move when the user changes a convention.
    ///
    /// Before the fix the offering asked the parameter path for options *labelled in the
    /// user's convention* and compared each label against the catalogue's spelling, so
    /// under the default (macOS) `"LGUI" == "⌘"` was false and all eight modifier
    /// keycodes — the ⌘⌥⌃⇧ an owner picks more than anything else — were filtered out of
    /// the list. Nothing about the offering may depend on the preference.
    func testTheOfferingIsTheSameUnderEveryConvention() {
        let models = ModifierDisplay.allCases.map {
            KeySelectorModel(
                editor: Self.temperKeycode,
                usageEncoding: .bare,
                modifierDisplay: $0
            )
        }
        // The rows' *identity* — which catalogue row, written as which value — is what
        // must not move; the drawn spelling is the whole difference between the models.
        let expected = models[0]
        for model in models.dropFirst() {
            XCTAssertEqual(
                model.options.map(\.usage), expected.options.map(\.usage),
                "the convention changes no row"
            )
            XCTAssertEqual(
                model.options.map(\.value), expected.options.map(\.value),
                "and no value — a pick writes the same keycode whatever the row is drawn as"
            )
            XCTAssertEqual(
                model.options.map(\.entry.short), expected.options.map(\.entry.short),
                "and each row still decodes to the same catalogue row"
            )
        }
        XCTAssertEqual(
            Set(models.map(\.modifierDisplay)), Set(ModifierDisplay.allCases),
            "and the three models really do differ in convention"
        )

        // The eight modifier keycodes, bare: `&kp LCTRL` is 0xE0 … `&kp RGUI` is 0xE7.
        let modifiers = Set(models[0].options.map(\.value).filter { (0xE0...0xE7).contains($0) })
        XCTAssertEqual(
            modifiers, [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7],
            "the selector offers ⌃⌥⇧⌘ and their right-hand twins under every convention"
        )
    }

    /// The search matches the **catalogue's** words whatever the rows are drawn as, so
    /// the words to type do not change with a setting: `cmd` and `left gui` go on
    /// finding `LGUI` while the row above them reads `⌘`.
    ///
    /// `⌘` is not a thing a keymap owner types, and it is not what ZMK calls the key, so
    /// a search that followed the convention would make the key unfindable by either of
    /// its real names.
    func testSearchFindsTheCatalogueWordsWhateverTheRowsDraw() {
        var model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .macOS
        )

        model.setQuery("cmd")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), [0xE3, 0xE7], "`cmd` still finds the GUI keys")
        XCTAssertEqual(
            model.sections.flatMap(\.options).map(\.short), ["⌘", "⌘"],
            "and the rows it found are drawn in the document's convention"
        )

        model.setQuery("left gui")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), [0xE3], "`left gui` finds the row too")

        model.setQuery("lgui")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), [0xE3], "and so does the catalogue's own short spelling")
    }

    // MARK: - Criterion 3: search speaks the words a keymap owner knows

    /// `cmd` finds LGUI, `play` finds the transport keys, `volume up` finds VOL+ —
    /// the modal searches the way a keymap does, in short spellings, plain
    /// spellings and every alias the catalogue carries.
    func testSearchFindsAKeycodeByShortNamePlainNameAndAlias() {
        var model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .text
        )

        // An alias, in the word the owner's keymap uses.
        model.setQuery("cmd")
        XCTAssertEqual(
            model.sections.flatMap(\.options).map(\.short), ["LGUI", "RGUI"],
            "`cmd` finds the GUI keys and nothing else"
        )
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), [0xE3, 0xE7])

        // Case-insensitive, because a search box is not a code editor.
        model.setQuery("CMD")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.short), ["LGUI", "RGUI"])

        // The plain spelling.
        model.setQuery("left gui")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), [0xE3])

        // A name ZMK publishes that the keycap shortens.
        model.setQuery("play")
        let play = model.sections.flatMap(\.options)
        XCTAssertTrue(play.contains { $0.value == 0xE8 && $0.plain == "Play/Pause" }, "`K_PP`, bare, is offered")
        XCTAssertTrue(play.contains { $0.value == 0xB0 && $0.plain == "Play" }, "the consumer Play key too")
        XCTAssertTrue(play.contains { $0.value == 0xCD && $0.plain == "Play/Pause" })

        // The short spelling.
        model.setQuery("VOL+")
        let short = model.sections.flatMap(\.options)
        XCTAssertTrue(short.contains { $0.value == 0xE9 && $0.plain == "Volume Up" }, "bare 0xE9 is the consumer VOL+")

        // And the plain one finds the same rows.
        model.setQuery("volume up")
        XCTAssertEqual(model.sections.flatMap(\.options).map(\.value), short.map(\.value))
        XCTAssertFalse(
            model.sections.flatMap(\.options).contains { $0.plain == "Volume Down" },
            "a key whose words are not the search is not a match"
        )
    }

    /// A miss is said out loud, an empty search is the whole list, and whitespace
    /// is not a search.
    func testAnEmptySearchIsTheWholeListAndAMissIsEmpty() {
        var model = KeySelectorModel(editor: Self.temperKeycode, usageEncoding: .bare)

        XCTAssertFalse(model.isEmpty)
        XCTAssertEqual(model.matches.count, model.options.count, "an empty search is every offered keycode")
        XCTAssertEqual(model.firstMatch, model.options.first)

        model.setQuery("zzz")
        XCTAssertTrue(model.isEmpty, "the sheet has a no-match state to draw")
        XCTAssertTrue(model.sections.isEmpty)
        XCTAssertNil(model.firstMatch, "and Return has nothing to pick")

        model.setQuery("   ")
        XCTAssertEqual(model.matches.count, model.options.count, "whitespace only is no search at all")
    }

    /// A narrowed list keeps its headings and their order, and drops the groups
    /// with nothing to show.
    func testAFilteredListKeepsTheHeadingsOrderAndDropsTheEmptyGroups() {
        var model = KeySelectorModel(editor: Self.temperKeycode, usageEncoding: .bare)
        model.setQuery("cmd")

        XCTAssertEqual(model.sections.map(\.group), [.modifiers])
        XCTAssertEqual(model.sections.map(\.title), ["Modifiers"])

        model.setQuery("e")
        let groups = model.sections.map(\.group)
        XCTAssertEqual(groups, KeycodeCatalogue.Group.allCases.filter(groups.contains), "headings stay in catalogue order")
    }

    // MARK: - Ticket 10's mode toggle, as data

    /// The view mode is the **model's**, so the drawn keyboard ticket 10 adds is a
    /// second rendering of one catalogue and one write path rather than a second
    /// piece of view state. A search does not reset it.
    func testTheViewModeIsTheModelsAndSurvivesASearch() {
        var model = KeySelectorModel(
            editor: Self.temperKeycode,
            usageEncoding: .bare,
            modifierDisplay: .text
        )

        XCTAssertEqual(KeySelectorViewMode.allCases, [.list, .keyboard])
        XCTAssertEqual(model.mode, .list, "the list is the mode the modal opens in")

        model.setMode(.keyboard)
        model.setQuery("cmd")

        XCTAssertEqual(model.mode, .keyboard, "the choice is not view-local state a redraw can drop")
        XCTAssertEqual(
            model.sections.flatMap(\.options).map(\.short), ["LGUI", "RGUI"],
            "and both modes read the same catalogue"
        )
    }

    // MARK: - Criterion 4: a pick is the existing parameter write

    /// The whole point of the control: a keycode picked in the modal is written by
    /// `KeymapModel.setParameter` — immediately, to the keyboard, as one undo step,
    /// without advancing the selection the way a behaviour assign does.
    @MainActor
    func testPickingAKeycodeWritesItThroughTheParameterPathAndIsUndoable() async throws {
        let session = SyntheticDeviceSession(persona: .temper)
        let client = StudioClient(transport: session.clientTransport, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        guard case .ready = model.state else {
            throw XCTSkip("the canvas did not load: \(model.state)")
        }
        model.select(key: 0)

        // What the editor's keycode control would open: the parameter's own editor,
        // in the device's own spelling.
        let draft = try XCTUnwrap(model.selectedDraft)
        let parameter = try XCTUnwrap(draft.visibleParameters.first)
        let selector = KeySelectorModel(editor: parameter.editor, usageEncoding: draft.usageEncoding)
        // Looked up by the **catalogue's** name: which row a value is must not depend on
        // the convention the sheet draws it in (the document's, macOS glyphs here).
        let lgui = try XCTUnwrap(selector.options.first { $0.entry.short == "LGUI" })
        XCTAssertEqual(lgui.value, 0xE3, "the bare spelling of `LGUI`")

        await model.setParameter(at: parameter.index, to: lgui.value, using: client)

        // The keyboard's own keymap is what changed.
        var written = try await deviceBinding(session, layer: 0, key: 0)
        XCTAssertEqual(written.param1, 0xE3, "the write reached the keyboard")
        XCTAssertEqual(written.behaviorID, 0, "and it kept the behaviour the key carried")

        // The canvas reads the key back in the document's convention — the app's
        // default (macOS glyphs), because this model was loaded without a preference.
        XCTAssertEqual(model.document?.label(forKey: 0, in: try XCTUnwrap(model.activeLayer)).primary, "⌘")
        XCTAssertEqual(model.selectedKey, 0, "tuning a keycode is not a reason to move on")
        XCTAssertTrue(model.canUndo, "a keycode picked in the modal is undoable like any other parameter write")

        await model.undo(using: client)
        written = try await deviceBinding(session, layer: 0, key: 0)
        XCTAssertEqual(written.param1, 0x14, "⌘Z wrote `Q` back")
        XCTAssertEqual(model.document?.label(forKey: 0, in: try XCTUnwrap(model.activeLayer)).primary, "Q")
    }

    /// Picking the keycode the key already carries is not a write: nothing goes on
    /// the wire and there is no undo step to take back.
    @MainActor
    func testPickingTheKeycodeTheKeyAlreadyCarriesIsNotAnEdit() async throws {
        let session = SyntheticDeviceSession(persona: .temper)
        let client = StudioClient(transport: session.clientTransport, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        model.select(key: 0)

        let draft = try XCTUnwrap(model.selectedDraft)
        let parameter = try XCTUnwrap(draft.visibleParameters.first)
        await model.setParameter(at: parameter.index, to: 0x14, using: client)

        XCTAssertFalse(model.canUndo, "the key already held `Q`, so there is nothing to undo")
    }

    // MARK: - Page-prefixed firmware: `K_PP` is a keycode, not Right GUI

    /// The whole point of the modal on a keyboard that spells its usages with a page:
    /// picking `K_PP` writes **0x700E8** and the keycap reads `Play/Pause`.
    ///
    /// This is the ticket-01 finding, end to end. ZMK's `&kp` metadata reports
    /// `keyboard_max` 0xE7 — the key *report's* range — and the client used to clamp a
    /// picked keycode to it, so the device held Right GUI (0x700E7) after someone chose
    /// Play/Pause. The firmware's own binding validation accepts a keyboard usage by
    /// page and id (`validate_hid_usage`, `app/src/behavior.c`: it refuses only id 0 on
    /// that page), so the clamp was the client inventing a key.
    @MainActor
    func testPickingKPPOnAPagePrefixedKeyboardWritesTheKeycodeItNames() async throws {
        let session = SyntheticDeviceSession(persona: .temper)
        let client = StudioClient(transport: session.clientTransport, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        // Give the session the spelling real firmware uses: `&kp Q` arrives as
        // 0x70014, not 0x14, and `KeymapDocument.usageEncoding` reads that off the
        // bindings the device sent.
        for (position, usage) in [(0, UInt32(0x70014)), (1, UInt32(0x7001A))] {
            try await client.setLayerBinding(
                layerID: 0,
                keyPosition: Int32(position),
                binding: .with {
                    $0.behaviorID = 0
                    $0.param1 = usage
                    $0.param2 = 0
                }
            )
        }

        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        guard case .ready = model.state else {
            throw XCTSkip("the canvas did not load: \(model.state)")
        }
        model.select(key: 0)

        let draft = try XCTUnwrap(model.selectedDraft)
        XCTAssertEqual(draft.usageEncoding, .pagePrefixed)
        let parameter = try XCTUnwrap(draft.visibleParameters.first)

        // The modal, opened from the keycode control.
        let selector = KeySelectorModel(editor: parameter.editor, usageEncoding: draft.usageEncoding)
        let playPause = try XCTUnwrap(selector.options.first { $0.usage == 0x700E8 })
        XCTAssertEqual(playPause.short, "Play/Pause", "the row is ZMK's `K_PLAY_PAUSE`")
        XCTAssertEqual(playPause.value, 0x700E8, "written with the page, not as a bare id")

        await model.setParameter(at: parameter.index, to: playPause.value, using: client)

        var written = try await deviceBinding(session, layer: 0, key: 0)
        XCTAssertEqual(
            written.param1, 0x700E8,
            "the keyboard holds Play/Pause — not 0x700E7, which is Right GUI"
        )
        XCTAssertEqual(
            model.document?.label(forKey: 0, in: try XCTUnwrap(model.activeLayer)).primary,
            "Play/Pause"
        )
        XCTAssertEqual(model.selectedKey, 0, "and the pick did not advance")
        XCTAssertTrue(model.canUndo)

        await model.undo(using: client)
        written = try await deviceBinding(session, layer: 0, key: 0)
        XCTAssertEqual(written.param1, 0x70014, "⌘Z wrote `Q` back")
    }
}
