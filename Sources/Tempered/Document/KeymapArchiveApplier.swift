import SwiftProtobuf

/// Runs a `KeymapArchivePlan` against a live keyboard, one write at a time, and reports
/// what each one did.
///
/// ## The same writes the editor makes
///
/// Every step is the call a route already makes:
///
/// | Step | The editor's own write |
/// | --- | --- |
/// | create a runtime behaviour | `behaviors.add_custom_behavior` (`BehavioursModel.beginCreate`) |
/// | write its config | `behaviors.set_custom_behavior`, split by `BehaviourConfigPlan` (`BehavioursModel.save`) |
/// | write a binding | `keymap.set_layer_binding` (`KeymapModel.send`) |
/// | write a combo | `combos.set_combo` (`CombosModel.save`) |
///
/// There is deliberately no second write path: an import cannot do something the editor
/// cannot, which is what keeps the lock gate, the request-size cap, the timeout and the
/// device's own validation true of an import for free. It also means an import raises
/// **Unsaved Changes** exactly as those writes do — each of them is a RAM write, and the
/// keyboard announces the flip itself; nothing here invents a dirty flag.
///
/// ## No transaction, and the honest answer to that
///
/// The protocol has none, so this applies the plan in order and **stops at the first
/// refusal**. Stopping rather than pressing on is a choice, and it is the one that keeps
/// the report reproducible: a document applied to a keyboard is a deterministic sequence
/// of writes, so the first refusal names the first thing to fix, and applying it again
/// gets further rather than re-walking a different path. Everything after the refusal is
/// reported as `notAttempted`, which is the difference between "the keyboard was left
/// alone" and "the keyboard was left as it was at that point".
///
/// A single item can still land partly: a behaviour's config travels as several
/// requests, so a refusal on batch two leaves batch one applied. That is reported on the
/// item — "created in slot 18, and the first 1 of 3 config requests were applied" — rather
/// than rounded into success or failure.
enum KeymapArchiveApplier {
    /// Applies `plan`, one write at a time, and reports every item.
    ///
    /// `nonisolated` and `async`: the Swift concurrency runtime runs it off the main
    /// actor, and every request is an `await` on the `StudioClient` actor, so a
    /// several-hundred-write import never blocks the UI (spec: "the UI never blocks on RPC
    /// I/O").
    static func applying(_ plan: KeymapArchivePlan, using client: StudioClient) async
        -> KeymapArchiveOutcome
    {
        var items: [KeymapArchiveOutcome.Item] = []
        var stopped = false

        // A runtime behaviour the document creates gets the id the keyboard claims. Until
        // then the document's own id stands in: on the keyboard the document came from —
        // and on a fresh session of the same model — the reply's id *is* the document's,
        // and for a behaviour the keyboard already holds the two are the same by
        // validation.
        var appliedIDs: [UInt32: UInt32] = [:]

        for step in plan.steps {
            let item = step.item
            guard !stopped else {
                items.append(.init(label: item.label, status: .notAttempted, detail: nil))
                continue
            }

            let result = await perform(
                step,
                using: client,
                appliedIDs: &appliedIDs
            )
            switch result {
            case .applied(let detail):
                items.append(.init(label: item.label, status: .applied, detail: detail))
            case .failed(let detail):
                items.append(.init(label: item.label, status: .failed, detail: detail))
                stopped = true
            }
        }

        items.append(contentsOf: plan.unchanged.map {
            .init(label: $0.label, status: .unchanged, detail: nil)
        })
        items.append(contentsOf: plan.leftAlone.map {
            .init(label: $0.label, status: .leftAlone, detail: $0.detail)
        })

        return KeymapArchiveOutcome(items: items, notes: plan.notes)
    }

    /// One step's fate.
    private enum Result {
        case applied(String?)
        case failed(String)
    }

    /// One write, or the short series of writes one item needs.
    private static func perform(
        _ step: KeymapArchivePlan.Step,
        using client: StudioClient,
        appliedIDs: inout [UInt32: UInt32]
    ) async -> Result {
        switch step {
        case .createCustomBehaviour(let behaviour, let config):
            return await create(behaviour, config: config, using: client, appliedIDs: &appliedIDs)

        case .writeCustomBehaviour(let behaviour, let config):
            return await writeConfig(
                behaviour,
                config: config,
                id: appliedIDs[behaviour.id] ?? behaviour.id,
                using: client
            )

        case .writeBinding(let layerID, _, let position, let binding, let source):
            let behaviorID: Int32
            switch source {
            case .device(let id):
                behaviorID = id
            case .documentCustomBehaviour(let documentID):
                behaviorID = Int32(bitPattern: appliedIDs[documentID] ?? documentID)
            }
            return await writeBinding(
                binding,
                behaviorID: behaviorID,
                layerID: layerID,
                position: position,
                using: client
            )

        case .writeCombo(let combo):
            return await writeCombo(combo, using: client)
        }
    }

    // MARK: - Runtime behaviours

    /// Claims a spare of the behaviour's kind, then names and configures it.
    ///
    /// Two requests at least, and that is the protocol's shape rather than a choice: a
    /// spare is invisible until it is claimed, so the schema that says how to render a
    /// behaviour does not exist until after the claim (see `BehavioursModel`). The claim
    /// carries no seed config — which also keeps it inside the client's frame budget —
    /// and the config follows through `BehaviourConfigPlan`, the editor's own splitter.
    private static func create(
        _ behaviour: KeymapArchive.CustomBehaviour,
        config: [KeymapArchive.ConfigField],
        using client: StudioClient,
        appliedIDs: inout [UInt32: UInt32]
    ) async -> Result {
        let reply: Zmk_Behaviors_AddCustomBehaviorResponse
        do {
            reply = try await client.addCustomBehavior(
                kind: behaviour.kind,
                displayName: behaviour.displayName,
                config: []
            )
        } catch {
            return .failed(sentence(for: error))
        }

        let claimedID: UInt32
        switch reply.result {
        case .ok(let details):
            claimedID = details.id
        case .err(.addCustomBehaviorErrNoSpace):
            return .failed(
                """
                This keyboard has no \(behaviour.kind) slot free any more, so it was not \
                created. (ADD_CUSTOM_BEHAVIOR_ERR_NO_SPACE)
                """
            )
        case .err(.addCustomBehaviorErrInvalidParameters):
            return .failed(
                """
                The keyboard refused the values this \(behaviour.kind) was seeded with. \
                (ADD_CUSTOM_BEHAVIOR_ERR_INVALID_PARAMETERS)
                """
            )
        case .err(.addCustomBehaviorErrGeneric):
            return .failed(
                "The keyboard failed to create the \(behaviour.kind) without saying why. (ADD_CUSTOM_BEHAVIOR_ERR_GENERIC)"
            )
        case .err(let code):
            return .failed("The keyboard refused to create the behaviour (\(code)).")
        case nil:
            return .failed(
                "The keyboard answered the create with something Tempered did not expect, so nothing was created."
            )
        }

        appliedIDs[behaviour.id] = claimedID
        let landed = await writeConfig(
            behaviour,
            config: config,
            id: claimedID,
            using: client,
            createdIn: claimedID
        )
        return landed
    }

    /// Names and configures an existing runtime behaviour, in as many requests as the
    /// frame budget needs.
    ///
    /// The batch split and the "which of them landed" accounting are the editor's own
    /// (`BehaviourConfigPlan`, and `BehavioursModel.failWrite`'s honesty about a partial
    /// save) restated for an outcome instead of a notice.
    private static func writeConfig(
        _ behaviour: KeymapArchive.CustomBehaviour,
        config: [KeymapArchive.ConfigField],
        id: UInt32,
        using client: StudioClient,
        createdIn claimedID: UInt32? = nil
    ) async -> Result {
        let fields = config.map(\.proto)
        let batches = BehaviourConfigPlan.batches(
            fields: fields,
            id: id,
            displayName: behaviour.displayName,
            requestLimit: client.configuration.maximumRequestBytes
        )

        var applied = 0
        for batch in batches {
            do {
                switch try await client.setCustomBehavior(
                    id: id,
                    config: batch,
                    displayName: behaviour.displayName
                ) {
                case .setCustomBehaviorRespOk:
                    applied += 1
                case .setCustomBehaviorRespInvalidParameters:
                    return .failed(
                        partialConfigSentence(
                            applied: applied,
                            of: batches.count,
                            claimedID: claimedID,
                            reason: """
                            the keyboard refused a value in it as out of range \
                            (SET_CUSTOM_BEHAVIOR_RESP_INVALID_PARAMETERS)
                            """
                        )
                    )
                case .setCustomBehaviorRespNotFound:
                    return .failed(
                        partialConfigSentence(
                            applied: applied,
                            of: batches.count,
                            claimedID: claimedID,
                            reason: "the keyboard no longer holds that behaviour (SET_CUSTOM_BEHAVIOR_RESP_NOT_FOUND)"
                        )
                    )
                case .UNRECOGNIZED(let raw):
                    return .failed(
                        partialConfigSentence(
                            applied: applied,
                            of: batches.count,
                            claimedID: claimedID,
                            reason: "the keyboard answered with a result Tempered does not recognise (\(raw))"
                        )
                    )
                }
            } catch {
                return .failed(
                    partialConfigSentence(
                        applied: applied,
                        of: batches.count,
                        claimedID: claimedID,
                        reason: sentence(for: error, closing: "")
                    )
                )
            }
        }

        if let claimedID {
            return .applied("created in slot \(claimedID) and configured.")
        }
        return .applied(nil)
    }

    /// What a config refusal left behind, in one sentence.
    ///
    /// A behaviour's config travels as several requests, and a refusal on one of them
    /// leaves the earlier ones applied — the same cost `BehaviourConfigPlan` documents for
    /// an edit. So the item's fate is neither "written" nor "not written": it is named.
    private static func partialConfigSentence(
        applied: Int,
        of total: Int,
        claimedID: UInt32?,
        reason: String
    ) -> String {
        let created = claimedID.map { "It was created in slot \($0), so that behaviour now exists with the values that landed. " }
            ?? ""
        guard applied > 0 else {
            return created + "Its config was not written: \(reason)."
        }
        return created
            + """
            The first \(applied) of its \(total) config requests were applied, and then \
            \(reason) — so the behaviour holds a partly written config.
            """
    }

    // MARK: - Bindings and combos

    /// `keymap.set_layer_binding` — the call Quick-assign makes.
    private static func writeBinding(
        _ binding: KeymapArchive.Binding,
        behaviorID: Int32,
        layerID: UInt32,
        position: Int,
        using client: StudioClient
    ) async -> Result {
        let value = BindingValue(behaviorID: behaviorID, param1: binding.param1, param2: binding.param2)
        do {
            switch try await client.setLayerBinding(
                layerID: layerID,
                keyPosition: Int32(position),
                binding: value.proto
            ) {
            case .setLayerBindingRespOk:
                return .applied(nil)
            case .setLayerBindingRespInvalidLocation:
                return .failed(
                    "the keyboard has no key \(position) on layer \(layerID) any more (SET_LAYER_BINDING_RESP_INVALID_LOCATION)"
                )
            case .setLayerBindingRespInvalidBehavior:
                return .failed(
                    "the keyboard no longer reports behaviour \(behaviorID) (SET_LAYER_BINDING_RESP_INVALID_BEHAVIOR)"
                )
            case .setLayerBindingRespInvalidParameters:
                return .failed(
                    "the keyboard refused these parameters (SET_LAYER_BINDING_RESP_INVALID_PARAMETERS)"
                )
            case .UNRECOGNIZED(let raw):
                return .failed("the keyboard answered with a result Tempered does not recognise (\(raw))")
            }
        } catch {
            return .failed(sentence(for: error))
        }
    }

    /// `combos.set_combo` — the call the Combos route makes, which creates the combo at
    /// that index when the slot is empty.
    private static func writeCombo(
        _ combo: KeymapArchive.Combo,
        using client: StudioClient
    ) async -> Result {
        do {
            switch try await client.setCombo(index: combo.index, combo: combo.comboValue.proto) {
            case .setComboRespOk:
                return .applied(nil)
            case .setComboRespInvalidLocation:
                return .failed(
                    "the keyboard has no combo slot \(combo.index) (SET_COMBO_RESP_INVALID_LOCATION)"
                )
            case .setComboRespInvalidBehavior:
                return .failed(
                    "the keyboard no longer reports the behaviour this combo fires (SET_COMBO_RESP_INVALID_BEHAVIOR)"
                )
            case .setComboRespInvalidParameters:
                return .failed(
                    "the keyboard refused the combo's parameters (SET_COMBO_RESP_INVALID_PARAMETERS)"
                )
            case .UNRECOGNIZED(let raw):
                return .failed("the keyboard answered with a result Tempered does not recognise (\(raw))")
            }
        } catch {
            return .failed(sentence(for: error))
        }
    }

    // MARK: - Copy

    /// A typed failure, in the user's terms. The error stays the source of truth; this
    /// chooses the sentence, exactly as each route's notice does for the same errors.
    private static func sentence(for error: any Error, closing: String = ".") -> String {
        guard let error = error as? StudioError else {
            return "the change was not made\(closing)"
        }
        let text = switch error {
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
        return text + closing
    }
}

// MARK: - The document's config, as the wire carries it

extension KeymapArchive.ConfigField {
    /// One config field as `set_custom_behavior` carries it: the key the firmware matches
    /// on, and the value — nothing else (`behaviors.proto`: `schema` and `display_name` are
    /// response-only on a set).
    var proto: Zmk_Behaviors_ConfigField {
        .with {
            $0.key = key
            $0.value = value.proto
        }
    }
}

extension KeymapArchive.ConfigValue {
    /// This value as `ConfigValue` on the wire.
    var proto: Zmk_Behaviors_ConfigValue {
        switch self {
        case .integer(let number): .with { $0.intValue = number }
        case .toggle(let flag): .with { $0.boolValue = flag }
        case .choice(let index): .with { $0.enumValue = index }
        case .keyPositions(let positions): .with { $0.positions = .with { $0.positions = positions } }
        case .behaviourReference(let id): .with { $0.behaviorRef = .with { $0.behaviorID = id } }
        case .hidUsage(let usage): .with { $0.hidUsage = usage }
        }
    }
}
