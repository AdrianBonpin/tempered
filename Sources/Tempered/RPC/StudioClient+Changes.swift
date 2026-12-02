import SwiftProtobuf

/// What one subsystem's `save_changes` achieved.
///
/// Deliberately **not** "the changes are saved now": the keyboard's RAM and its
/// NVS are different things, and the reply says only that this call wrote NVS.
/// What the Unsaved Changes indicator shows is the keyboard's own
/// `unsaved_changes_status_changed` notification, which may arrive later or — on
/// a wedged device — not at all. Keeping the two facts apart is what stops the
/// client from clearing an indicator on a promise it has not been given.
enum SaveChangesResult: Equatable, Sendable {
    /// The keyboard wrote its NVS. The indicator is unchanged until it says so.
    case saved

    /// The keyboard answered and refused. Its RAM is still ahead of NVS.
    case refused(SaveChangesRefusal)
}

/// Why a `save_changes` did not land.
///
/// The three subsystems declare the same four codes in their own namespaces
/// (`keymap`, `combos`, `behaviors`), so they are folded into one type here: a
/// caller reporting "the save failed" must not have to know which proto enum it
/// is holding.
enum SaveChangesRefusal: Equatable, Sendable {
    /// `SAVE_CHANGES_ERR_GENERIC`.
    case generic

    /// `SAVE_CHANGES_ERR_NOT_SUPPORTED` — this keyboard does not persist that
    /// subsystem.
    case notSupported

    /// `SAVE_CHANGES_ERR_NO_SPACE` — NVS is full, so nothing was written.
    case noSpace

    /// A code this client does not know, carried so it can be reported as itself
    /// rather than as a guess.
    case unrecognised(Int)

    /// In the user's terms, for the Unsaved Changes bar.
    var explanation: String {
        switch self {
        case .generic:
            "The keyboard could not save the changes."
        case .notSupported:
            "This keyboard does not support saving that subsystem."
        case .noSpace:
            "The keyboard's settings storage is full, so the changes were not saved."
        case .unrecognised(let code):
            "The keyboard answered with a result Tempered does not recognise (\(code))."
        }
    }
}

/// The Unsaved Changes conversation: one subsystem at a time, with types.
///
/// Each of the three editable subsystems has its own `check_unsaved_changes`,
/// `save_changes` and `discard_changes`, and the firmware tracks a dirty bit per
/// subsystem — the keymap's flag says nothing about the combos'. So these take a
/// `StudioSubsystem` and ask exactly one of them, and the caller (the session's
/// `UnsavedChanges` model) is what composes the three answers into "unsaved
/// changes" as a user sees it.
///
/// Nothing here caches a flag. `notifications()` is the source of truth for the
/// indicator; `hasUnsavedChanges(_:)` exists for a reader that needs one
/// authoritative answer at a moment (a test, or a route that has just loaded)
/// and is never polled.
extension StudioClient {
    /// `keymap`, `combos` or `behaviors`'s `save_changes`: write RAM to NVS.
    ///
    /// A refusal is an answer, not a transport failure: it comes back as
    /// `.refused`, so the caller can say why instead of showing a generic error.
    /// Only the lock gate, the transport, the timeout and a malformed reply
    /// throw.
    func saveChanges(_ subsystem: StudioSubsystem) async throws -> SaveChangesResult {
        switch subsystem {
        case .keymap:
            let response = try await keymap(.with { $0.saveChanges = true })
            guard case .saveChanges(let result) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            switch result.result {
            case .ok(let ok)?:
                return ok ? .saved : .refused(.generic)
            case .err(let code)?:
                return .refused(Self.refusal(code))
            case nil:
                throw StudioError.unexpectedResponse
            }

        case .combos:
            let response = try await combos(.with { $0.saveChanges = true })
            guard case .saveChanges(let result) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            switch result.result {
            case .ok(let ok)?:
                return ok ? .saved : .refused(.generic)
            case .err(let code)?:
                return .refused(Self.refusal(code))
            case nil:
                throw StudioError.unexpectedResponse
            }

        case .behaviors:
            let response = try await behaviors(.with { $0.saveChanges = true })
            guard case .saveChanges(let result) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            switch result.result {
            case .ok(let ok)?:
                return ok ? .saved : .refused(.generic)
            case .err(let code)?:
                return .refused(Self.refusal(code))
            case nil:
                throw StudioError.unexpectedResponse
            }
        }
    }

    /// `discard_changes` for one subsystem: reload RAM from NVS.
    ///
    /// The firmware's handler is synchronous and answers `true` — there is no
    /// error code for it — so a `false` reply is a protocol surprise and is
    /// thrown rather than treated as "discarded nothing".
    func discardChanges(_ subsystem: StudioSubsystem) async throws {
        switch subsystem {
        case .keymap:
            let response = try await keymap(.with { $0.discardChanges = true })
            guard case .discardChanges(let discarded) = response.responseType, discarded else {
                throw StudioError.unexpectedResponse
            }

        case .combos:
            let response = try await combos(.with { $0.discardChanges = true })
            guard case .discardChanges(let discarded) = response.responseType, discarded else {
                throw StudioError.unexpectedResponse
            }

        case .behaviors:
            let response = try await behaviors(.with { $0.discardChanges = true })
            guard case .discardChanges(let discarded) = response.responseType, discarded else {
                throw StudioError.unexpectedResponse
            }
        }
    }

    /// `check_unsaved_changes` for one subsystem: the keyboard's own answer,
    /// asked once.
    ///
    /// Not what the indicator reads — that is the notification — and not polled:
    /// this is here so a caller that needs the state at a specific moment (a
    /// test, or a route that has just loaded a document) can ask.
    func hasUnsavedChanges(_ subsystem: StudioSubsystem) async throws -> Bool {
        switch subsystem {
        case .keymap:
            let response = try await keymap(.with { $0.checkUnsavedChanges = true })
            guard case .checkUnsavedChanges(let hasChanges) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            return hasChanges

        case .combos:
            let response = try await combos(.with { $0.checkUnsavedChanges = true })
            guard case .checkUnsavedChanges(let hasChanges) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            return hasChanges

        case .behaviors:
            let response = try await behaviors(.with { $0.checkUnsavedChanges = true })
            guard case .checkUnsavedChanges(let hasChanges) = response.responseType else {
                throw StudioError.unexpectedResponse
            }
            return hasChanges
        }
    }

    /// One request/reply pair for the keymap subsystem, decoded.
    private func keymap(_ message: Zmk_Keymap_Request) async throws -> Zmk_Keymap_Response {
        let reply = try await request(.with { $0.keymap = message })
        guard case .keymap(let response) = reply.subsystem else {
            throw StudioError.unexpectedResponse
        }
        return response
    }

    /// One request/reply pair for the combos subsystem, decoded.
    private func combos(_ message: Zmk_Combos_Request) async throws -> Zmk_Combos_Response {
        let reply = try await request(.with { $0.combos = message })
        guard case .combos(let response) = reply.subsystem else {
            throw StudioError.unexpectedResponse
        }
        return response
    }

    /// One request/reply pair for the behaviours subsystem, decoded.
    private func behaviors(_ message: Zmk_Behaviors_Request) async throws -> Zmk_Behaviors_Response {
        let reply = try await request(.with { $0.behaviors = message })
        guard case .behaviors(let response) = reply.subsystem else {
            throw StudioError.unexpectedResponse
        }
        return response
    }

    // The three enums are field-for-field the same; the fold is written once per
    // type because Swift has no structural typing for enums.

    private static func refusal(_ code: Zmk_Keymap_SaveChangesErrorCode) -> SaveChangesRefusal {
        switch code {
        case .saveChangesErrOk, .saveChangesErrGeneric: .generic
        case .saveChangesErrNotSupported: .notSupported
        case .saveChangesErrNoSpace: .noSpace
        case .UNRECOGNIZED(let raw): .unrecognised(raw)
        }
    }

    private static func refusal(_ code: Zmk_Combos_SaveChangesErrorCode) -> SaveChangesRefusal {
        switch code {
        case .saveChangesErrOk, .saveChangesErrGeneric: .generic
        case .saveChangesErrNotSupported: .notSupported
        case .saveChangesErrNoSpace: .noSpace
        case .UNRECOGNIZED(let raw): .unrecognised(raw)
        }
    }

    private static func refusal(_ code: Zmk_Behaviors_SaveChangesErrorCode) -> SaveChangesRefusal {
        switch code {
        case .saveChangesErrOk, .saveChangesErrGeneric: .generic
        case .saveChangesErrNotSupported: .notSupported
        case .saveChangesErrNoSpace: .noSpace
        case .UNRECOGNIZED(let raw): .unrecognised(raw)
        }
    }
}
