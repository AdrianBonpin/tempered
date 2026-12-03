import XCTest
@testable import Tempered

/// The Keyboard Test's **chrome**, read as the values the pane draws: the header's pills, the one
/// clause that stays while capture is on, the line of dynamic facts under the canvas, and the
/// prose behind the ⓘ.
///
/// This is the density pass's own test file. The owner's complaint was *"too much words and shit
/// on the screen now"*, and the risk in answering it is quiet: a sentence that moves behind a
/// popover can also fall out of the app. So every caveat the surface used to print is asserted
/// here **as its sentence**, and each is asserted twice where it matters — once in **About this
/// test**, where a person reads it, and once in the spoken value a VoiceOver user hears without
/// opening anything.
final class KeyTestChromeTests: XCTestCase {
    // MARK: - The header

    /// Two pills beside the headline: which layer is drawn, and what capture is doing. The layer
    /// pill says **inferred** when it is, and names the layer when it is not — the label is never
    /// the inverse of the truth, and never claims a reading the protocol cannot give.
    func testTheHeaderPillsSayWhichLayerAndWhatCaptureIsDoing() throws {
        let inferred = KeyTestReporter.present(state: observing(pressed: [Self.b]), index: document.keyTestBindings)
        XCTAssertEqual(inferred.pills.map(\.identifier), ["keytest.layers.pill", "keytest.capture"])
        XCTAssertEqual(inferred.pills.first?.text, "Inferred layers")
        XCTAssertEqual(inferred.pills.first?.tone, .accent)
        XCTAssertTrue(
            inferred.pills.first?.spoken.contains("inferred") ?? false,
            "the pill abbreviates the inference, and speaks it in full: \(inferred.pills.first?.spoken ?? "")"
        )

        let drawn = KeyTestReporter.present(state: observing(pressed: [Self.a]), index: document.keyTestBindings)
        XCTAssertEqual(drawn.pills.first?.text, "KEY layer")
        XCTAssertEqual(drawn.pills.first?.tone, .neutral)

        // No keymap, nothing to name: the layer pill is absent rather than empty.
        let noKeymap = KeyTestReporter.present(state: observing(pressed: []), index: nil)
        XCTAssertEqual(noKeymap.pills.map(\.identifier), ["keytest.capture"])
    }

    /// What capture is doing, in two or three words — including the consent that is missing,
    /// which is a state a person has to act on and not a neutral "off".
    func testTheCapturePillNamesEveryStateOfCapture() {
        XCTAssertEqual(capturePill(of: observing(pressed: [])), "Capture off")
        XCTAssertEqual(capturePill(of: observing(pressed: [], accessibility: .notDetermined)), "Needs Accessibility")
        XCTAssertEqual(capturePill(of: capturing()), "Capturing")
    }

    /// While keys are held back the header adds **one clause** — the escape that needs no click —
    /// and words no more than that. Every other state has no clause at all.
    func testTheEscapeClauseAppearsOnlyWhileCapturingAndIsNotAParagraph() throws {
        let off = KeyTestReporter.present(state: observing(pressed: []), index: document.keyTestBindings)
        XCTAssertNil(off.captureClause, "capture is off, so there is nothing to escape")

        let on = KeyTestReporter.present(state: capturing(), index: document.keyTestBindings)
        let clause = try XCTUnwrap(on.captureClause)
        XCTAssertEqual(clause, "\(KeyTestCaptureChord.display) releases")
        XCTAssertLessThanOrEqual(
            clause.count,
            24,
            "the clause beside the Capturing pill is a clause, not the paragraph the surface used to carry: \(clause)"
        )
        XCTAssertEqual(on.pills.last?.text, "Capturing")
    }

    /// A state a person has to act on keeps its reason **on screen**: the header's note line
    /// carries the same paragraph as the presentation, so the button and the reason for it are
    /// read together. While the test is watching a keymap there is nothing to explain, so the
    /// note is empty and the pills say what is on.
    func testTheHeaderKeepsItsReasonOnScreenUntilThereIsAKeymapWatched() {
        let watching = KeyTestReporter.present(state: observing(pressed: []), index: document.keyTestBindings)
        XCTAssertNil(watching.headerNote)
        XCTAssertTrue(watching.detail.contains("shown by inference"), watching.detail)

        let seized = KeyTestReporter.present(state: seized(), index: document.keyTestBindings)
        XCTAssertEqual(seized.headerNote, seized.detail)
        XCTAssertTrue(seized.headerNote?.contains("kIOReturnExclusiveAccess") ?? false)

        // Watching with nothing to draw is the case the note line exists for: the keymap is still
        // loading, and a header without a reason over a blank pane is the failure this surface
        // must not be.
        let loading = KeyTestReporter.present(state: observing(pressed: []), index: nil)
        XCTAssertEqual(loading.headerNote, loading.detail)
        XCTAssertTrue(loading.headerNote?.contains("still loading") ?? false, loading.detail)
    }

    // MARK: - About this test

    /// Every limit the surface used to print around the canvas is in the ⓘ, in its own words.
    ///
    /// This is the honesty mechanism the density pass had to keep: the words may move, they may
    /// not be summarised away. Each assertion names the sentence a person has to be able to read.
    func testAboutCarriesEveryLimitVerbatim() {
        let inferred = KeyTestReporter.present(state: observing(pressed: [Self.b]), index: document.keyTestBindings)
        let about = inferred.about()
        let prose = about.sections.map(\.prose).joined(separator: " ")

        // The route's developer-facing line, moved out of the header above the canvas.
        XCTAssertEqual(KeyTestAbout.title, "About this test")
        XCTAssertEqual(KeyTestAbout.route, "IOHIDManager · observer only")

        // The inference, and the press that forced it (which used to be a tooltip only).
        XCTAssertTrue(
            prose.contains("The layer is shown by inference, because the Studio protocol cannot report which layer is on."),
            prose
        )
        XCTAssertTrue(prose.contains("Showing NAV, inferred"), prose)

        // Capture's scope, by name, and the escape that needs no click.
        XCTAssertTrue(prose.contains("for every keyboard, not only RanTemper"), prose)
        XCTAssertTrue(prose.contains("\(KeyTestCaptureChord.display) is never swallowed"), prose)
        XCTAssertTrue(prose.contains("because macOS reports no per-keyboard attribution"), prose)

        // The unobservable rule, and — on a layer that hides keys — this layer's own keys named.
        XCTAssertTrue(prose.contains(KeyTestUnobservable.standing), prose)

        // The sentences behind the footer's shared-binding count, and the layer's own hidden
        // keys: `C` glows on both layers, and the drawn KEY layer carries `&mo` and `&trans`.
        let shared = KeyTestReporter.present(state: observing(pressed: [Self.c]), index: document.keyTestBindings)
        let sharedProse = shared.about().sections.map(\.prose).joined(separator: " ")
        XCTAssertTrue(sharedProse.contains("is bound to 2 keys"), sharedProse)
        XCTAssertTrue(sharedProse.contains("so both glow"), sharedProse)
        XCTAssertTrue(sharedProse.contains("is transparent (&trans)"), sharedProse)
        XCTAssertTrue(sharedProse.contains("switch layers"), sharedProse)
    }

    /// The sections keep the identifiers the sentences had when they were drawn around the
    /// canvas, so a test that looked for a caveat still finds it — one click deeper.
    func testAboutKeepsTheIdentifiersTheSentencesHad() {
        let shared = KeyTestReporter.present(state: observing(pressed: [Self.c]), index: document.keyTestBindings).about()
        let sharedIds = Set(shared.sections.map(\.id))
        for id in [
            "keytest.about.situation", "keytest.capture.detail", "keytest.capture.standing",
            "keytest.unobservable.standing", "keytest.shared-binding",
        ] {
            XCTAssertTrue(sharedIds.contains(id), "the ⓘ lost \(id): \(sharedIds)")
        }

        // The inference's own reason, on the presentation whose layer was inferred.
        let inferred = KeyTestReporter.present(state: observing(pressed: [Self.b]), index: document.keyTestBindings).about()
        XCTAssertTrue(
            inferred.sections.contains { $0.id == "keytest.about.layer" },
            "the ⓘ lost the sentence that justifies the inferred layer: \(inferred.sections.map(\.id))"
        )
    }

    /// The two state-specific paragraphs a person may have to act on are in the ⓘ as well: the
    /// consent's own words, and why the keymap could not be read.
    func testAboutCarriesTheConsentTextAndAKeymapFailure() {
        let needsConsent = KeyTestReporter.present(state: needsConsentState(), index: nil)
        let about = needsConsent.about(keymapFailure: "Tempered could not read the keymap for the test.")
        let prose = about.sections.map(\.prose).joined(separator: " ")

        XCTAssertTrue(prose.contains("never at launch"), prose)
        XCTAssertTrue(prose.contains("Tempered could not read the keymap for the test."), prose)
        XCTAssertTrue(about.sections.contains { $0.id == "keytest.keymap.failed" }, "\(about.sections.map(\.id))")
    }

    // MARK: - The footer's line

    /// Nothing dynamic, nothing drawn: a layer that hides no key and a press no two keys share
    /// needs no footnote, and the canvas has the room.
    func testTheFooterIsAbsentWhenThereIsNothingDynamic() {
        let quiet = KeyTestReporter.present(state: observing(pressed: []), index: quietDocument.keyTestBindings)
        XCTAssertNil(quiet.footer)

        // Also absent when there is no canvas to sit under.
        XCTAssertNil(KeyTestReporter.present(state: observing(pressed: []), index: nil).footer)
    }

    /// The two facts that change: how many keys share the press in hand, and how many this layer
    /// hides from the test. Counts, not sentences — the sentences are in the ⓘ and in the spoken
    /// value of each count.
    func testTheFooterCountsTheSharedBindingsAndTheUnobservableKeys() throws {
        let glowing = KeyTestReporter.present(state: observing(pressed: [Self.c]), index: document.keyTestBindings)
        let footer = try XCTUnwrap(glowing.footer)
        XCTAssertEqual(footer.sharedBindings, "1 key shares a binding")
        XCTAssertEqual(footer.unobservable, "2 unobservable keys")
        XCTAssertTrue(
            footer.spoken.contains("is bound to 2 keys"),
            "the count speaks the sentences behind it, so VoiceOver hears which keys: \(footer.spoken)"
        )

        let many = KeyTestReporter.present(
            state: observing(pressed: [Self.c, Self.a]),
            index: document.keyTestBindings
        )
        XCTAssertEqual(many.footer?.sharedBindings, "1 key shares a binding", "A is bound once, so only C is shared")
    }

    /// The ordinary shape of the strip: two facts, one line, whatever they say.
    func testTheFooterSaysBothFactsInOneLine() throws {
        let footer = try XCTUnwrap(
            KeyTestReporter.present(state: observing(pressed: [Self.c]), index: document.keyTestBindings).footer
        )
        XCTAssertFalse(footer.isEmpty)
        XCTAssertNotNil(footer.sharedBindings)
        XCTAssertNotNil(footer.unobservable)
    }

    // MARK: - What a screen reader hears without opening anything

    /// The three caveats are announced by the surface itself: the header says the layer is
    /// **inferred**, the capture pill says capture is global with the escape chord, and the
    /// canvas carries the unobservable rule. None of them needs the ⓘ opened.
    func testTheThreeCaveatsAreSpokenWithoutOpeningAbout() throws {
        let presentation = KeyTestReporter.present(
            state: capturing(pressed: [Self.b]),
            index: document.keyTestBindings
        )
        let canvas = try XCTUnwrap(presentation.canvas)

        // 1. The inference — the header's spoken value, and the canvas's.
        XCTAssertTrue(presentation.accessibilityValue.contains("shown by inference"), presentation.accessibilityValue)
        XCTAssertTrue(canvas.accessibilityValue.contains("inferred"), canvas.accessibilityValue)

        // 2. Capture's scope and its escape — the pill's spoken value.
        let capturePill = try XCTUnwrap(presentation.pills.last)
        XCTAssertEqual(capturePill.identifier, "keytest.capture")
        XCTAssertTrue(capturePill.spoken.contains("for every keyboard, not only RanTemper"), capturePill.spoken)
        XCTAssertTrue(capturePill.spoken.contains(KeyTestCaptureChord.display), capturePill.spoken)

        // 3. The unobservable rule — the canvas's, because the footer that used to print it now
        // prints a count.
        XCTAssertTrue(
            canvas.accessibilityValue.contains(KeyTestUnobservable.standing),
            "the rule is spoken beside the canvas, not only written in the ⓘ: \(canvas.accessibilityValue)"
        )
    }

    // MARK: - Fixtures

    private static func usage(_ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: HIDUsage.keyboardPage, id: id)
    }

    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
    ]

    /// `A`, `B` and `C`: `A` is bound on KEY only, `B` on NAV only (so pressing it infers the
    /// layer), and `C` on both (so it glows two keycaps). Key 1 is a layer switch and key 2 is
    /// `&trans`, which are the two unobservable kinds on the drawn layer.
    private static let a = KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04)
    private static let b = KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05)
    private static let c = KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x06)

    private var document: KeymapDocument {
        KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [
                        BindingValue(behaviorID: 0, param1: Self.usage(0x04), param2: 0),
                        BindingValue(behaviorID: 3, param1: 1, param2: 0),
                        BindingValue(behaviorID: 2, param1: 0, param2: 0),
                        BindingValue(behaviorID: 0, param1: Self.usage(0x06), param2: 0),
                    ]
                ),
                KeymapLayer(
                    id: 1,
                    name: "NAV",
                    bindings: [
                        BindingValue(behaviorID: 0, param1: Self.usage(0x05), param2: 0),
                        BindingValue(behaviorID: 0, param1: Self.usage(0x06), param2: 0),
                    ]
                ),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
    }

    /// A keymap with nothing hidden and nothing shared: no `&trans`, no layer key, and every key
    /// bound once — the state in which the footer has nothing to say.
    private var quietDocument: KeymapDocument {
        KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [
                        BindingValue(behaviorID: 0, param1: Self.usage(0x04), param2: 0),
                        BindingValue(behaviorID: 0, param1: Self.usage(0x05), param2: 0),
                    ]
                )
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
    }

    private func capturePill(of state: KeyTestState) -> String? {
        KeyTestReporter.present(state: state, index: document.keyTestBindings).pills.last?.text
    }

    /// Watching, with these keys down.
    private func observing(pressed: [KeyTestUsage], accessibility: AccessibilityAccess = .granted) -> KeyTestState {
        var state = KeyTestState(offer: .offered(.usb(name: "RanTemper", identity: .keyboard())))
        state.apply(.access(.granted))
        state.apply(.interfaces([.usbKeyboard()]))
        state.apply(.capture(.observing(interfaceCount: 1)))
        state.apply(.consentChecked(accessibility))
        state.apply(.pressed(pressed))
        return state
    }

    /// The same, with the event tap installed: keys are being held back.
    private func capturing(pressed: [KeyTestUsage] = []) -> KeyTestState {
        var state = observing(pressed: pressed)
        state.apply(.enableRequested(windowIsFrontmost: true))
        state.apply(.installSucceeded)
        return state
    }

    /// Watching nothing: another app holds the keyboard.
    private func seized() -> KeyTestState {
        var state = observing(pressed: [])
        state.apply(.capture(.seized(deviceName: "RanTemper")))
        return state
    }

    /// Input Monitoring has not been granted, so nothing is watched yet.
    private func needsConsentState() -> KeyTestState {
        var state = KeyTestState(offer: .offered(.usb(name: "RanTemper", identity: .keyboard())))
        state.apply(.access(.notDetermined))
        return state
    }
}
