import Foundation
import Observation
import SwiftProtobuf

/// The Combos route's model: the sparse pool, the position picker's geometry, the
/// Behaviour Picker's catalog, the draft being edited, and one write at a time.
///
/// The view is thin by construction — it paints this and calls these methods —
/// because everything that can be wrong here is state, not pixels: which slots the
/// keyboard actually holds (not which rows a list assumed), whether a chord may be
/// written at all, which layer mask zero means, and a refusal that must reach the
/// user with an explanation instead of being swallowed.
///
/// ## One load, keyed on the session's readable generation
///
/// `combos.get_combos` is a **secured** handler, like both keymap reads and the
/// runtime-behaviour pool: a locked keyboard answers `UNLOCK_REQUIRED` before the
/// handler runs. So `load(using:)` is called from the view's
/// `.task(id: session.documentGeneration)` — the same seam the Keymap and
/// Behaviours routes use — and a session that was locked when the route appeared
/// re-reads itself on the unlock instead of showing a failure forever.
///
/// The load is also where the positions come from: the picker draws the device's
/// own Physical Layout (`KeymapLoader.loadKeymap`), and the layer chips come from
/// the keyboard's own layer list, so a combo can never be built against geometry
/// the keyboard did not report.
///
/// ## Nothing invalid reaches the wire
///
/// `save(using:)` runs the draft's validation **before** it touches the client, so
/// a refused combo costs no frame at all. That is the ticket's core requirement,
/// and it is why the model — not the view, and not the firmware — owns the rules
/// (`ComboRules`).
@MainActor
@Observable
final class CombosModel {
    // MARK: - Display types

    /// What the pool's state is.
    enum State: Equatable {
        /// The keyboard is being read.
        case loading

        /// The pool is in hand. It may be empty, which is a state worth saying out
        /// loud rather than an absence worth guessing at.
        case ready

        /// A read failed — in practice, a locked keyboard refusing a secured read.
        case failed(String)
    }

    /// One occupied slot, as the list shows it.
    struct Row: Identifiable, Equatable {
        /// The pool index — the slot's identity and the argument an edit names.
        let index: UInt32

        /// The chord, as key positions: "keys 0, 1".
        let chord: String

        /// What the chord does, in plain English (`BindingPhrase`).
        let binding: String

        /// The three settings the firmware does not check, read back: "50 ms window
        /// · every layer · slow release off".
        let settings: String

        var id: UInt32 { index }
    }

    /// The write that is in flight, if any.
    ///
    /// The shared `InFlightWrite` (RouteFeedback.swift), not a type of this model's
    /// own: the states are the same ones the Behaviours route has, and the labels are
    /// composed here because this is the model that knows the noun ("the combo"). One
    /// at a time: a pool read and a write are not independent, and two clicks racing
    /// would answer about a pool that has already moved.
    typealias Write = InFlightWrite

    // MARK: - State

    /// The pool's state.
    private(set) var state: State = .loading

    /// The occupied slots, with the capacity the keyboard reported.
    private(set) var pool = ComboPool.empty

    /// The keymap document the pickers are built from: the Physical Layout (for
    /// positions), the layers (for the mask) and the behaviour descriptors.
    private(set) var document: KeymapDocument?

    /// Every behaviour the keyboard described — the Behaviour Picker's catalog,
    /// read once per load.
    private(set) var catalog: BehaviourCatalog?

    /// The combo being edited, or `nil` when no form is open.
    private(set) var draft: ComboDraft?

    /// The slot the open form edits, or `nil` when it is adding a new combo.
    private(set) var editingIndex: UInt32?

    /// The write in flight, if any.
    private(set) var write: Write = .idle

    /// The last refusal or news, until dismissed or superseded.
    private(set) var notice: Notice?

    /// The session's behaviour catalogue as this model last saw it — kept across a load
    /// so metadata that arrived while one was in flight is applied rather than dropped
    /// (`EditorSession.behaviourGeneration`).
    private var sessionBehaviours: BehaviourCatalog?

    /// Why the last keycap click did nothing — a full chord or a position off the
    /// layout. `nil` when the last click changed the chord, so the note cannot
    /// outlive the state that caused it.
    private(set) var positionNote: String?

    /// Whether a read is in flight. The list shows a placeholder rather than an
    /// empty state, so "nothing yet" and "still asking" never look alike.
    private(set) var isLoading = false

    /// Whether the pool has been read at least once.
    private(set) var hasLoaded = false

    /// A model starts holding nothing: the view's `.task` hands it the session's
    /// client. `nonisolated` so the view can own it as `@State`, whose initial
    /// value is evaluated outside the main actor.
    nonisolated init() {}

    // MARK: - Derived state the view reads

    /// What a combo is validated against, from this keyboard's own answers.
    var bounds: ComboBounds? {
        guard let document else { return nil }
        return ComboBounds(
            keyPositionCount: document.geometry.keycaps.count,
            layerIDs: document.layers.map(\.id),
            maxKeysPerCombo: pool.maxKeysPerCombo
        )
    }

    /// The occupied slots, in the keyboard's own index order.
    var rows: [Row] {
        let metadata = catalog?.metadata ?? [:]
        let layerNames = document?.layerNames ?? [:]
        let display = document?.modifierDisplay ?? .appDefault
        return pool.slots.map { slot in
            Row(
                index: slot.index,
                chord: slot.combo.chordSummary,
                binding: BindingPhrase.phrase(
                    for: slot.combo.binding,
                    behaviours: metadata,
                    layerNames: layerNames,
                    display: display
                ),
                settings: Self.settingsSummary(slot.combo, layerNames: layerNames)
            )
        }
    }

    /// The pool in one sentence, sparse truth included: occupancy and which indices
    /// are taken.
    var poolSummary: String { pool.occupancy }

    /// The occupied indices, or "none" — the sparse list, so a gap reads as a gap.
    var poolIndices: String { pool.indexSummary }

    /// Whether the pool is empty **and** has been read: the state the empty card
    /// explains, as opposed to the loading placeholder.
    var isEmpty: Bool { hasLoaded && pool.isEmpty }

    /// Whether a combo may be added at all.
    var canAdd: Bool { write == .idle && draft == nil && !pool.isFull }

    /// Why adding is closed, when the pool is full — `nil` otherwise.
    var addRefusal: String? {
        guard pool.isFull else { return nil }
        return "All \(pool.capacity) combo slots are taken — remove one to make room."
    }

    /// The refusals in the open form, in field order.
    var issues: [ComboIssue] {
        guard let draft, let bounds else { return [] }
        return draft.issues(in: bounds)
    }

    /// Whether the open form can be written as it stands.
    var canSave: Bool {
        guard draft != nil, write == .idle else { return false }
        return issues.isEmpty
    }

    /// The open form's heading.
    var draftTitle: String {
        guard let editingIndex else { return "New combo" }
        return "Editing slot \(editingIndex)"
    }

    /// What the chord currently holds, in the form's words.
    var draftPositions: String { draft?.positionSummary ?? "none yet" }

    /// The chosen binding's sentence, or an invitation to choose one.
    var draftBinding: String {
        guard let binding = draft?.binding, let document, let catalog else {
            return "no binding chosen yet"
        }
        return BindingPhrase.phrase(
            for: binding.binding,
            behaviours: catalog.metadata,
            layerNames: document.layerNames,
            display: document.modifierDisplay
        )
    }

    /// The chosen binding's behaviour description, for the parameter editors.
    var draftBehaviour: BehaviourCatalog.Entry? {
        guard let id = draft?.binding?.metadata.id else { return nil }
        return catalog?.entry(id: id)
    }

    /// One choice per layer, for the mask chips.
    struct LayerChoice: Identifiable, Equatable {
        /// The layer's `layer_id` — what the mask's bits name.
        let id: UInt32

        /// The keyboard's display name for it.
        let name: String

        /// Whether the mask restricts the combo to this layer. `false` while the
        /// mask is zero, because zero is every layer rather than none.
        let isIncluded: Bool
    }

    /// One entry per layer the keymap reported, in the keyboard's order.
    var layerChoices: [LayerChoice] {
        guard let document else { return [] }
        return document.layers.map { layer in
            LayerChoice(
                id: layer.id,
                name: layer.displayName,
                isIncluded: draft?.restrictsTo(layer.id) ?? false
            )
        }
    }

    /// The mask in the form's words: "every layer" while it is zero.
    var draftLayers: String {
        guard let draft, let document else { return "every layer" }
        return draft.layersSummary(layerNames: document.layerNames)
    }

    // MARK: - Reading

    /// Reads the combos, the Physical Layout, the keymap's layers and the behaviour
    /// catalog.
    ///
    /// Called when the route appears and again whenever the session publishes a new
    /// `documentGeneration` — a session that connected, or a keyboard that unlocked,
    /// which is what makes a read that failed while locked worth repeating. A combo
    /// edit is a write, not a reload.
    ///
    /// `behaviours` is the session's behaviour catalogue (`EditorSession.behaviourCatalog`),
    /// read once for every route by the handshake; `nil` when it has not landed yet, in
    /// which case the picker fills in when `applyBehaviours(_:)` is called for the
    /// session's `behaviourGeneration`.
    func load(
        using client: StudioClient,
        behaviours: BehaviourCatalog? = nil,
        modifierDisplay: ModifierDisplay = .appDefault
    ) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        // The session's read can land during this load, in which case `applyBehaviours`
        // ran while there was no document to name: remember it here so the document this
        // load is about to build is described by the metadata the session already has.
        if let behaviours {
            sessionBehaviours = behaviours
        }

        state = .loading
        cancelDraft()
        notice = nil

        do {
            let document = try await KeymapLoader.loadKeymap(
                using: client,
                modifierDisplay: modifierDisplay
            )
            // The pool immediately after the geometry: both are what the route
            // draws, and both are refused together on a locked keyboard.
            let combos = try await client.getCombos()

            self.document = document.replacingBehaviours(sessionBehaviours?.descriptors ?? [:])
            self.catalog = sessionBehaviours
            pool = ComboPool(combos)
            hasLoaded = true
            state = .ready
            // A successful read supersedes a refusal an *earlier* read left behind:
            // the pool the keyboard just reported is the answer, and a "the keyboard
            // is locked" card must not outlive the unlock that made the read work.
            notice = nil
        } catch {
            state = .failed(EditorSession.describe(error))
        }
    }

    /// Renders the document in another modifier convention. The rows' sentences
    /// and the open form's binding read it from the document, so one assignment
    /// relabels them all — and costs no request.
    func applyModifierDisplay(_ display: ModifierDisplay) {
        guard let document else { return }
        self.document = document.withModifierDisplay(display)
    }

    /// Re-reads the pool alone — what an accepted write does, so the list and the
    /// capacity are the keyboard's answers rather than this client's arithmetic.
    private func refresh(using client: StudioClient) async throws {
        pool = ComboPool(try await client.getCombos())
    }

    /// Applies the session's behaviour catalogue when the handshake's read lands after
    /// this route's own load: the pool is what it was, and the names of the bindings it
    /// lists — and the entries the form offers — are what moved.
    func applyBehaviours(_ catalog: BehaviourCatalog) {
        sessionBehaviours = catalog
        self.catalog = catalog
        guard let document else { return }
        self.document = document.replacingBehaviours(catalog.descriptors)
    }

    // MARK: - The form

    /// Opens a form for a **new** combo: no positions, no binding, the firmware's
    /// defaults for everything else.
    func beginAdd() {
        guard write == .idle, draft == nil, !pool.isFull else { return }
        editingIndex = nil
        draft = ComboDraft()
        positionNote = nil
        notice = nil
    }

    /// Opens a form for the combo in `index`.
    ///
    /// The draft is built from the combo the keyboard reported, pre-filled
    /// parameter for parameter, so opening a form and saving it without touching
    /// anything writes what was there.
    func beginEdit(_ index: UInt32) {
        guard write == .idle, draft == nil, let slot = pool.slot(at: index),
              let document, let catalog
        else { return }
        editingIndex = index
        draft = ComboDraft(
            combo: slot.combo,
            metadata: catalog.metadata,
            layerIDs: document.layers.map(\.id),
            usageEncoding: document.usageEncoding
        )
        positionNote = nil
        notice = nil
    }

    /// Closes the open form. A combo's edits are only ever written by `save`, so
    /// cancelling costs the keyboard nothing.
    func cancelDraft() {
        draft = nil
        editingIndex = nil
        positionNote = nil
    }

    /// Adds a key position to the chord or removes it.
    ///
    /// The chord's limits are the keyboard's, and a click that cannot be honoured
    /// says so rather than doing nothing silently.
    func togglePosition(_ position: Int) {
        guard let bounds, draft != nil else { return }
        switch draft?.toggle(position, within: bounds) {
        case .added, .removed, nil:
            positionNote = nil
        case .atCapacity:
            positionNote = "This keyboard's combos take at most \(bounds.maximumKeyCount) keys."
        case .outsideLayout:
            positionNote = "Key position \(position) is not on this keyboard's layout."
        }
    }

    /// Chooses the behaviour the combo fires, with the metadata's own defaults.
    func choose(behaviourID: UInt32) {
        guard var draft, let document, let entry = catalog?.entry(id: behaviourID) else { return }
        draft.choose(
            entry.metadata,
            layerIDs: document.layers.map(\.id),
            usageEncoding: document.usageEncoding
        )
        self.draft = draft
        notice = nil
    }

    /// Changes one binding parameter, clamped by the behaviour's own editor.
    func setParameter(at index: Int, to value: UInt32) {
        draft?.setParameter(at: index, to: value)
    }

    /// Sets the chord window. Out-of-range values are kept, and refused by the
    /// form's issues, so the message can name the number that was typed.
    func setTimeoutMs(_ value: Int32) {
        draft?.setTimeoutMs(value)
    }

    /// Sets require-prior-idle, −1 (disabled) included.
    func setRequirePriorIdleMs(_ value: Int32) {
        draft?.setRequirePriorIdleMs(value)
    }

    /// Sets slow release.
    func setSlowRelease(_ enabled: Bool) {
        draft?.setSlowRelease(enabled)
    }

    /// Restricts or un-restricts one layer in the mask.
    func toggleLayer(_ layerID: UInt32) {
        draft?.toggleLayer(layerID)
    }

    /// Clears the mask: **every layer**, the wire's zero.
    func useAllLayers() {
        draft?.useAllLayers()
    }

    // MARK: - Writing

    /// Writes the open form.
    ///
    /// The client's validation runs **first and stops the write**, which is the
    /// spec's rule that nothing invalid reaches the wire: a refused combo costs no
    /// frame, and the notice says which field refused it. The keyboard's own answer
    /// is still the authority — a refusal that arrives anyway is surfaced with its
    /// code, never swallowed and never retried.
    func save(using client: StudioClient) async {
        guard let draft, let bounds, write == .idle else { return }

        let issues = draft.issues(in: bounds)
        guard issues.isEmpty, let value = draft.value else {
            notice = Notice(
                severity: .refusal,
                message: "Nothing was written: \(issues.map(\.message).joined(separator: " "))",
                code: nil
            )
            return
        }

        let index = editingIndex
        write = index.map { _ in .saving(label: "Saving the combo…") } ?? .creating(label: "Adding the combo…")
        defer { write = .idle }

        do {
            if let index {
                switch try await client.setCombo(index: index, combo: value.proto) {
                case .setComboRespOk:
                    await accepted(creatingIn: nil, using: client)

                case .setComboRespInvalidLocation:
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard has no slot \(index) any more, so the combo was not written.",
                        code: "SET_COMBO_RESP_INVALID_LOCATION"
                    )

                case .setComboRespInvalidBehavior:
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard refused the behaviour: it no longer reports it.",
                        code: "SET_COMBO_RESP_INVALID_BEHAVIOR"
                    )

                case .setComboRespInvalidParameters:
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard refused the combo's parameters.",
                        code: "SET_COMBO_RESP_INVALID_PARAMETERS"
                    )

                case .UNRECOGNIZED(let raw):
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard answered with a result Tempered does not recognise (\(raw)), so the combo stays open.",
                        code: "SET_COMBO_RESP_UNRECOGNISED"
                    )
                }
            } else {
                switch try await client.addCombo(value.proto).result {
                case .ok(let created)?:
                    await accepted(creatingIn: created.index, using: client)

                case .err(.addComboErrNoSpace)?:
                    notice = Notice(
                        severity: .refusal,
                        message: "This keyboard has no free combo slots left, so nothing was created.",
                        code: "ADD_COMBO_ERR_NO_SPACE"
                    )

                case .err(.addComboErrInvalidParameters)?:
                    // The add flattens every conversion failure into this one code,
                    // which is exactly why the client validates first: this sentence
                    // is all the keyboard can say, and it says it about a combo the
                    // client should never have sent.
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard refused the combo as invalid, without saying which part.",
                        code: "ADD_COMBO_ERR_INVALID_PARAMETERS"
                    )

                case .err(let code)?:
                    notice = Notice(
                        severity: .refusal,
                        message: "The keyboard refused to create the combo.",
                        code: Self.code(forAddError: code)
                    )

                case nil:
                    notice = Self.notice(for: StudioError.unexpectedResponse)
                }
            }
        } catch {
            notice = Self.notice(for: error)
        }
    }

    /// What an accepted write does: re-read the pool, close the form, and say where
    /// the combo landed.
    private func accepted(creatingIn index: UInt32?, using client: StudioClient) async {
        do {
            try await refresh(using: client)
        } catch {
            notice = Self.notice(for: error)
        }
        cancelDraft()
        if let index {
            notice = Notice(
                severity: .information,
                message: "The combo was created in slot \(index).",
                code: nil
            )
        } else {
            notice = nil
        }
    }

    /// Frees the slot at `index`.
    ///
    /// A slot the keyboard no longer holds answers `INVALID_INDEX` — a second
    /// remove, or a pool another writer already changed — and that answer is shown
    /// rather than hidden, because it tells the user the list moved under them.
    func remove(_ index: UInt32, using client: StudioClient) async {
        guard write == .idle else { return }
        write = .removing(label: "Removing the combo…")
        defer { write = .idle }

        do {
            switch try await client.removeCombo(index: index).result {
            case .ok?:
                if editingIndex == index { cancelDraft() }
                try await refresh(using: client)
                notice = nil

            case .err(.removeComboErrInvalidIndex)?:
                notice = Notice(
                    severity: .refusal,
                    message: "Slot \(index) holds no combo any more, so there was nothing to remove.",
                    code: "REMOVE_COMBO_ERR_INVALID_INDEX"
                )
                try? await refresh(using: client)

            case .err(let code)?:
                notice = Notice(
                    severity: .refusal,
                    message: "The keyboard refused to remove slot \(index).",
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

    /// One combo's settings, read back the way the form writes them.
    static func settingsSummary(_ combo: ComboValue, layerNames: [UInt32: String]) -> String {
        let layers = combo.layers == 0
            ? "every layer"
            : ComboValidation.maskableBits(of: combo.layers)
                .map { layerNames[$0] ?? "Layer \($0)" }
                .joined(separator: ", ")
        let priorIdle = combo.requirePriorIdleMs < 0
            ? "prior idle off"
            : "prior idle \(combo.requirePriorIdleMs) ms"
        return "\(combo.timeoutMs) ms window · \(layers) · \(priorIdle) · slow release \(combo.slowRelease ? "on" : "off")"
    }

    /// A typed failure, in the user's words.
    ///
    /// The error stays the source of truth; `StudioError.userFacing(.change(noun:))`
    /// chooses the sentence — in this route's voice, and naming this route's pool — and
    /// `protocolCode` supplies the code beside it when the protocol named one.
    static func notice(for error: any Error) -> Notice {
        guard let error = error as? StudioError else {
            return Notice(severity: .refusal, message: "The change was not made. Try again.", code: nil)
        }
        return Notice(
            severity: .refusal,
            message: error.userFacing(.change(noun: "combos")),
            code: error.protocolCode
        )
    }

    static func code(forAddError code: Zmk_Combos_AddComboErrorCode) -> String? {
        switch code {
        case .addComboErrOk: nil
        case .addComboErrGeneric: "ADD_COMBO_ERR_GENERIC"
        case .addComboErrNoSpace: "ADD_COMBO_ERR_NO_SPACE"
        case .addComboErrInvalidParameters: "ADD_COMBO_ERR_INVALID_PARAMETERS"
        case .UNRECOGNIZED: "ADD_COMBO_ERR_UNRECOGNISED"
        }
    }

    static func code(forRemoveError code: Zmk_Combos_RemoveComboErrorCode) -> String? {
        switch code {
        case .removeComboErrOk: nil
        case .removeComboErrGeneric: "REMOVE_COMBO_ERR_GENERIC"
        case .removeComboErrInvalidIndex: "REMOVE_COMBO_ERR_INVALID_INDEX"
        case .UNRECOGNIZED: "REMOVE_COMBO_ERR_UNRECOGNISED"
        }
    }
}
