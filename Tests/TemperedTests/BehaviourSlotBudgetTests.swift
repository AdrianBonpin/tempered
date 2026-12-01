import XCTest
@testable import Tempered

/// The per-kind availability arithmetic — the part of ticket 16 the wire does not
/// hand over.
///
/// `get_custom_behaviors` reports one **total** and lists claimed slots with their
/// kind. Everything here is derived from those two facts, and the test that matters
/// most is the one that fails for a client which counts down from the total alone:
/// with the hold-taps exhausted it would claim four slots are free and offer a
/// create the keyboard answers `NO_SPACE` to.
final class BehaviourSlotBudgetTests: XCTestCase {
    // MARK: - The fresh pool

    func testAFreshTemperReportsTheDeclaredPartition() {
        let budget = BehaviourSlotBudget(totalCapacity: 12, claimedKinds: [])

        XCTAssertEqual(budget.totalCapacity, 12)
        XCTAssertEqual(budget.claimedTotal, 0)
        XCTAssertEqual(budget.totalFree, 12)
        XCTAssertEqual(budget.free(of: "hold-tap"), 8)
        XCTAssertEqual(budget.free(of: "sticky-key"), 4)
        XCTAssertTrue(budget.canCreate("hold-tap"))
        XCTAssertTrue(budget.canCreate("sticky-key"))
        XCTAssertTrue(budget.isPartitionReconciled)
        XCTAssertEqual(budget.creatableKinds, ["hold-tap", "sticky-key"], "pool order")

        XCTAssertEqual(budget.summary(for: "hold-tap"), "8 of 8 hold-tap slots free")
        XCTAssertEqual(budget.summary(for: "sticky-key"), "4 of 4 sticky-key slots free")
        XCTAssertEqual(budget.totalSummary, "12 runtime-behaviour slots on this keyboard")
    }

    func testClaimedSlotsAreCountedPerKind() {
        let budget = BehaviourSlotBudget(
            totalCapacity: 12,
            claimedKinds: ["hold-tap", "sticky-key", "hold-tap"]
        )

        XCTAssertEqual(budget.claimedTotal, 3)
        XCTAssertEqual(budget.entry(for: "hold-tap")?.claimed, 2)
        XCTAssertEqual(budget.entry(for: "sticky-key")?.claimed, 1)
        XCTAssertEqual(budget.free(of: "hold-tap"), 6)
        XCTAssertEqual(budget.free(of: "sticky-key"), 3)
        XCTAssertEqual(budget.summary(for: "hold-tap"), "6 of 8 hold-tap slots free")
        XCTAssertEqual(budget.summary(for: "sticky-key"), "3 of 4 sticky-key slots free")
        XCTAssertEqual(budget.totalFree, 9)
    }

    // MARK: - The trap: counting down from the total alone is wrong

    func testCountingDownFromTheTotalAloneWouldOfferACreateTheKeyboardRefuses() {
        // Eight hold-taps claimed, no sticky keys: the pool is not full — three or
        // four slots remain — but every one of them is a sticky key.
        let budget = BehaviourSlotBudget(
            totalCapacity: 12,
            claimedKinds: Array(repeating: "hold-tap", count: 8)
        )

        XCTAssertEqual(budget.totalFree, 4, "the figure a client that only knew the total would use")
        XCTAssertEqual(budget.free(of: "hold-tap"), 0, "and the figure that decides NO_SPACE")
        XCTAssertNotEqual(budget.totalFree, budget.free(of: "hold-tap") ?? 0)

        XCTAssertFalse(
            budget.canCreate("hold-tap"),
            "an enabled hold-tap create here is exactly the NO_SPACE surprise ticket 16 forbids"
        )
        XCTAssertTrue(budget.canCreate("sticky-key"), "the sticky-key spares are untouched")
        XCTAssertEqual(budget.free(of: "sticky-key"), 4)
        XCTAssertEqual(budget.summary(for: "hold-tap"), "0 of 8 hold-tap slots free")
    }

    func testAnExhaustedKindReportsZeroFreeAndNoRoomEvenThoughThePoolHasSome() {
        let budget = BehaviourSlotBudget(
            totalCapacity: 12,
            claimedKinds: Array(repeating: "hold-tap", count: 8) + ["sticky-key"]
        )
        XCTAssertEqual(budget.totalFree, 3)
        XCTAssertEqual(budget.free(of: "hold-tap"), 0)
        XCTAssertFalse(budget.canCreate("hold-tap"))
        XCTAssertEqual(budget.free(of: "sticky-key"), 3)
    }

    func testAFullPoolClosesEveryCreate() {
        let budget = BehaviourSlotBudget(
            totalCapacity: 12,
            claimedKinds: Array(repeating: "hold-tap", count: 8)
                + Array(repeating: "sticky-key", count: 4)
        )
        XCTAssertEqual(budget.totalFree, 0)
        XCTAssertFalse(budget.canCreate("hold-tap"))
        XCTAssertFalse(budget.canCreate("sticky-key"))
        XCTAssertEqual(budget.summary(for: "hold-tap"), "0 of 8 hold-tap slots free")
        XCTAssertEqual(budget.summary(for: "sticky-key"), "0 of 4 sticky-key slots free")
    }

    func testFreeSlotsNeverGoNegative() {
        // A pool the client under-counted: more claims than the partition allows.
        // The figure is clamped rather than shown as a negative number of slots.
        let budget = BehaviourSlotBudget(
            totalCapacity: 12,
            claimedKinds: Array(repeating: "hold-tap", count: 9)
        )
        XCTAssertEqual(budget.free(of: "hold-tap"), 0)
        XCTAssertFalse(budget.canCreate("hold-tap"))
    }

    // MARK: - The fallback for a keyboard the client does not understand

    func testAnUnreconciledPartitionReportsNoPerKindCapacityRatherThanGuessing() {
        // A pool of 13 slots is not 8 + 4: the client has no idea how the extra
        // slot is shared, and inventing an answer is how a user ends up told there
        // is room where there is none.
        let budget = BehaviourSlotBudget(totalCapacity: 13, claimedKinds: [])

        XCTAssertFalse(budget.isPartitionReconciled)
        XCTAssertNil(budget.free(of: "hold-tap"))
        XCTAssertNil(budget.free(of: "sticky-key"))
        XCTAssertEqual(
            budget.summary(for: "hold-tap"),
            "0 hold-tap slots claimed; this keyboard does not report how many it has."
        )
        XCTAssertTrue(
            budget.canCreate("hold-tap"),
            "the pool as a whole has room, so a create is offered and the device's answer decides"
        )
    }

    func testANoSpaceRefusalPinsThatKindsCapacity() {
        // The unreconciled pool refuses a hold-tap with NO_SPACE at three claimed:
        // that refusal *is* the capacity, so the control closes from then on.
        let guessed = BehaviourSlotBudget(
            totalCapacity: 13,
            claimedKinds: Array(repeating: "hold-tap", count: 3)
        )
        XCTAssertNil(guessed.free(of: "hold-tap"))
        XCTAssertTrue(guessed.canCreate("hold-tap"))

        let learned = guessed.learningNoSpace(for: "hold-tap")
        XCTAssertEqual(learned.free(of: "hold-tap"), 0)
        XCTAssertFalse(learned.canCreate("hold-tap"), "the same refusal cannot happen twice")
        XCTAssertEqual(learned.summary(for: "hold-tap"), "0 of 3 hold-tap slots free")
        XCTAssertTrue(learned.canCreate("sticky-key"), "learning one kind says nothing about the other")

        // The learned capacity survives the next pool read, and a later claim of
        // that kind still cannot be offered.
        let afterAnotherClaim = BehaviourSlotBudget(
            totalCapacity: 13,
            claimedKinds: Array(repeating: "hold-tap", count: 4),
            learnedCapacities: learned.learnedCapacities
        )
        XCTAssertEqual(afterAnotherClaim.free(of: "hold-tap"), 0)
        XCTAssertFalse(afterAnotherClaim.canCreate("hold-tap"))
    }

    func testAClaimedKindOutsideThePartitionIsShownButNotCreatable() {
        let budget = BehaviourSlotBudget(totalCapacity: 12, claimedKinds: ["mod-morph"])

        XCTAssertEqual(budget.entries.map(\.kind), ["hold-tap", "sticky-key", "mod-morph"])
        XCTAssertEqual(budget.entry(for: "mod-morph")?.claimed, 1)
        XCTAssertNil(budget.free(of: "mod-morph"))
        XCTAssertFalse(
            budget.canCreate("mod-morph"),
            "nothing describes a kind the pool does not declare, so no create is offered for it"
        )
        XCTAssertEqual(budget.creatableKinds, ["hold-tap", "sticky-key"])
        XCTAssertEqual(budget.claimedTotal, 1)
    }

    // MARK: - The client's partition is the device's partition

    func testTheDeclaredPartitionMatchesTheSyntheticDevicesPool() {
        // The one cross-check that keeps client and fixture honest: if the fork's
        // split changes (or the fixture drifts from it), availability would be
        // computed from a partition the keyboard does not have.
        XCTAssertEqual(
            BehaviourSlotBudget.declaredPartition.reduce(0) { $0 + $1.capacity },
            Int(TemperForkPool.customBehaviourCapacity)
        )
        for declared in BehaviourSlotBudget.declaredPartition {
            let kind = TemperCustomBehaviourKind(rawValue: declared.kind)
            XCTAssertEqual(
                kind?.spareCount,
                declared.capacity,
                "\(declared.kind)'s declared capacity is the fixture's spare count"
            )
        }
        XCTAssertEqual(
            BehaviourSlotBudget.declaredPartition.map(\.kind),
            TemperForkPool.customBehaviourKinds.map(\.rawValue),
            "and in the pool's own order"
        )
    }

    // MARK: - Copy

    func testDefaultNamesComeFromTheKindAlone() {
        let fresh = BehaviourSlotBudget(totalCapacity: 12, claimedKinds: [])
        XCTAssertEqual(fresh.defaultName(for: "hold-tap"), "Hold-Tap 1")
        XCTAssertEqual(fresh.defaultName(for: "sticky-key"), "Sticky-Key 1")

        let claimed = BehaviourSlotBudget(totalCapacity: 12, claimedKinds: ["sticky-key", "sticky-key"])
        XCTAssertEqual(claimed.defaultName(for: "sticky-key"), "Sticky-Key 3")
        XCTAssertEqual(claimed.defaultName(for: "hold-tap"), "Hold-Tap 1")
        XCTAssertEqual(claimed.defaultName(for: "mod-morph"), "Mod-Morph 1")
    }

    func testAnUnknownKindHasNoSlotsToReport() {
        let budget = BehaviourSlotBudget(totalCapacity: 12, claimedKinds: [])
        XCTAssertNil(budget.entry(for: "mod-morph"))
        XCTAssertFalse(budget.canCreate("mod-morph"))
        XCTAssertEqual(budget.summary(for: "mod-morph"), "This keyboard has no mod-morph slots.")
    }
}
