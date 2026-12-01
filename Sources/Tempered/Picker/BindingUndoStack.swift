import Foundation

/// One binding edit, in both directions: what the key held, and what it holds.
///
/// Undo here is a **write**, not a local revert — the keyboard's RAM is the
/// document, so ⌘Z re-sends the prior binding and the keycap relabels from what
/// the device accepted, exactly as an assign does. That is why an edit carries
/// the whole binding rather than a diff.
struct BindingEdit: Equatable, Sendable {
    /// The layer the edit belongs to, by `layer_id`.
    let layerID: UInt32

    /// The key position the edit belongs to.
    let position: Int

    /// What the key held before the edit — what ⌘Z writes back.
    let before: BindingValue

    /// What the key holds after the edit — what ⇧⌘Z writes again.
    let after: BindingValue
}

/// The session's undo history for binding edits, as plain values.
///
/// Foundation-only and free of any notion of a client, so its semantics can be
/// pinned without a device: ordering, redo truncation after a new edit,
/// write-back (undo hands the *prior* binding back, it does not mutate a
/// document), clearing on disconnect, clearing on discard.
///
/// ## The model
///
/// Two stacks. `record` pushes an edit onto the undo history and **empties the
/// redo history**: a new edit after an undo forks the timeline, and the branch
/// that was undone is unreachable by definition.
///
/// `undo()` and `redo()` hand back the edit to replay; they do not perform it.
/// The caller writes it, and only when the keyboard accepted the write does it
/// call nothing at all — the stack has already moved. A failed write is put back
/// with `undoDidFail`/`redoDidFail`, so a refused write cannot lose history.
///
/// ## What is deliberately not here
///
/// Combos and runtime-behaviour configs have their own edits and their own
/// tickets (15 and 16). The spec's undo is *binding edits only*, and a history
/// that quietly held other kinds would make ⌘Z mean something different
/// depending on what was last touched.
struct BindingUndoStack: Equatable, Sendable {
    /// Edits that ⌘Z can walk back, oldest first.
    private(set) var undoable: [BindingEdit] = []

    /// Edits that ⇧⌘Z can replay, oldest first. Never survives a new edit.
    private(set) var redoable: [BindingEdit] = []

    var canUndo: Bool { !undoable.isEmpty }
    var canRedo: Bool { !redoable.isEmpty }

    /// Records an edit that has been accepted by the keyboard.
    ///
    /// A no-op edit is not history: re-assigning the same binding would otherwise
    /// make ⌘Z spend a keystroke doing nothing.
    mutating func record(_ edit: BindingEdit) {
        guard edit.before != edit.after else { return }
        undoable.append(edit)
        redoable.removeAll()
    }

    /// The edit ⌘Z should write back: its `before`. `nil` when there is nothing
    /// to undo.
    mutating func undo() -> BindingEdit? {
        guard let edit = undoable.popLast() else { return nil }
        redoable.append(edit)
        return edit
    }

    /// The edit ⇧⌘Z should write again: its `after`.
    mutating func redo() -> BindingEdit? {
        guard let edit = redoable.popLast() else { return nil }
        undoable.append(edit)
        return edit
    }

    /// Puts an undone edit back where it was, because its write was refused.
    mutating func undoDidFail(_ edit: BindingEdit) {
        guard redoable.last == edit else { return }
        redoable.removeLast()
        undoable.append(edit)
    }

    /// Puts a redone edit back where it was, because its write was refused.
    mutating func redoDidFail(_ edit: BindingEdit) {
        guard undoable.last == edit else { return }
        undoable.removeLast()
        redoable.append(edit)
    }

    /// Forgets everything: a session ended, or the keyboard's RAM was reset to
    /// what it holds in NVS.
    ///
    /// Both callers invalidate the history for the same reason. After a
    /// disconnect the client it would write through is gone, and a later session
    /// is a different keyboard state. After **Discard Unsaved Changes** the edits
    /// the history would replay no longer exist in RAM, so replaying one would
    /// resurrect a change the user just discarded.
    mutating func clear() {
        undoable.removeAll()
        redoable.removeAll()
    }
}
