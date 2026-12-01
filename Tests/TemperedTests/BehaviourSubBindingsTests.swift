import XCTest
@testable import Tempered

/// Criterion 4's other half: what a runtime behaviour refuses to let you edit.
///
/// A runtime pool slot wraps a devicetree parent (`&kp` for both of the fork's
/// kinds), and `get_behavior_details` describes the cells that parent takes. Those
/// descriptions are what the route shows read-only — the firmware has no request
/// that writes a sub-binding — so the tests pin both what is displayed and the
/// explanation that keeps the display honest.
final class BehaviourSubBindingsTests: XCTestCase {
    func testAHoldTapsSubBindingsShowTwoKeyCells() {
        let subBindings = BehaviourSubBindings(
            metadata: TemperCustomBehaviourKind.holdTap.parameterMetadata
        )

        XCTAssertEqual(subBindings.cellCount, 2, "a hold-tap takes hold, then tap")
        XCTAssertEqual(subBindings.cells.map(\.index), [1, 2])
        XCTAssertEqual(subBindings.cells.map(\.name), ["Key", "Key"])
        XCTAssertEqual(
            subBindings.cells[0].domain,
            .keyUsage(keyboardMax: 0xE7, consumerMax: 0x29C)
        )
        XCTAssertEqual(
            subBindings.cells[0].label,
            "Cell 1 — Key (a HID usage, up to 0xE7 or 0x29C)"
        )
        XCTAssertTrue(
            subBindings.summary.contains("2 binding cells"),
            "the row's summary names how many cells a binding carries: got \(subBindings.summary)"
        )
        XCTAssertTrue(subBindings.summary.contains("HID usage"))
    }

    func testAStickyKeysSubBindingsShowOneKeyCell() {
        let subBindings = BehaviourSubBindings(
            metadata: TemperCustomBehaviourKind.stickyKey.parameterMetadata
        )
        XCTAssertEqual(subBindings.cellCount, 1, "a sticky key takes one key to hold")
        XCTAssertEqual(subBindings.cells[0].index, 1)
        XCTAssertEqual(subBindings.summary.hasPrefix("Takes 1 binding cell:"), true)
    }

    func testAModifierOnlyCellSaysSo() {
        let description = Zmk_Behaviors_BehaviorParameterValueDescription.with {
            $0.name = "Modifiers"
            $0.hidUsage = .with { $0.keyboardMax = 0xE7; $0.consumerMax = 0 }
        }
        XCTAssertEqual(
            BehaviourParameterDomain(description),
            .keyUsage(keyboardMax: 0xE7, consumerMax: 0)
        )
        XCTAssertEqual(BehaviourParameterDomain(description).explanation, "a HID usage, up to 0xE7")
    }

    func testTheOtherParameterShapesAreDescribedNotDropped() {
        XCTAssertEqual(
            BehaviourParameterDomain(.with { $0.layerID = Zmk_Behaviors_BehaviorParameterLayerId() }),
            .layer
        )
        XCTAssertEqual(
            BehaviourParameterDomain(.with {
                $0.range = .with { $0.min = 0; $0.max = 4 }
            }),
            .range(min: 0, max: 4)
        )
        XCTAssertEqual(
            BehaviourParameterDomain(.with { $0.constant = 7 }),
            .constant(7)
        )
        XCTAssertEqual(
            BehaviourParameterDomain(.with { $0.nil = Zmk_Behaviors_BehaviorParameterNil() }),
            .nothing
        )
        XCTAssertEqual(BehaviourParameterDomain(Zmk_Behaviors_BehaviorParameterValueDescription()), .unknown("unrecognised parameter type"))
    }

    func testMetadataWithNoParameterSetMeansNoCells() {
        let subBindings = BehaviourSubBindings(metadata: [])
        XCTAssertTrue(subBindings.isEmpty)
        XCTAssertEqual(subBindings.cellCount, 0)
        XCTAssertEqual(subBindings.summary, "Takes no binding cells.")
    }

    func testAnEmptyParameterListIsARealAnswerNotAMissingOne() {
        // A sticky key's second cell takes nothing; it is reported as an empty
        // list, which is why the display must not invent a cell for it.
        let subBindings = BehaviourSubBindings(
            metadata: [.with {
                $0.param1 = [.with { $0.name = "Key"; $0.hidUsage = .with { $0.keyboardMax = 0xE7 } }]
                $0.param2 = []
            }]
        )
        XCTAssertEqual(subBindings.cellCount, 1)
        XCTAssertEqual(subBindings.cells.map(\.index), [1])
    }

    func testTheExplanatoryNoteSaysWhyTheDisplayIsReadOnly() {
        let note = BehaviourSubBindings.explanatoryNote
        XCTAssertTrue(note.contains("supplies the values"), "the note says where the values come from")
        XCTAssertTrue(note.contains("no request that edits them here"), "and why there is no editor")
    }
}
