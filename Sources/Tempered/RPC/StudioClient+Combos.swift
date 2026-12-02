import SwiftProtobuf

/// The combos subsystem's typed door: `get_combos`, `set_combo`, `add_combo`,
/// `remove_combo`.
///
/// The same rationale as `StudioClient+Surface`'s keymap and behaviour wrappers:
/// `request(_:)` stays the general door — the client must not grow a method per
/// proto tag — but the handful of calls the Combos route makes every time get a
/// name, so no caller re-implements the same envelope unpacking and the same
/// `unexpectedResponse` failure. Ticket 20's document export and import can read
/// and write combos through exactly these four.
///
/// Nothing here does correlation, gating or retrying: the lock gate, the timeout
/// and the request-size cap live in `StudioClient` itself, so a combo write is
/// refused on a locked keyboard exactly as any other write is.
///
/// **Every tag here is `ZMK_STUDIO_RPC_HANDLER_SECURED` in the firmware**, the read
/// included, so a locked keyboard answers `UNLOCK_REQUIRED` for `get_combos` — which
/// is why a route that reads this keys its load on the session's
/// `documentGeneration` and re-reads after an unlock.
extension StudioClient {
    /// `combos.get_combos` — the occupied slots, with their indices, and the two
    /// capacity numbers.
    ///
    /// The pool is **sparse**: an absent index is an empty slot and is not
    /// reported at all (the firmware's `encode_combos` skips a slot whose
    /// `combo_used` bit is clear). `ComboPool` keeps that shape.
    func getCombos() async throws -> Zmk_Combos_Combos {
        let reply = try await request(.with { $0.combos = .with { $0.getCombos = true } })
        guard case .combos(let combos) = reply.subsystem,
              case .getCombos(let pool) = combos.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return pool
    }

    /// `combos.set_combo` — write the combo occupying `index`, **creating it there
    /// if the slot is empty** (`zmk_combos_set` marks the slot used), which is how a
    /// client fills a sparse pool at an index of its choosing.
    ///
    /// A refused write still answers: the firmware reports a bad location, an
    /// unknown behaviour or bad parameters as an enum result, not as a meta error,
    /// so the result is returned rather than thrown.
    @discardableResult
    func setCombo(index: UInt32, combo: Zmk_Combos_Combo) async throws
        -> Zmk_Combos_SetComboResponse
    {
        let reply = try await request(
            .with {
                $0.combos = .with {
                    $0.setCombo = .with {
                        $0.index = index
                        $0.combo = combo
                    }
                }
            }
        )
        guard case .combos(let combos) = reply.subsystem,
              case .setCombo(let result) = combos.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `combos.add_combo` — create a combo in the **lowest free slot**, returning
    /// the index it took.
    ///
    /// Its failure code is flattened on purpose (the firmware's `add_combo` maps
    /// `combo_from_proto`'s three codes onto one `INVALID_PARAMETERS`), which is why
    /// the client validates before asking: it can tell a five-key chord from an
    /// unknown behaviour, and the add cannot.
    func addCombo(_ combo: Zmk_Combos_Combo) async throws -> Zmk_Combos_AddComboResponse {
        let reply = try await request(
            .with { $0.combos = .with { $0.addCombo = .with { $0.combo = combo } } }
        )
        guard case .combos(let combos) = reply.subsystem,
              case .addCombo(let result) = combos.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `combos.remove_combo` — free the slot at `index`.
    ///
    /// An out-of-range index and an already-empty slot answer the same
    /// `INVALID_INDEX`, because the firmware maps `-EINVAL` and `-ENOENT` together.
    func removeCombo(index: UInt32) async throws -> Zmk_Combos_RemoveComboResponse {
        let reply = try await request(
            .with { $0.combos = .with { $0.removeCombo = .with { $0.index = index } } }
        )
        guard case .combos(let combos) = reply.subsystem,
              case .removeCombo(let result) = combos.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }
}
