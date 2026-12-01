import XCTest
@testable import Tempered

/// The undo history's semantics, as plain values: ordering, write-back, redo
/// truncation, and the two events that must erase it.
///
/// The stack does not perform writes — it hands back the edit to replay — so
/// these tests pin the *decisions* without a device. `QuickAssignTests` pins the
/// other half: that ⌘Z really does write the prior binding to the Synthetic
/// Temper.
final class BindingUndoStackTests: XCTestCase {
    private let q = BindingValue(behaviorID: 0, param1: 0x14, param2: 0)
    private let w = BindingValue(behaviorID: 0, param1: 0x1A, param2: 0)

    private func edit(
        position: Int,
        before: BindingValue,
        after: BindingValue,
        layerID: UInt32 = 0
    ) -> BindingEdit {
        BindingEdit(layerID: layerID, position: position, before: before, after: after)
    }

    func testUndoHandsBackThePriorBindingInReverseOrder() {
        var stack = BindingUndoStack()
        let first = edit(position: 0, before: q, after: w)
        let second = edit(position: 1, before: w, after: q)

        stack.record(first)
        stack.record(second)

        XCTAssertTrue(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.undo(), second, "the most recent edit is undone first")
        XCTAssertEqual(stack.undo(), first)
        XCTAssertNil(stack.undo(), "an empty history has nothing to write back")

        XCTAssertFalse(stack.canUndo)
        XCTAssertTrue(stack.canRedo)
    }

    func testRedoReplaysTheEditInTheOrderItWasUndone() {
        var stack = BindingUndoStack()
        let first = edit(position: 0, before: q, after: w)
        let second = edit(position: 1, before: w, after: q)
        stack.record(first)
        stack.record(second)
        _ = stack.undo()
        _ = stack.undo()

        XCTAssertEqual(stack.redo(), first)
        XCTAssertEqual(stack.redo(), second)
        XCTAssertNil(stack.redo())
        XCTAssertTrue(stack.canUndo)
    }

    func testANewEditTruncatesTheRedoHistory() {
        var stack = BindingUndoStack()
        let first = edit(position: 0, before: q, after: w)
        stack.record(first)
        _ = stack.undo()

        XCTAssertTrue(stack.canRedo)
        stack.record(edit(position: 2, before: q, after: w))

        XCTAssertFalse(stack.canRedo, "editing after an undo forks the timeline; the old branch is unreachable")
        XCTAssertEqual(stack.undoable.count, 1)
    }

    func testANoOpEditIsNotHistory() {
        var stack = BindingUndoStack()
        stack.record(edit(position: 0, before: q, after: q))

        XCTAssertFalse(stack.canUndo, "re-assigning what a key already holds must not cost a keystroke to undo")
    }

    func testARefusedUndoWriteKeepsTheEditOnTheHistory() throws {
        var stack = BindingUndoStack()
        let edit = self.edit(position: 0, before: q, after: w)
        stack.record(edit)

        let undone = stack.undo()
        stack.undoDidFail(try XCTUnwrap(undone))

        XCTAssertTrue(stack.canUndo, "the keyboard refused the write, so the edit is still undoable")
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.undo(), edit, "and it is handed back again")
    }

    func testARefusedRedoWriteKeepsTheEditOnTheHistory() throws {
        var stack = BindingUndoStack()
        let edit = self.edit(position: 0, before: q, after: w)
        stack.record(edit)
        _ = stack.undo()

        let redone = stack.redo()
        stack.redoDidFail(try XCTUnwrap(redone))

        XCTAssertTrue(stack.canRedo)
        XCTAssertFalse(stack.canUndo)
    }

    func testDisconnectAndDiscardBothEraseTheHistory() {
        var stack = BindingUndoStack()
        stack.record(edit(position: 0, before: q, after: w))
        stack.record(edit(position: 1, before: w, after: q))
        _ = stack.undo()

        stack.clear()
        XCTAssertFalse(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
        XCTAssertTrue(stack.undoable.isEmpty)
        XCTAssertTrue(stack.redoable.isEmpty)
    }

    func testTheEditCarriesTheLayerAndPositionItBelongsTo() throws {
        var stack = BindingUndoStack()
        stack.record(edit(position: 30, before: q, after: w, layerID: 2))

        let undone = try XCTUnwrap(stack.undo())
        XCTAssertEqual(undone.layerID, 2, "undo writes to the layer the edit was made on, not the layer on screen")
        XCTAssertEqual(undone.position, 30)
        XCTAssertEqual(undone.before, q, "undo replays the *prior* binding")
        XCTAssertEqual(undone.after, w)
    }
}
