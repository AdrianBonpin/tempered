import Foundation

/// Every sentence a `StudioError` becomes, and the protocol's own name for it, in one
/// place.
///
/// ## Why one home
///
/// The typed error is the truth; the words are a reading of it. Six readers each kept
/// their own reading — a session that could not start (`EditorSession.describe`), a
/// route's action (`DocumentRailModel`), a save or discard (`UnsavedChanges`), a pool
/// change on each of the two fork-only routes, and a keymap import's report
/// (`KeymapArchiveApplier`) — and the switches drifted the way duplicated copy does:
/// the same failure was described with a different noun, a different tense, and in one
/// case a different promise about what would happen next. Adding a `StudioError` case
/// meant finding all six, and nothing failed if you found five.
///
/// So there is one switch per **voice** here, and a reader asks for its own voice. The
/// sentences are the ones the readers used, kept word for word: they are quoted in
/// tickets and asserted by tests, and a rewrite of copy is a design decision, not a
/// tidy-up.
///
/// ## What a voice is, and what it is not
///
/// A voice is *who is talking*, not *what happened*. `sessionStart` is a connection
/// that never became live, so it says "the device"; `save` and `change` are a live
/// keyboard refusing a write the user asked for, so they say "the keyboard" and what
/// became of the change; `archive` is one clause in a report about an import, so it is
/// lowercase and the caller closes it with its own punctuation; `action` is a route
/// that completes "…while Tempered tried to \(action)".
///
/// The voices are deliberately **exhaustive over `StudioError`**. Adding a case to the
/// enum stops them all compiling, which is the point: the compiler asks the copy
/// question once per reader instead of a release finding out.
extension StudioError {
    /// The voice a panel speaks in when it has to say what went wrong.
    enum Phrasing: Equatable, Sendable {
        /// A session that could not start: the handshake never went live, so the
        /// subject is "the device".
        case sessionStart

        /// A live keyboard refused what Tempered was doing, where the caller completes
        /// "…while Tempered tried to \(action)".
        case action(String)

        /// A **Save** or a **Discard Unsaved Changes** that did not land.
        case save

        /// A change to a route's pool. `noun` is what the pool is called in a sentence
        /// — "combos", "runtime behaviours" — because "does not implement _that_" is
        /// the wrong sentence for a user who just pressed a Combos control.
        case change(noun: String)

        /// One lowercase clause of an import's report, to be closed by the caller.
        case archive

        /// The keyboard's own **behaviour metadata** could not be read, so its
        /// keycaps keep raw `#id` labels. The only voice written for a failure that
        /// refuses no change: nothing the user asked for was lost, and what they see
        /// is a screen of numbers, so it says that instead of apologising for a write.
        case behaviourList
    }

    /// The failure in the words of `phrasing`'s reader.
    func userFacing(_ phrasing: Phrasing) -> String {
        switch phrasing {
        case .sessionStart: sessionStartCopy
        case .action(let action): actionCopy(action)
        case .save: saveCopy
        case .change(let noun): changeCopy(noun)
        case .archive: archiveCopy
        case .behaviourList: behaviourListCopy
        }
    }

    /// The protocol's name for this failure, or `nil` for the ones the protocol does
    /// not name — a transport failure is not an RPC error condition, and neither is a
    /// client-side refusal (`requestTooLarge`, `timedOut`, `transportClosed`,
    /// `unexpectedResponse`).
    ///
    /// Shown beside the sentence rather than translated away: the code is what the
    /// keyboard said, and a bug report can quote it.
    var protocolCode: String? {
        switch self {
        case .unlockRequired: "UNLOCK_REQUIRED"
        case .rpcNotFound: "RPC_NOT_FOUND"
        case .generic: "GENERIC"
        case .unrecognisedErrorCondition: "UNRECOGNISED"
        case .timedOut, .transportClosed, .requestTooLarge, .messageDecodeFailed,
             .messageEncodeFailed, .unexpectedResponse:
            nil
        }
    }

    /// The code a refusal record shows: `protocolCode` where the protocol named one,
    /// and otherwise Tempered's own label for what happened, because a record with an
    /// empty Code column reads as a request that was refused, when these four are the
    /// cases where nothing reached the protocol at all.
    ///
    /// The four local labels are the ones `LayerFailure` has always shown; the named
    /// cases are spelled exactly as the protos spell them, so the same failure never
    /// gets two spellings in one pane.
    var refusalCode: String {
        switch self {
        case .unlockRequired: "UNLOCK_REQUIRED"
        case .rpcNotFound: "RPC_NOT_FOUND"
        case .generic: "GENERIC"
        case .unrecognisedErrorCondition: "UNRECOGNISED"
        case .messageDecodeFailed: "MSG_DECODE_FAILED"
        case .messageEncodeFailed: "MSG_ENCODE_FAILED"
        case .requestTooLarge: "REQUEST TOO LARGE"
        case .timedOut: "TIMEOUT"
        case .transportClosed: "LINK CLOSED"
        case .unexpectedResponse: "UNEXPECTED RESPONSE"
        }
    }

    // MARK: - One switch per voice

    private var sessionStartCopy: String {
        switch self {
        case .unlockRequired:
            "The device refused a request because it is locked. Start an unlocked demo, or run the unlock gesture."
        case .rpcNotFound:
            "The device does not implement a request the session needs."
        case .timedOut:
            "The device stopped answering before the session finished starting. Try again."
        case .transportClosed:
            "The link to the device closed before the session started. Try again."
        case .requestTooLarge:
            "A session request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The device could not read a request the session sent. This is a bug in Tempered."
        case .generic:
            "The device failed a request without saying why. Try again."
        case .unrecognisedErrorCondition:
            "The device reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The device answered with something the session did not expect. Try again."
        }
    }

    private func actionCopy(_ action: String) -> String {
        switch self {
        case .unlockRequired:
            "The keyboard is locked, and a locked keyboard refuses this: unlock it, then try again."
        case .rpcNotFound:
            "This keyboard does not implement the operation Tempered used to \(action)."
        case .timedOut:
            "The keyboard stopped answering before Tempered could \(action)."
        case .transportClosed:
            "The link to the keyboard closed before Tempered could \(action)."
        case .requestTooLarge:
            "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read the request. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why, so Tempered could not \(action)."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect, so it could not \(action)."
        }
    }

    private var saveCopy: String {
        switch self {
        case .unlockRequired:
            "The keyboard is locked, and a locked keyboard refuses every write."
        case .rpcNotFound:
            "This keyboard does not implement that operation."
        case .timedOut:
            "The keyboard stopped answering before the request finished."
        case .transportClosed:
            "The link to the keyboard closed before the request finished."
        case .requestTooLarge:
            "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read the request. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect."
        }
    }

    private func changeCopy(_ noun: String) -> String {
        switch self {
        case .unlockRequired:
            "The keyboard is locked, so it refused the change. Unlock it and try again."
        case .rpcNotFound:
            "This keyboard does not implement \(noun)."
        case .timedOut:
            "The keyboard stopped answering, so the change was not made."
        case .transportClosed:
            "The link to the keyboard closed before the change was made."
        case .requestTooLarge:
            "The request was larger than this client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read a request Tempered sent. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect, so the change was not made."
        }
    }

    private var behaviourListCopy: String {
        switch self {
        case .unlockRequired:
            "The keyboard is locked, so it would not describe its behaviours. They are described once it is unlocked."
        case .rpcNotFound:
            "This keyboard does not implement the behaviour list, so its keycaps keep raw ids."
        case .timedOut:
            "The keyboard stopped answering before it described its behaviours, so its keycaps keep raw ids."
        case .transportClosed:
            "The link to the keyboard closed before it described its behaviours, so its keycaps keep raw ids."
        case .requestTooLarge:
            "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read the request. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why, so its keycaps keep raw ids."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise, so its keycaps keep raw ids."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect, so its keycaps keep raw ids."
        }
    }

    private var archiveCopy: String {
        switch self {
        case .unlockRequired:
            "the keyboard is locked, so it refused the write — unlock it and import again"
        case .rpcNotFound:
            "this keyboard does not implement that request"
        case .timedOut:
            "the keyboard stopped answering"
        case .transportClosed:
            "the link to the keyboard closed"
        case .requestTooLarge:
            "the request was larger than this client allows, which is a bug in Tempered"
        case .messageDecodeFailed, .messageEncodeFailed:
            "the keyboard could not read a request Tempered sent, which is a bug in Tempered"
        case .generic:
            "the keyboard failed the request without saying why"
        case .unrecognisedErrorCondition:
            "the keyboard reported an error Tempered does not recognise"
        case .unexpectedResponse:
            "the keyboard answered with something Tempered did not expect"
        }
    }
}
