import SwiftProtobuf
import XCTest
@testable import Tempered

/// The combo pool's one job: tell the truth about a **sparse** slot list.
///
/// The firmware's `encode_combos` skips every slot whose `combo_used` bit is clear,
/// so `get_combos` reports the occupied indices and nothing else — an absent index
/// is an empty slot (glossary: *Slot*), not a present-and-empty one. A client that
/// padded the list to "index + 1" rows would invent slots the keyboard never sent,
/// and these tests pin that it does not: a gap stays a gap, and the capacity is
/// reported separately from the occupancy.
final class ComboPoolTests: XCTestCase {
    // MARK: - Sparse truth

    func testAGapStaysAGapAndCapacityIsReportedSeparately() {
        // The reply the device sends for three combos with holes: 0, 3 and 10 —
        // exactly what `SyntheticDeviceComboTests.testSparseIndicesStaySparse`
        // produces on the wire.
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.combos = [entry(0), entry(3), entry(10)]
            $0.maxCombos = TemperForkPool.comboCapacity
            $0.maxKeysPerCombo = TemperForkPool.comboMaxKeys
        })

        XCTAssertEqual(pool.indices, [0, 3, 10], "the slots the keyboard holds, in its own order")
        XCTAssertEqual(pool.count, 3, "no filler entries for the seven gaps")
        XCTAssertEqual(pool.capacity, 64, "max_combos is the pool size, occupied slots included")
        XCTAssertEqual(pool.maxKeysPerCombo, 4, "max_keys_per_combo is what a chord may hold")
        XCTAssertEqual(pool.freeSlotCount, 61)
        XCTAssertFalse(pool.isFull)
        XCTAssertFalse(pool.isEmpty)
    }

    func testTheOccupiedIndicesAreOneLineSoAGapReadsAsAGap() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.combos = [entry(0), entry(3), entry(10)]
            $0.maxCombos = 64
        })

        XCTAssertEqual(pool.indexSummary, "0, 3, 10")
        XCTAssertEqual(pool.occupancy, "3 of 64 combo slots in use")
    }

    func testAFreshTemperReportsAnEmptyPoolWithItsCapacity() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.maxCombos = TemperForkPool.comboCapacity
            $0.maxKeysPerCombo = TemperForkPool.comboMaxKeys
        })

        XCTAssertTrue(pool.isEmpty)
        XCTAssertEqual(pool.count, 0)
        XCTAssertEqual(pool.indexSummary, "none", "an empty pool says so rather than reading as a gap")
        XCTAssertEqual(pool.occupancy, "0 of 64 combo slots in use")
        XCTAssertEqual(pool.firstFreeIndex, 0, "add_combo claims the lowest free slot")
    }

    func testASlotIsItsIndexAndOnlyThatIndex() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.combos = [entry(3)]
            $0.maxCombos = 64
        })

        let slot = pool.slot(at: 3)
        XCTAssertEqual(slot?.index, 3, "the index IS the identity")
        XCTAssertNil(pool.slot(at: 0), "an absent index is an empty slot, and reports as nothing")
        XCTAssertNil(pool.slot(at: 2))
        XCTAssertTrue(pool.contains(3))
        XCTAssertFalse(pool.contains(4))
    }

    func testTheLowestFreeSlotIsComputedFromTheHoles() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            // 0 and 2 taken: the lowest free index is 1, not 3.
            $0.combos = [entry(0), entry(2)]
            $0.maxCombos = 4
        })

        XCTAssertEqual(pool.firstFreeIndex, 1, "add_combo fills the lowest gap, not the end")
        XCTAssertEqual(pool.freeSlotCount, 2)
    }

    func testAFullPoolOffersNoFreeIndex() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.combos = [entry(0), entry(1)]
            $0.maxCombos = 2
        })

        XCTAssertTrue(pool.isFull, "two of two slots hold a combo")
        XCTAssertNil(pool.firstFreeIndex, "a full pool has nowhere to put a combo")
        XCTAssertEqual(pool.freeSlotCount, 0)
    }

    /// A device that repeats an index (it should not) cannot make this type report
    /// two rows for one slot: the index is the identity, so the last one wins and
    /// the list stays one entry per slot.
    func testARepeatedIndexCollapsesIntoOneSlot() {
        let pool = ComboPool(Zmk_Combos_Combos.with {
            $0.combos = [entry(1, timeout: 100), entry(1, timeout: 200)]
            $0.maxCombos = 8
        })

        XCTAssertEqual(pool.indices, [1])
        XCTAssertEqual(pool.slot(at: 1)?.combo.timeoutMs, 200)
    }

    // MARK: - The combo value round-trip

    func testAComboSurvivesTheWireMappingBothWays() {
        let proto = Zmk_Combos_Combos.with {
            $0.combos = [
                .with {
                    $0.index = 7
                    $0.combo = .with {
                        $0.keyPositions = [12, 13]
                        $0.binding = TemperBinding.kp(.escape).proto
                        $0.layers = 0b110
                        $0.timeoutMs = 275
                        $0.requirePriorIdleMs = -1
                        $0.slowRelease = true
                    }
                }
            ]
            $0.maxCombos = 64
            $0.maxKeysPerCombo = 4
        }

        let pool = ComboPool(proto)
        let combo = try? XCTUnwrap(pool.slot(at: 7)?.combo)
        XCTAssertEqual(combo?.keyPositions, [12, 13])
        XCTAssertEqual(combo?.binding, BindingValue(TemperBinding.kp(.escape).proto))
        XCTAssertEqual(combo?.layers, 0b110)
        XCTAssertEqual(combo?.timeoutMs, 275)
        XCTAssertEqual(combo?.requirePriorIdleMs, -1, "−1 (disabled) survives as itself")
        XCTAssertEqual(combo?.slowRelease, true)

        XCTAssertEqual(combo?.proto, proto.combos.first?.combo, "the same bytes go back out")
        XCTAssertEqual(combo?.chordSummary, "keys 12, 13")
    }

    // MARK: - Builders

    /// One reported slot, with a two-key chord binding `&kp A`.
    private func entry(_ index: UInt32, timeout: Int32 = 200) -> Zmk_Combos_ComboEntry {
        .with {
            $0.index = index
            $0.combo = .with {
                $0.keyPositions = [0, 1]
                $0.binding = TemperBinding.kp(.a).proto
                $0.timeoutMs = timeout
            }
        }
    }
}
