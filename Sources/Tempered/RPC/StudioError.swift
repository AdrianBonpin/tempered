import SwiftProtobuf

/// Everything that can go wrong talking Studio to a keyboard, as distinct
/// cases — never strings to match on.
///
/// The wire answers a failed request with `zmk.meta.ErrorConditions`; that enum
/// maps one case to one case here. The client's own refusals (a local lock gate,
/// an oversized request, a timeout, a dead link) get cases of their own, so a
/// caller can tell "the keyboard refused" apart from "we never got an answer",
/// and the UI can key off `unlockRequired` alone.
enum StudioError: Error, Equatable, Sendable {
    /// The keyboard is locked: every write answers `UNLOCK_REQUIRED` until the
    /// `studio_unlock` gesture is done on the keyboard itself.
    ///
    /// Writes are not the only thing refused. On the wire it is every handler
    /// tagged `ZMK_STUDIO_RPC_HANDLER_SECURED` — the keymap and combos reads
    /// included, so a locked keyboard refuses `get_keymap` and `get_combos`
    /// (`app/src/studio/rpc.c` at the revision `config/west.yml` pins). That is
    /// what the Capability Probe's "deferred until unlock" verdict is made of:
    /// see `ProbedCapabilities.deferredUntilUnlock`.
    ///
    /// Also thrown locally — with no frame written — when a write is attempted
    /// while the session is locked, or before the lock state is known at all
    /// (fail closed; see `StudioClient`).
    case unlockRequired

    /// `RPC_NOT_FOUND`: the keyboard has no such subsystem or request. This is
    /// the Capability Probe's "unsupported" signal, and the only one there is
    /// (ADR 0002) — the protocol has no version negotiation.
    case rpcNotFound

    /// `GENERIC`: the keyboard failed the request and did not say more.
    case generic

    /// `MSG_DECODE_FAILED`: the keyboard could not parse the request. A client
    /// bug, not a user error.
    case messageDecodeFailed

    /// `MSG_ENCODE_FAILED`: the keyboard could not encode its answer.
    case messageEncodeFailed

    /// An error condition this client does not know — a newer firmware's. The
    /// raw code is kept so a log or a bug report can name it.
    case unrecognisedErrorCondition(code: Int)

    /// The request's serialized payload is larger than
    /// `StudioClientConfiguration.maximumRequestBytes`, so the client refused it
    /// before the transport saw a byte.
    case requestTooLarge(bytes: Int, limit: Int)

    /// No answer arrived within the request's timeout. The request was abandoned;
    /// its reply, should one ever land, is ignored.
    case timedOut(after: Duration)

    /// The link is gone, so the request cannot be answered.
    case transportClosed

    /// The keyboard answered, but not with the reply this call needed: a reply
    /// for a different subsystem, or an empty one.
    case unexpectedResponse
}

extension StudioError {
    /// Maps the wire's error conditions, one case to one case.
    init(_ condition: Zmk_Meta_ErrorConditions) {
        switch condition {
        case .generic: self = .generic
        case .unlockRequired: self = .unlockRequired
        case .rpcNotFound: self = .rpcNotFound
        case .msgDecodeFailed: self = .messageDecodeFailed
        case .msgEncodeFailed: self = .messageEncodeFailed
        case .UNRECOGNIZED(let code): self = .unrecognisedErrorCondition(code: code)
        }
    }
}

extension Zmk_Studio_RequestResponse {
    /// The typed failure the keyboard reported for this reply, if it reported
    /// one.
    ///
    /// A `meta` reply is never a success payload: either `no_response` (the
    /// request did its job without data) or `simple_error`.
    var metaError: StudioError? {
        guard case .meta(let meta) = subsystem,
              case .simpleError(let condition) = meta.responseType
        else { return nil }
        return StudioError(condition)
    }
}
