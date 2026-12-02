import Foundation
import Observation

/// The Keymap canvas's view model: one load, then a redraw per interaction.
///
/// The shape is what keeps the canvas responsive on a densely-layered keyboard
/// (the Temper ships seven bound layers plus four Reserved Layers): the device is
/// read **once**, in two stages — geometry and keymap first, so keys appear as
/// soon as they arrive, then the behaviour descriptions — and every later
/// interaction is local. Selecting a layer, selecting a key and zooming are all
/// synchronous state changes on values already in memory; none of them is a
/// request.
///
/// It is `@MainActor` and `@Observable` like `EditorSession`, and it never does
/// protocol work on the main thread: the `await`s below suspend this task while
/// the `StudioClient` actor does the I/O on its own executor (spec: "the UI never
/// blocks on RPC I/O").
@MainActor
@Observable
final class KeymapModel {
    /// What the canvas has to show right now.
    enum State: Equatable {
        /// The handshake with the device is in flight.
        case loading

        /// The document is in hand. It may still be missing behaviour
        /// descriptions: the canvas draws immediately and the keycap labels fill
        /// in when the metadata arrives.
        case ready(KeymapDocument)

        /// The device refused or failed one of the two reads the canvas needs.
        case failed(String)
    }

    /// The canvas's state.
    private(set) var state: State = .loading

    /// Which layer is on screen. A layer **id**, not an index: the keymap may be
    /// reordered, and an index would then point at a different layer.
    private(set) var activeLayerID: UInt32?

    /// The selected key position, if any.
    ///
    /// The canvas owns this only as far as it needs it — a click highlights a
    /// keycap, and the footer names it. The Behaviour Picker (ticket 10) is what
    /// consumes the selection to edit a binding; nothing here assumes it.
    private(set) var selectedKey: Int?

    // MARK: - Quick-assign (the Behaviour Picker's state)

    /// The Behaviour Picker's vocabulary — every behaviour the device described,
    /// with the parameter metadata its editors are generated from — or `nil`
    /// until the metadata round finishes.
    private(set) var catalog: BehaviourCatalog?

    /// The order an assign walks the keys in, read from the Physical Layout's own
    /// geometry (`KeymapRowOrder`).
    private(set) var rowOrder = KeymapRowOrder.empty

    /// Binding edits this session can write back, oldest first.
    private(set) var undoStack = BindingUndoStack()

    /// Whether a binding write is on the wire **right now**. The picker and the
    /// footer both show it, so an in-flight write is a visible state rather than
    /// an assumption.
    private(set) var isWriting = false

    /// Why the last write did not land, in the user's terms. `nil` until one is
    /// refused.
    private(set) var writeFailure: String?

    /// The device profile the session recognised at connect, if any — the Temper's
    /// bundled layout and picker defaults, or `nil` for a keyboard Tempered does not
    /// know. Set by `load(using:profile:)` from the session, so the two things it
    /// supplies (which layout is drawn, and what a freshly chosen behaviour starts
    /// with) come from one decision made once, at connect.
    private(set) var deviceProfile: DeviceProfile?

    /// The task noticing the link close under the session.
    private var disconnectObserver: Task<Void, Never>?

    /// A canvas's model starts loading nothing: the view's `.task` hands it the
    /// session's client. `nonisolated` so the view can own it as `@State`, whose
    /// initial value is evaluated outside the main actor.
    nonisolated init() {}

    /// The document, when there is one.
    var document: KeymapDocument? {
        if case .ready(let document) = state { document } else { nil }
    }

    /// The layer on screen, when there is one.
    var activeLayer: KeymapLayer? {
        guard let document, let activeLayerID else { return nil }
        return document.layer(id: activeLayerID)
    }

    /// The selected keycap's label, for the footer.
    var selectedKeySummary: String? {
        guard let document, let layer = activeLayer, let selectedKey else { return nil }
        return document.label(forKey: selectedKey, in: layer).accessibility
    }

    /// The selected binding in plain English — the sentence beside the keycap's
    /// label, derived from the same metadata the Behaviour Picker is generated
    /// from (`BindingPhrase`). `nil` until a key is selected; the sentence itself
    /// degrades honestly (`Behaviour #12`) when the device never described the
    /// behaviour that key carries.
    var selectedPhrase: String? {
        guard let document, let binding = selectedBinding else { return nil }
        return BindingPhrase.phrase(
            for: binding,
            behaviours: catalog?.metadata ?? [:],
            layerNames: document.layerNames
        )
    }

    /// Loads everything the canvas draws.
    ///
    /// Called when the route appears, and again only when the session publishes a
    /// new `documentGeneration` — a session that connects, or a keyboard that
    /// unlocks, which is the transition that makes a load that failed while locked
    /// worth retrying. A layer change is a redraw, not a reload.
    ///
    /// `profile` is the session's recognised device profile: it decides which
    /// Physical Layout is drawn (`PhysicalLayoutChoice`) and pre-fills the Behaviour
    /// Picker (`PickerDefaults`). `nil` — a keyboard Tempered does not know — leaves
    /// the canvas on exactly what the keyboard reported.
    func load(using client: StudioClient, profile: DeviceProfile? = nil) async {
        self.deviceProfile = profile
        state = .loading
        selectedKey = nil
        catalog = nil
        writeFailure = nil
        isWriting = false
        undoStack.clear()
        disconnectObserver?.cancel()
        disconnectObserver = nil

        do {
            let document = try await KeymapLoader.loadKeymap(using: client, profile: profile)
            adopt(document)

            // The slow half, in the same task: the canvas is already on screen,
            // and a device that never answers this leaves readable `#id` labels
            // rather than an empty canvas. The same round fills the Behaviour
            // Picker — one read of the behaviour metadata per session, not one per
            // reader.
            let catalog = await KeymapLoader.loadBehaviourCatalog(using: client)
            self.catalog = catalog
            if case .ready(let current) = state {
                state = .ready(current.replacingBehaviours(catalog.descriptors))
            }
            observeDisconnect(of: client)
        } catch {
            state = .failed(EditorSession.describe(error))
        }
    }

    /// Shows `layerID`, redrawing from the document already in hand.
    ///
    /// Synchronous on purpose: the whole point of loading once is that this
    /// cannot become a request. An id the keymap does not have is ignored rather
    /// than selected into a blank canvas.
    func select(layerID: UInt32) {
        guard let document, document.layer(id: layerID) != nil else { return }
        activeLayerID = layerID
    }

    /// Selects a keycap, or clears the selection with `nil`.
    func select(key position: Int?) {
        guard let position else {
            selectedKey = nil
            return
        }
        guard let layer = activeLayer, position >= 0, position < layer.bindings.count else { return }
        selectedKey = position
    }

    /// Keeps the selection legal after the document is replaced.
    private func adopt(_ document: KeymapDocument) {
        state = .ready(document)
        rowOrder = KeymapRowOrder(document.geometry)

        // A reload keeps the layer on screen when the keyboard still has it
        // (the same session, freshly read), and otherwise lands on the first
        // layer — which is the base layer, the one every keymap has.
        if let activeLayerID, document.layer(id: activeLayerID) != nil {
            return
        }
        activeLayerID = document.layers.first?.id
    }

    // MARK: - Quick-assign: reading the selection

    /// Whether ⌘Z has anything to write back.
    var canUndo: Bool { undoStack.canUndo }

    /// Whether ⇧⌘Z has anything to write again.
    var canRedo: Bool { undoStack.canRedo }

    /// The selected key's binding, exactly as the layer reported it.
    var selectedBinding: BindingValue? {
        guard let layer = activeLayer, let selectedKey, layer.bindings.indices.contains(selectedKey) else {
            return nil
        }
        return layer.bindings[selectedKey]
    }

    /// What the picker shows for the selected key: the behaviour it currently
    /// carries, described. `nil` when the device never described it, which is a
    /// state the picker says out loud rather than guessing at.
    var selectedBehaviour: BehaviourCatalog.Entry? {
        guard let binding = selectedBinding, binding.behaviorID >= 0 else { return nil }
        return catalog?.entry(id: UInt32(binding.behaviorID))
    }

    /// The draft the parameter editors are showing: the selected key's binding,
    /// pre-filled from its own parameters, with editors derived from the metadata.
    var selectedDraft: BehaviourDraft? {
        guard let document, let entry = selectedBehaviour, let binding = selectedBinding else {
            return nil
        }
        return BehaviourDraft(
            metadata: entry.metadata,
            layerIDs: document.layers.map(\.id),
            prefill: binding,
            usageEncoding: document.usageEncoding,
            defaults: deviceProfile?.pickerDefaults
        )
    }

    // MARK: - Quick-assign: writing

    /// Assigns `behaviourID` to the selected key with the metadata's own
    /// pre-filled parameters, writes it immediately, and **advances** to the next
    /// key in row order.
    ///
    /// One click, one write, one step — this is Quick-assign. The parameters are
    /// not zeros and they are not a favourite of this client's: a behaviour the key
    /// does not already carry is filled from its metadata
    /// (`BehaviourParameterEditor.defaultParameter(layerIDs:)`), so the binding the
    /// keyboard receives is already valid.
    ///
    /// Nothing here blocks the UI: the write is `await`ed on the `StudioClient`
    /// actor, which does its I/O on its own executor, while `isWriting` lets the
    /// picker show the write in flight. A second assign while one is on the wire is
    /// ignored rather than queued — the in-flight label is the reason the click did
    /// nothing, and the row is one click away again once it lands.
    func assign(behaviourID: UInt32, using client: StudioClient) async {
        guard !isWriting,
              let document,
              let layer = activeLayer,
              let position = selectedKey,
              layer.bindings.indices.contains(position),
              let entry = catalog?.entry(id: behaviourID)
        else { return }

        let existing = layer.bindings[position]
        let draft = BehaviourDraft(
            metadata: entry.metadata,
            layerIDs: document.layers.map(\.id),
            prefill: existing,
            usageEncoding: document.usageEncoding,
            defaults: deviceProfile?.pickerDefaults
        )
        let after = draft.binding

        // Choosing the behaviour a key already carries is not an edit: it is the
        // same request to move on. The draft is the binding it started from,
        // parameter for parameter, in the device's own spelling — so this guard
        // is what keeps a re-chosen behaviour off the wire instead of writing a
        // parameter the keyboard would refuse.
        guard after != existing else {
            advance(from: position)
            return
        }

        guard await send(after, layerID: layer.id, position: position, using: client) else { return }
        undoStack.record(
            BindingEdit(layerID: layer.id, position: position, before: existing, after: after)
        )
        advance(from: position)
    }

    /// Changes one parameter of the selected key's binding and writes it
    /// immediately — **without** advancing.
    ///
    /// This is the half of quick-assign that is not one click: after a behaviour
    /// is assigned, its parameters are the key's own, and adjusting one is a
    /// write of its own (and an undo entry of its own). The value is clamped into
    /// the metadata's bounds first, so a typed or stepped value the keyboard never
    /// admitted does not reach the wire.
    func setParameter(at index: Int, to value: UInt32, using client: StudioClient) async {
        guard !isWriting,
              let document,
              let layer = activeLayer,
              let position = selectedKey,
              layer.bindings.indices.contains(position),
              let existing = selectedBinding,
              existing.behaviorID >= 0,
              let entry = catalog?.entry(id: UInt32(existing.behaviorID))
        else { return }

        var draft = BehaviourDraft(
            metadata: entry.metadata,
            layerIDs: document.layers.map(\.id),
            prefill: existing,
            usageEncoding: document.usageEncoding,
            defaults: deviceProfile?.pickerDefaults
        )
        draft.setParameter(at: index, to: value)
        let after = draft.binding
        guard after != existing else { return }

        guard await send(after, layerID: layer.id, position: position, using: client) else { return }
        undoStack.record(
            BindingEdit(layerID: layer.id, position: position, before: existing, after: after)
        )
    }

    /// ⌘Z: writes the **prior** binding back.
    ///
    /// A real write, not a local revert — the keyboard's RAM is the document. The
    /// edit is revealed (its layer, its key) so the undo shows what it undid, and a
    /// refused write puts the edit back on the history rather than losing it.
    func undo(using client: StudioClient) async {
        guard !isWriting, let edit = undoStack.undo() else { return }
        guard await send(edit.before, layerID: edit.layerID, position: edit.position, using: client) else {
            undoStack.undoDidFail(edit)
            return
        }
        reveal(edit)
    }

    /// ⇧⌘Z: writes the edit's own binding again.
    func redo(using client: StudioClient) async {
        guard !isWriting, let edit = undoStack.redo() else { return }
        guard await send(edit.after, layerID: edit.layerID, position: edit.position, using: client) else {
            undoStack.redoDidFail(edit)
            return
        }
        reveal(edit)
    }

    /// The session is over: there is no client to write back through, and a later
    /// session is a different keyboard state, so the history is forgotten.
    func sessionEnded() {
        disconnectObserver?.cancel()
        disconnectObserver = nil
        isWriting = false
        undoStack.clear()
    }

    /// **Discard Unsaved Changes** was performed: the edits the history would
    /// replay no longer exist in the keyboard's RAM, so replaying one would
    /// resurrect a change the user just discarded. Ticket 13 owns the control;
    /// this is the semantics it calls.
    func discardEdits() {
        undoStack.clear()
    }

    /// One write, applied to the document only when the keyboard accepted it.
    private func send(
        _ binding: BindingValue,
        layerID: UInt32,
        position: Int,
        using client: StudioClient
    ) async -> Bool {
        isWriting = true
        writeFailure = nil
        defer { isWriting = false }

        do {
            let result = try await client.setLayerBinding(
                layerID: layerID,
                keyPosition: Int32(position),
                binding: binding.proto
            )
            switch result {
            case .setLayerBindingRespOk:
                apply(binding, layerID: layerID, position: position)
                return true
            case .setLayerBindingRespInvalidLocation:
                writeFailure = "The keyboard has no key \(position) on this layer any more, so the write was refused."
            case .setLayerBindingRespInvalidBehavior:
                writeFailure = "The keyboard refused the behaviour: it no longer reports it."
            case .setLayerBindingRespInvalidParameters:
                writeFailure = "The keyboard refused these parameters."
            case .UNRECOGNIZED(let code):
                writeFailure = "The keyboard answered with a result Tempered does not recognise (\(code))."
            }
            return false
        } catch {
            writeFailure = EditorSession.describe(error)
            if case .transportClosed? = error as? StudioError {
                sessionEnded()
            }
            return false
        }
    }

    /// The document after an accepted write — the one thing that makes the keycap
    /// relabel.
    private func apply(_ binding: BindingValue, layerID: UInt32, position: Int) {
        guard case .ready(let document) = state else { return }
        state = .ready(document.replacingBinding(binding, at: position, inLayer: layerID))
    }

    /// One step along the layout's row order. The walk stops at the end of the
    /// layout — `nil` clears the selection, which closes the picker.
    private func advance(from position: Int) {
        select(key: rowOrder.position(after: position))
    }

    /// Puts the selection on the key an undo or redo changed.
    private func reveal(_ edit: BindingEdit) {
        select(layerID: edit.layerID)
        select(key: edit.position)
    }

    /// Clears the history when the link closes underneath the session.
    ///
    /// The client's notification stream ends with the session (its hub finishes on
    /// disconnect), so the end of the stream **is** the disconnect — no polling, and
    /// nothing to remember to cancel.
    private func observeDisconnect(of client: StudioClient) {
        disconnectObserver?.cancel()
        disconnectObserver = Task { [weak self] in
            for await _ in await client.notifications() {}
            self?.sessionEnded()
        }
    }
}
