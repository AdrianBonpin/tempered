import XCTest
@testable import Tempered

/// Every sentence a `StudioError` becomes, pinned one arm at a time.
///
/// ## Why this file exists
///
/// `Sources/Tempered/RPC/StudioError+Copy.swift` gives each **voice** its own
/// switch — a session that could not start, a route's action, a save, a pool
/// change, an import's report, a refused behaviour list — and before this file only
/// `.change(noun:)` was asserted anywhere (`BehavioursModelTests`), so the other five
/// could be rewritten, mistranslated or emptied and the suite stayed green. That is
/// the wrong way round: these sentences are what a user sees when something went
/// wrong, and they are quoted in tickets.
///
/// All six voices have a table now, and the voices themselves are enumerated through an
/// exhaustive `switch` (`testEveryPhrasingVoiceIsEnumeratedAndSpeaksInItsOwnWords`), so a
/// seventh voice cannot be added without one.
///
/// ## Why the strings are written out here
///
/// A test that derived the expected sentence from the same switch would agree with
/// any regression, so every sentence below is copied by hand from the copy file as
/// it stands. Changing a sentence therefore has to change two places, which is
/// exactly what a deliberate copy decision looks like — and if a change was **not**
/// deliberate, this file is where it is caught.
///
/// The tables are exhaustive over `StudioError` on purpose. The production switches
/// are exhaustive too, so adding a case stops them compiling; a table here has one
/// row per case as well, so a new case cannot be added and left unpinned in the
/// voices that already have a table.
final class StudioErrorCopyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// `StudioError`'s ten cases, which every table below has exactly one row for.
    ///
    /// The three cases that carry a value are given one representative each: the
    /// associated value changes nothing about the wording, and the rows below pin
    /// that too (the sentence never repeats a timeout's duration, a byte count or an
    /// unknown error's code).
    private static let caseCount = 10

    /// Every row of `rows` is the sentence `voice` says for that error.
    private func assertVoice(
        _ voice: StudioError.Phrasing,
        says rows: [(error: StudioError, sentence: String)],
        line: UInt = #line
    ) {
        XCTAssertEqual(
            rows.count,
            Self.caseCount,
            "\(voice): one row per StudioError case, so no arm can go unpinned",
            line: line
        )
        for row in rows {
            XCTAssertEqual(
                row.error.userFacing(voice),
                row.sentence,
                "\(voice) for \(String(describing: row.error))",
                line: line
            )
        }
    }

    // MARK: - .sessionStart

    /// A connection that never became live says "the device", never "the keyboard":
    /// there is no keyboard yet, and the sentence's job is to say that starting again
    /// is the answer (`EditorSession.describe`).
    func testTheSessionStartVoiceSpeaksAboutTheDevice() {
        assertVoice(.sessionStart, says: [
            (
                .unlockRequired,
                "The device refused a request because it is locked. Start an unlocked demo, or run the unlock gesture."
            ),
            (.rpcNotFound, "The device does not implement a request the session needs."),
            (
                .timedOut(after: .seconds(5)),
                "The device stopped answering before the session finished starting. Try again."
            ),
            (
                .transportClosed,
                "The link to the device closed before the session started. Try again."
            ),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "A session request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
            ),
            (
                .messageDecodeFailed,
                "The device could not read a request the session sent. This is a bug in Tempered."
            ),
            (
                .messageEncodeFailed,
                "The device could not read a request the session sent. This is a bug in Tempered."
            ),
            (.generic, "The device failed a request without saying why. Try again."),
            (
                .unrecognisedErrorCondition(code: 99),
                "The device reported an error Tempered does not recognise."
            ),
            (
                .unexpectedResponse,
                "The device answered with something the session did not expect. Try again."
            ),
        ])

        // The other half of `describe`: a transport failure that happened before a
        // session existed is not a Studio error at all, and says what to fix instead
        // of which request failed.
        XCTAssertEqual(
            EditorSession.describe(BLELinkError.radioUnavailable(.poweredOff)),
            BLELinkError.radioUnavailable(.poweredOff).userFacing,
            "a link that never became a session speaks for itself"
        )
    }

    // MARK: - .action(String)

    /// A live keyboard refusing what Tempered was doing. `DocumentRailModel` completes
    /// "…while Tempered tried to \(action)", so the action has to appear in the sentence
    /// wherever the sentence promises it.
    func testTheActionVoiceEndsItsSentenceWithTheAction() {
        let action = "rename the layer"
        assertVoice(.action(action), says: [
            (
                .unlockRequired,
                "The keyboard is locked, and a locked keyboard refuses this: unlock it, then try again."
            ),
            (
                .rpcNotFound,
                "This keyboard does not implement the operation Tempered used to rename the layer."
            ),
            (
                .timedOut(after: .seconds(5)),
                "The keyboard stopped answering before Tempered could rename the layer."
            ),
            (
                .transportClosed,
                "The link to the keyboard closed before Tempered could rename the layer."
            ),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
            ),
            (
                .messageDecodeFailed,
                "The keyboard could not read the request. This is a bug in Tempered."
            ),
            (
                .messageEncodeFailed,
                "The keyboard could not read the request. This is a bug in Tempered."
            ),
            (
                .generic,
                "The keyboard failed the request without saying why, so Tempered could not rename the layer."
            ),
            (
                .unrecognisedErrorCondition(code: 99),
                "The keyboard reported an error Tempered does not recognise."
            ),
            (
                .unexpectedResponse,
                "The keyboard answered with something Tempered did not expect, so it could not rename the layer."
            ),
        ])
    }

    /// The same voice with a **different** action: the parameter lands in every arm
    /// that promises it, and the arms that do not mention an action are the same
    /// sentence whatever was being attempted. Pinning one substitution alone could be
    /// satisfied by a sentence with the action hard-coded.
    func testTheActionVoiceCarriesAnyActionItIsGiven() {
        let action = "import your keymap"

        XCTAssertEqual(
            StudioError.rpcNotFound.userFacing(.action(action)),
            "This keyboard does not implement the operation Tempered used to import your keymap."
        )
        XCTAssertEqual(
            StudioError.timedOut(after: .seconds(5)).userFacing(.action(action)),
            "The keyboard stopped answering before Tempered could import your keymap."
        )
        XCTAssertEqual(
            StudioError.transportClosed.userFacing(.action(action)),
            "The link to the keyboard closed before Tempered could import your keymap."
        )
        XCTAssertEqual(
            StudioError.generic.userFacing(.action(action)),
            "The keyboard failed the request without saying why, so Tempered could not import your keymap."
        )
        XCTAssertEqual(
            StudioError.unexpectedResponse.userFacing(.action(action)),
            "The keyboard answered with something Tempered did not expect, so it could not import your keymap."
        )

        // No action was attempted in this arm's sentence, so a different one changes
        // nothing: a lock refuses everything, and naming the action would suggest
        // another action might have been allowed.
        XCTAssertEqual(
            StudioError.unlockRequired.userFacing(.action("anything else")),
            StudioError.unlockRequired.userFacing(.action(action))
        )
    }

    // MARK: - .save

    /// A **Save** or **Discard Unsaved Changes** that did not land (`UnsavedChanges`).
    /// It says what became of the write, not what became of a route.
    func testTheSaveVoiceSaysWhatBecameOfTheWrite() {
        assertVoice(.save, says: [
            (.unlockRequired, "The keyboard is locked, and a locked keyboard refuses every write."),
            (.rpcNotFound, "This keyboard does not implement that operation."),
            (.timedOut(after: .seconds(5)), "The keyboard stopped answering before the request finished."),
            (.transportClosed, "The link to the keyboard closed before the request finished."),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
            ),
            (.messageDecodeFailed, "The keyboard could not read the request. This is a bug in Tempered."),
            (.messageEncodeFailed, "The keyboard could not read the request. This is a bug in Tempered."),
            (.generic, "The keyboard failed the request without saying why."),
            (
                .unrecognisedErrorCondition(code: 99),
                "The keyboard reported an error Tempered does not recognise."
            ),
            (.unexpectedResponse, "The keyboard answered with something Tempered did not expect."),
        ])
    }

    // MARK: - .archive

    /// One lowercase clause inside an import's report (`KeymapArchiveApplier` closes it
    /// with its own punctuation), so no sentence here starts a capital or ends a stop.
    func testTheArchiveVoiceIsOneLowercaseClauseForTheImportReport() {
        assertVoice(.archive, says: [
            (
                .unlockRequired,
                "the keyboard is locked, so it refused the write — unlock it and import again"
            ),
            (.rpcNotFound, "this keyboard does not implement that request"),
            (.timedOut(after: .seconds(5)), "the keyboard stopped answering"),
            (.transportClosed, "the link to the keyboard closed"),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "the request was larger than this client allows, which is a bug in Tempered"
            ),
            (
                .messageDecodeFailed,
                "the keyboard could not read a request Tempered sent, which is a bug in Tempered"
            ),
            (
                .messageEncodeFailed,
                "the keyboard could not read a request Tempered sent, which is a bug in Tempered"
            ),
            (.generic, "the keyboard failed the request without saying why"),
            (
                .unrecognisedErrorCondition(code: 99),
                "the keyboard reported an error Tempered does not recognise"
            ),
            (
                .unexpectedResponse,
                "the keyboard answered with something Tempered did not expect"
            ),
        ])
    }

    // MARK: - .behaviourList

    /// The newest voice, and the one with no write behind it: nothing the user asked
    /// for was lost, and what they see is a screen of `#id` labels. So every arm says
    /// what the missing metadata costs the screen rather than apologising for a write
    /// (`KeymapCanvasView` shows it beside the labels).
    func testTheBehaviourListVoiceSaysWhatTheRawIdsCost() {
        assertVoice(.behaviourList, says: [
            (
                .unlockRequired,
                "The keyboard is locked, so it would not describe its behaviours. They are described once it is unlocked."
            ),
            (
                .rpcNotFound,
                "This keyboard does not implement the behaviour list, so its keycaps keep raw ids."
            ),
            (
                .timedOut(after: .seconds(5)),
                "The keyboard stopped answering before it described its behaviours, so its keycaps keep raw ids."
            ),
            (
                .transportClosed,
                "The link to the keyboard closed before it described its behaviours, so its keycaps keep raw ids."
            ),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
            ),
            (
                .messageDecodeFailed,
                "The keyboard could not read the request. This is a bug in Tempered."
            ),
            (
                .messageEncodeFailed,
                "The keyboard could not read the request. This is a bug in Tempered."
            ),
            (
                .generic,
                "The keyboard failed the request without saying why, so its keycaps keep raw ids."
            ),
            (
                .unrecognisedErrorCondition(code: 99),
                "The keyboard reported an error Tempered does not recognise, so its keycaps keep raw ids."
            ),
            (
                .unexpectedResponse,
                "The keyboard answered with something Tempered did not expect, so its keycaps keep raw ids."
            ),
        ])
    }

    // MARK: - .change(noun:)

    /// A change to a route's **pool** (`CombosModel`, `BehavioursModel`). The noun is the
    /// pool's name in a sentence, because "does not implement _that_" is the wrong sentence
    /// for a user who just pressed a Combos control: the failure is about the thing they
    /// were editing.
    func testTheChangeVoiceNamesThePoolItCouldNotChange() {
        assertVoice(.change(noun: "combos"), says: [
            (
                .unlockRequired,
                "The keyboard is locked, so it refused the change. Unlock it and try again."
            ),
            (.rpcNotFound, "This keyboard does not implement combos."),
            (
                .timedOut(after: .seconds(5)),
                "The keyboard stopped answering, so the change was not made."
            ),
            (
                .transportClosed,
                "The link to the keyboard closed before the change was made."
            ),
            (
                .requestTooLarge(bytes: 4096, limit: 512),
                "The request was larger than this client allows. This is a bug in Tempered, not in your keyboard."
            ),
            (
                .messageDecodeFailed,
                "The keyboard could not read a request Tempered sent. This is a bug in Tempered."
            ),
            (
                .messageEncodeFailed,
                "The keyboard could not read a request Tempered sent. This is a bug in Tempered."
            ),
            (.generic, "The keyboard failed the request without saying why."),
            (
                .unrecognisedErrorCondition(code: 99),
                "The keyboard reported an error Tempered does not recognise."
            ),
            (
                .unexpectedResponse,
                "The keyboard answered with something Tempered did not expect, so the change was not made."
            ),
        ])
    }

    /// The other pool's word: the noun is the parameter and lands in the one arm that
    /// names it. Pinning a single noun could be satisfied by a sentence with "combos"
    /// hard-coded, which is the mistake this row exists to catch.
    func testTheChangeVoiceCarriesAnyNounItIsGiven() {
        XCTAssertEqual(
            StudioError.rpcNotFound.userFacing(.change(noun: "runtime behaviours")),
            "This keyboard does not implement runtime behaviours."
        )
    }

    // MARK: - The voices themselves

    /// Every voice `Phrasing` has, named through an **exhaustive switch**: adding a case
    /// to the enum stops this file compiling, so a new voice cannot arrive without a
    /// table above — the compiler asks the same question a user would, "who is talking
    /// here?", and refuses to move on until it is answered.
    ///
    /// The names are pinned so a voice cannot be renamed or dropped in passing, and the six
    /// readings of one failure are asserted distinct: a voice added by copying another
    /// would collapse into it, and the two would then be indistinguishable to a reader.
    func testEveryPhrasingVoiceIsEnumeratedAndSpeaksInItsOwnWords() {
        let voices: [StudioError.Phrasing] = [
            .sessionStart,
            .action("rename the layer"),
            .save,
            .change(noun: "combos"),
            .archive,
            .behaviourList,
        ]

        XCTAssertEqual(
            voices.map(Self.name(of:)),
            ["sessionStart", "action", "save", "change(combos)", "archive", "behaviourList"],
            "one entry per voice, and one table each above"
        )

        let readings = voices.map { StudioError.rpcNotFound.userFacing($0) }
        XCTAssertEqual(
            Set(readings).count,
            voices.count,
            "six voices, six readings of the same failure: \(readings)"
        )
    }

    /// The exhaustive switch behind `testEveryPhrasingVoiceIsEnumeratedAndSpeaksInItsOwn
    /// Words`. It is a `switch` and not a `String(describing:)` on purpose: a new case has
    /// to be named here, which is the only mechanism in Swift that makes "every voice has a
    /// table" something the compiler checks rather than something a comment promises.
    private static func name(of voice: StudioError.Phrasing) -> String {
        switch voice {
        case .sessionStart: "sessionStart"
        case .action: "action"
        case .save: "save"
        case .change(let noun): "change(\(noun))"
        case .archive: "archive"
        case .behaviourList: "behaviourList"
        }
    }

    // MARK: - The protocol's own names

    /// The code shown beside the sentence, and the codes with no code: the four the
    /// protocol names are spelled as the protos spell them, and the six client-side
    /// failures carry none — a timeout is not an RPC error condition, and a record that
    /// invented one would read as a refusal that never happened.
    func testOnlyTheProtocolsOwnFailuresCarryAProtocolCode() {
        XCTAssertEqual(StudioError.unlockRequired.protocolCode, "UNLOCK_REQUIRED")
        XCTAssertEqual(StudioError.rpcNotFound.protocolCode, "RPC_NOT_FOUND")
        XCTAssertEqual(StudioError.generic.protocolCode, "GENERIC")
        XCTAssertEqual(
            StudioError.unrecognisedErrorCondition(code: 99).protocolCode,
            "UNRECOGNISED"
        )

        XCTAssertNil(StudioError.timedOut(after: .seconds(5)).protocolCode, "a timeout never reached the protocol")
        XCTAssertNil(StudioError.transportClosed.protocolCode, "a closed link never reached the protocol")
        XCTAssertNil(
            StudioError.requestTooLarge(bytes: 4096, limit: 512).protocolCode,
            "the client refused the request before a frame existed"
        )
        XCTAssertNil(StudioError.messageDecodeFailed.protocolCode, "the keyboard's refusal, but not a named condition")
        XCTAssertNil(StudioError.messageEncodeFailed.protocolCode, "the keyboard's refusal, but not a named condition")
        XCTAssertNil(StudioError.unexpectedResponse.protocolCode, "the client's own reading of a reply")
    }
}
