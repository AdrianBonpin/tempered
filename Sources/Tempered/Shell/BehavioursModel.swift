import Foundation
import Observation
import SwiftProtobuf

/// The Behaviours route's model: the runtime pool, per-kind availability, the
/// create/edit form, and one write at a time.
///
/// The view is thin by construction — it renders this and calls these methods —
/// because everything that can be wrong here is state, not pixels: a claimed slot
/// that has to become a form, a form that must not be written while it is refused
/// by its own schema, availability that must not offer a create the keyboard will
/// answer `NO_SPACE` to, and a typed refusal that must reach the user instead of
/// being swallowed into a log.
///
/// ## Why creating is two steps
///
/// A spare slot is invisible until it is claimed: the firmware hides unclaimed
/// pool entries from both `list_all_behaviors` and `get_custom_behaviors`
/// (`runtime_local_id_hidden`), and `get_behavior_details` on a spare carries
/// parameter metadata but no `ConfigSchema`. So there is **no** request that
/// reports how to render a behaviour that does not exist yet, and a client that
/// showed a form before claiming would be showing one it invented.
///
/// So a create claims the slot first (`add_custom_behavior` with no seed config)
/// and the form is built from the reply's own `config` — the keyboard's schema,
/// field for field. Abandoning that form frees the slot again, which is why
/// `cancelEditing()` removes a not-yet-saved new behaviour rather than leaving an
/// instance nobody asked for.
///
/// ## Concurrency
///
/// `@MainActor` and `@Observable`: SwiftUI redraws when a property changes, and
/// every request is `await`ed on the gateway's actor, so no button press blocks
/// the main thread. `write` is the state that makes a request visible while it is
/// in flight; while it is anything but `.idle`, the controls that would start a
/// second write are disabled.
@MainActor
@Observable
final class BehavioursModel {
    // MARK: - Display types

    /// One claimed behaviour, as the list shows it.
    struct Row: Identifiable, Equatable {
        /// The slot's stable local id — the identity the protocol uses.
        let id: UInt32
        let name: String
        let kind: String
        let subBindings: BehaviourSubBindings
    }

    /// One kind's share of the pool, for the availability panel.
    struct KindAvailability: Identifiable, Equatable {
        let kind: String

        /// The slots the pool holds for this kind, or `nil` when the client
        /// cannot tell (see `BehaviourSlotBudget`).
        let capacity: Int?
        let claimed: Int
        let free: Int?

        /// Whether the create control for this kind may be offered. Never `true`
        /// for a kind the device is known to have no room for.
        let canCreate: Bool

        /// The sentence the panel shows: "3 of 8 hold-tap slots free".
        let summary: String

        var id: String { kind }
    }

    /// The write that is in flight, if any. One at a time: a pool change and a
    /// config write are not independent, and two clicks racing would give the
    /// user an answer about a pool that has already moved.
    enum Write: Equatable {
        case idle
        case creating(kind: String)
        case saving(id: UInt32)
        case removing(id: UInt32)

        var isInFlight: Bool {
            self != .idle
        }

        /// What the in-flight strip says.
        var label: String? {
            switch self {
            case .idle: nil
            case .creating(let kind): "Creating a \(kind)…"
            case .saving: "Saving…"
            case .removing: "Removing…"
            }
        }
    }

    /// A refusal or a piece of news, in the user's words, with the protocol's own
    /// code beside it when the device was the one that refused.
    struct Notice: Equatable {
        enum Severity: Equatable {
            case information
            case refusal
        }

        let severity: Severity
        let message: String

        /// The protocol's code, e.g. `SET_CUSTOM_BEHAVIOR_RESP_INVALID_PARAMETERS`.
        /// Shown, not translated away: the typed answer is the truth, and the
        /// sentence is only a reading of it.
        let code: String?
    }

    /// The form being edited.
    struct Editor: Identifiable, Equatable {
        /// The claimed slot being edited.
        let id: UInt32

        /// Whether this form created the slot (so cancelling should free it).
        let isNew: Bool

        /// The form itself: the keyboard's reported schema with values being
        /// edited.
        var form: BehaviourForm

        /// The sub-bindings this behaviour is fixed to, shown read-only.
        let subBindings: BehaviourSubBindings
    }

    // MARK: - State

    private let gateway: any BehaviourGateway

    /// The claimed behaviours as the keyboard reported them, in its order.
    private(set) var behaviours: [Zmk_Behaviors_CustomBehavior] = []

    /// Per-kind availability, derived from the reported total.
    private(set) var budget = BehaviourSlotBudget(totalCapacity: 0, claimedKinds: [])

    /// The open form, if any.
    private(set) var editor: Editor?

    /// The write in flight, if any.
    private(set) var write: Write = .idle

    /// The last refusal or news, until dismissed or superseded.
    private(set) var notice: Notice?

    /// Whether a pool read is in flight. The list shows a placeholder rather
    /// than an empty state, so "nothing yet" and "still asking" never look alike.
    private(set) var isLoading = false

    /// Whether the pool has been read at least once.
    private(set) var hasLoaded = false

    /// The sub-binding descriptions fetched so far, by behaviour id. Cached
    /// because a detail read costs a round trip and does not change while the
    /// session lives.
    private var subBindings: [UInt32: BehaviourSubBindings] = [:]

    init(gateway: any BehaviourGateway) {
        self.gateway = gateway
    }

    // MARK: - Derived state the view reads

    /// The claimed behaviours, in the keyboard's order.
    var rows: [Row] {
        behaviours.map { behaviour in
            Row(
                id: behaviour.id,
                name: behaviour.displayName,
                kind: behaviour.kind,
                subBindings: subBindings[behaviour.id] ?? BehaviourSubBindings(metadata: [])
            )
        }
    }

    /// One entry per kind in the pool: the declared kinds in pool order, then any
    /// claimed kind the client did not expect.
    var availability: [KindAvailability] {
        budget.entries.map { entry in
            KindAvailability(
                kind: entry.kind,
                capacity: entry.capacity,
                claimed: entry.claimed,
                free: entry.free,
                canCreate: budget.canCreate(entry.kind),
                summary: budget.summary(for: entry.kind)
            )
        }
    }

    /// The kinds a create can be offered for, in pool order.
    var creatableKinds: [String] { budget.creatableKinds }

    /// The pool in one sentence.
    var poolSummary: String { budget.totalSummary }

    /// Whether a create of `kind` may be offered — the one question the route
    /// must never answer optimistically.
    func canCreate(_ kind: String) -> Bool {
        write == .idle && budget.canCreate(kind)
    }

    /// The button label for creating one of `kind`: "New hold-tap".
    func createLabel(for kind: String) -> String {
        "New \(kind)"
    }

    /// Why a create is closed, when it is — nil while it is open.
    func createRefusal(for kind: String) -> String? {
        guard let free = budget.free(of: kind) else { return nil }
        guard free == 0 else { return nil }
        return "No \(kind) slots free — remove one to make room."
    }

    /// The refusals in the open form, in field order.
    var issues: [BehaviourFormIssue] {
        editor?.form.issues ?? []
    }

    /// Whether the open form can be written as it stands.
    var canSave: Bool {
        guard editor != nil, write == .idle else { return false }
        return issues.isEmpty
    }

    // MARK: - Reading the pool

    /// Reads the pool (and each behaviour's sub-bindings) into the model.
    ///
    /// Called when the route appears, and after every write, so availability is
    /// never a cached guess: the number beside "New hold-tap" is what the device
    /// just said.
    func load() async {
        guard write == .idle, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await refresh()
            hasLoaded = true
            // A successful read supersedes a refusal an *earlier* read left
            // behind: the pool the keyboard just reported is the answer, and a
            // "the keyboard is locked" card must not outlive the unlock that made
            // the read work (ticket 17 follow-up 2 — a route that loads again when
            // the session becomes readable must not keep the old failure on
            // screen beside the data it now has).
            notice = nil
        } catch {
            notice = Self.notice(for: error)
        }
    }

    /// Re-reads the pool. Internal so the write paths can refresh without going
    /// through `load`'s in-flight bookkeeping.
    private func refresh() async throws {
        let pool = try await gateway.pool()

        budget = BehaviourSlotBudget(
            totalCapacity: Int(pool.max),
            claimedKinds: pool.behaviors.map(\.kind),
            learnedCapacities: budget.learnedCapacities
        )
        behaviours = pool.behaviors

        // Sub-bindings, one detail read per behaviour. A failure is not fatal:
        // the read-only display is context, and a behaviour whose details the
        // keyboard would not answer is still editable.
        for behaviour in pool.behaviors where subBindings[behaviour.id] == nil {
            if let details = try? await gateway.details(id: behaviour.id) {
                subBindings[behaviour.id] = BehaviourSubBindings(metadata: details.metadata)
            }
        }

        // A behaviour that no longer exists must not keep a form open.
        if let editor, !pool.behaviors.contains(where: { $0.id == editor.id }) {
            self.editor = nil
        }
    }

    // MARK: - Creating

    /// Claims a spare of `kind` and opens its form.
    ///
    /// Refuses locally when availability says the kind is exhausted, so a
    /// `NO_SPACE` is never the way the user finds out. If the device refuses
    /// anyway — a pool the client's partition does not describe, or a slot claimed
    /// by another writer — the typed refusal is surfaced *and* recorded, which
    /// closes the control from then on.
    func beginCreate(_ kind: String) async {
        guard write == .idle, editor == nil, budget.canCreate(kind) else { return }

        write = .creating(kind: kind)
        defer { write = .idle }

        do {
            let reply = try await gateway.add(
                kind: kind,
                displayName: budget.defaultName(for: kind),
                // No seed config: the form is built from the schema the reply
                // carries, and every field starts at the keyboard's own default.
                config: []
            )
            switch reply.result {
            case .ok(let details):
                try await refresh()
                openEditor(for: details.id, isNew: true)
                notice = nil
            case .err(.addCustomBehaviorErrNoSpace):
                budget = budget.learningNoSpace(for: kind)
                notice = Notice(
                    severity: .refusal,
                    message: "This keyboard has no \(kind) slots left, so nothing was created.",
                    code: "ADD_CUSTOM_BEHAVIOR_ERR_NO_SPACE"
                )
            case .err(let code):
                notice = Notice(
                    severity: .refusal,
                    message: "The keyboard refused to create a \(kind): \(Self.sentence(forAddError: code))",
                    code: Self.code(forAddError: code)
                )
            case nil:
                notice = Self.notice(for: StudioError.unexpectedResponse)
            }
        } catch {
            notice = Self.notice(for: error)
        }
    }

    // MARK: - Editing

    /// Opens one claimed behaviour's form, seeded from the keyboard's report.
    func beginEdit(_ id: UInt32) {
        guard write == .idle, editor == nil else { return }
        openEditor(for: id, isNew: false)
        notice = nil
    }

    private func openEditor(for id: UInt32, isNew: Bool) {
        guard let behaviour = behaviours.first(where: { $0.id == id }) else { return }
        editor = Editor(
            id: id,
            isNew: isNew,
            form: BehaviourForm(reported: behaviour),
            subBindings: subBindings[id] ?? BehaviourSubBindings(metadata: [])
        )
    }

    /// Changes one field's value in the open form.
    ///
    /// No request is made and nothing is validated away here: the form keeps what
    /// was typed, its issues are derived, and a value the schema refuses is simply
    /// never written.
    func update(_ key: String, to value: BehaviourFieldValue) {
        editor?.form.update(key, to: value)
    }

    /// The draft's name, as typed.
    func updateName(_ name: String) {
        editor?.form.displayName = name
    }

    /// Writes the open form.
    ///
    /// Client-side validation runs first and stops the write, because the spec's
    /// rule is that nothing invalid reaches the wire. The device's own bounds are
    /// still the authority: a refusal from it is surfaced with its code, never
    /// retried or swallowed.
    ///
    /// The write is split to fit the client's frame budget
    /// (`BehaviourConfigPlan`), so a full form edit does not become a
    /// `requestTooLarge`. Each request is validated atomically by the keyboard; a
    /// refusal part-way leaves the earlier fields written, and the notice says so
    /// rather than the route pretending the edit was all-or-nothing.
    func save() async {
        guard let editor, write == .idle else { return }

        guard editor.form.isValid else {
            notice = Notice(
                severity: .refusal,
                message: "The form is not ready to save: \(issues.map(\.message).joined(separator: " "))",
                code: nil
            )
            return
        }

        write = .saving(id: editor.id)
        defer { write = .idle }

        let plan = BehaviourConfigPlan.batches(
            fields: editor.form.configFields(),
            id: editor.id,
            displayName: editor.form.displayName,
            requestLimit: gateway.maximumRequestBytes
        )

        var applied = 0
        for batch in plan {
            do {
                let reply = try await gateway.set(
                    id: editor.id,
                    config: batch,
                    displayName: editor.form.displayName
                )
                switch reply {
                case .setCustomBehaviorRespOk:
                    applied += 1

                case .setCustomBehaviorRespInvalidParameters:
                    await failWrite(
                        Notice(
                            severity: .refusal,
                            message: "The keyboard refused a value in this form as out of range. Its own bounds are the authority, so check the field it names and try again.",
                            code: "SET_CUSTOM_BEHAVIOR_RESP_INVALID_PARAMETERS"
                        ),
                        applied: applied,
                        of: plan.count
                    )
                    return

                case .setCustomBehaviorRespNotFound:
                    await failWrite(
                        Notice(
                            severity: .refusal,
                            message: "That behaviour is no longer on the keyboard, so nothing was written.",
                            code: "SET_CUSTOM_BEHAVIOR_RESP_NOT_FOUND"
                        ),
                        applied: applied,
                        of: plan.count
                    )
                    return

                case .UNRECOGNIZED(let raw):
                    await failWrite(
                        Notice(
                            severity: .refusal,
                            message: "The keyboard answered with a result Tempered does not recognise (\(raw)), so the form stays open.",
                            code: "SET_CUSTOM_BEHAVIOR_RESP_UNRECOGNISED"
                        ),
                        applied: applied,
                        of: plan.count
                    )
                    return
                }
            } catch {
                await failWrite(Self.notice(for: error), applied: applied, of: plan.count)
                return
            }
        }

        self.editor = nil
        try? await refresh()
        notice = nil
    }

    /// Keeps the form open after a failed write, tells the truth about what landed,
    /// and re-reads the pool so the list shows what the keyboard actually holds.
    private func failWrite(_ notice: Notice, applied: Int, of total: Int) async {
        if applied > 0, total > 1 {
            self.notice = Notice(
                severity: notice.severity,
                message: notice.message
                    + " The earlier requests in this save were already applied, so the keyboard holds a partial edit.",
                code: notice.code
            )
        } else {
            self.notice = notice
        }
        try? await refresh()
    }

    /// Closes the open form.
    ///
    /// A form that *created* its slot frees it again: the claim existed only to
    /// obtain the schema, so abandoning the form must not leave a behaviour nobody
    /// described behind. An edit of an existing behaviour just closes.
    func cancelEditing() async {
        guard let editor, write == .idle else { return }
        self.editor = nil
        guard editor.isNew else { return }

        write = .removing(id: editor.id)
        defer { write = .idle }
        do {
            let reply = try await gateway.remove(id: editor.id)
            if case .err(let code) = reply.result {
                notice = Notice(
                    severity: .refusal,
                    message: "The empty behaviour this form created could not be removed.",
                    code: Self.code(forRemoveError: code)
                )
            }
            try await refresh()
        } catch {
            notice = Self.notice(for: error)
        }
    }

    // MARK: - Removing

    /// Frees a claimed slot.
    ///
    /// The protocol answers `NOT_FOUND` for a slot that is not claimed — a second
    /// remove, or one aimed at a behaviour another writer already deleted — and
    /// that answer is shown rather than hidden: it tells the user the pool moved
    /// under them, which is exactly what they need to know before looking at a
    /// list that is about to change.
    func remove(_ id: UInt32) async {
        guard write == .idle else { return }
        write = .removing(id: id)
        defer { write = .idle }

        do {
            let reply = try await gateway.remove(id: id)
            switch reply.result {
            case .ok:
                if editor?.id == id { editor = nil }
                try await refresh()
                notice = nil
            case .err(.removeCustomBehaviorErrNotFound):
                notice = Notice(
                    severity: .refusal,
                    message: "That behaviour is not on the keyboard any more, so there was nothing to remove.",
                    code: "REMOVE_CUSTOM_BEHAVIOR_ERR_NOT_FOUND"
                )
                try await refresh()
            case .err(let code):
                notice = Notice(
                    severity: .refusal,
                    message: "The keyboard refused to remove that behaviour.",
                    code: Self.code(forRemoveError: code)
                )
            case nil:
                notice = Self.notice(for: StudioError.unexpectedResponse)
            }
        } catch {
            notice = Self.notice(for: error)
        }
    }

    /// Dismisses the current notice.
    func dismissNotice() {
        notice = nil
    }

    // MARK: - Copy

    /// A typed failure, in the user's words.
    ///
    /// The error stays the source of truth (`EditorSession.describe` does the
    /// same for a failed session); this only chooses the sentence, and the code
    /// travels beside it when the protocol named one.
    static func notice(for error: any Error) -> Notice {
        guard let error = error as? StudioError else {
            return Notice(
                severity: .refusal,
                message: "The change was not made. Try again.",
                code: nil
            )
        }
        let message = switch error {
        case .unlockRequired:
            "The keyboard is locked, so it refused the change. Unlock it and try again."
        case .rpcNotFound:
            "This keyboard does not implement runtime behaviours."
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
        return Notice(severity: .refusal, message: message, code: Self.code(for: error))
    }

    /// The protocol's name for a meta error, or `nil` for the ones it does not
    /// have a name for (a transport failure is not an RPC error condition).
    static func code(for error: StudioError) -> String? {
        switch error {
        case .unlockRequired: "UNLOCK_REQUIRED"
        case .rpcNotFound: "RPC_NOT_FOUND"
        case .generic: "GENERIC"
        case .unrecognisedErrorCondition: "UNRECOGNISED"
        case .timedOut, .transportClosed, .requestTooLarge, .messageDecodeFailed,
             .messageEncodeFailed, .unexpectedResponse:
            nil
        }
    }

    static func code(forAddError code: Zmk_Behaviors_AddCustomBehaviorErrorCode) -> String? {
        switch code {
        case .addCustomBehaviorErrOk: nil
        case .addCustomBehaviorErrGeneric: "ADD_CUSTOM_BEHAVIOR_ERR_GENERIC"
        case .addCustomBehaviorErrNoSpace: "ADD_CUSTOM_BEHAVIOR_ERR_NO_SPACE"
        case .addCustomBehaviorErrInvalidParameters: "ADD_CUSTOM_BEHAVIOR_ERR_INVALID_PARAMETERS"
        case .UNRECOGNIZED: "ADD_CUSTOM_BEHAVIOR_ERR_UNRECOGNISED"
        }
    }

    static func code(forRemoveError code: Zmk_Behaviors_RemoveCustomBehaviorErrorCode) -> String? {
        switch code {
        case .removeCustomBehaviorErrOk: nil
        case .removeCustomBehaviorErrGeneric: "REMOVE_CUSTOM_BEHAVIOR_ERR_GENERIC"
        case .removeCustomBehaviorErrNotFound: "REMOVE_CUSTOM_BEHAVIOR_ERR_NOT_FOUND"
        case .UNRECOGNIZED: "REMOVE_CUSTOM_BEHAVIOR_ERR_UNRECOGNISED"
        }
    }

    static func sentence(forAddError code: Zmk_Behaviors_AddCustomBehaviorErrorCode) -> String {
        switch code {
        case .addCustomBehaviorErrOk: "the keyboard answered OK without creating it."
        case .addCustomBehaviorErrGeneric: "it failed without saying why."
        case .addCustomBehaviorErrNoSpace: "no slots of that kind are free."
        case .addCustomBehaviorErrInvalidParameters: "it rejected the values it was seeded with."
        case .UNRECOGNIZED: "it reported an error Tempered does not recognise."
        }
    }
}
