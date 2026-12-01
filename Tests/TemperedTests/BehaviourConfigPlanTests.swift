import SwiftProtobuf
import XCTest
@testable import Tempered

/// Ticket 16's write size: a behaviour-config write must fit the client's
/// deliberately small frame budget by being split, not by raising the cap.
///
/// `StudioClientConfiguration`'s 128 bytes is another ticket's tested policy
/// ("small request frames", "never assume firmware buffer sizes"), and a hold-tap's
/// seven field keys encode to more than that on their own — so a full edit is a
/// sequence of valid partial writes. These tests pin the split and prove each
/// request would pass the client's own check.
final class BehaviourConfigPlanTests: XCTestCase {
    /// The client's documented conservative cap.
    private let limit = 128

    func testASingleFieldEditFitsOneRequest() {
        let batches = BehaviourConfigPlan.batches(
            fields: [field("tapping_term_ms", 260)],
            id: 15,
            displayName: "Home-row A",
            requestLimit: limit
        )
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(batches[0].map(\.key), ["tapping_term_ms"])
    }

    func testAFullHoldTapConfigIsSplitToFitTheFrameBudget() throws {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)
        let all = form.fields.map(\.key)
        XCTAssertEqual(all.count, 7)

        // Change every field, which is a legitimate thing to do to a new behaviour.
        form.setInteger("tapping_term_ms", 260)
        form.setInteger("quick_tap_ms", 140)
        form.setInteger("require_prior_idle_ms", -1)
        form.setChoice("flavor", index: 2)
        form.setToggle("hold_trigger_on_release", true)
        form.setToggle("retro_tap", true)
        form.setPositions("hold_trigger_key_positions", [3, 12, 27])
        let fields = form.configFields()
        XCTAssertEqual(fields.map(\.key), all, "every field changed, so every field is written")

        let batches = BehaviourConfigPlan.batches(
            fields: fields,
            id: 15,
            displayName: "Home-row A",
            requestLimit: limit
        )

        XCTAssertGreaterThan(
            batches.count,
            1,
            "seven field keys do not fit 128 bytes, which is why the write is split"
        )
        for batch in batches {
            let size = encodedSize(of: batch, id: 15, displayName: "Home-row A")
            XCTAssertLessThanOrEqual(
                size,
                limit,
                "each request fits the client's budget, so none is refused as requestTooLarge"
            )
        }
        XCTAssertEqual(
            batches.flatMap { $0 }.map(\.key),
            all,
            "the split preserves the descriptor order and loses no field"
        )
    }

    func testARenameWithNoFieldEditsStillProducesOneRequest() {
        let batches = BehaviourConfigPlan.batches(
            fields: [],
            id: 15,
            displayName: "Renamed",
            requestLimit: limit
        )
        XCTAssertEqual(batches.count, 1)
        XCTAssertTrue(batches[0].isEmpty, "the request still carries the new name")
    }

    func testAFieldTooLargeOnItsOwnIsNotDropped() {
        // A pathological key cannot be split, and silently dropping it would be a
        // lie. It becomes its own batch, and the client's typed refusal reports it.
        let huge = field(String(repeating: "k", count: 400), 1)
        let batches = BehaviourConfigPlan.batches(
            fields: [field("flavor", 1), huge],
            id: 15,
            displayName: nil,
            requestLimit: limit
        )
        XCTAssertEqual(batches.count, 2)
        XCTAssertEqual(batches[1].map(\.key), [huge.key])
    }

    func testThePlanFitsAnyBudgetTheClientStates() {
        // No second copy of the cap: the plan is a function of the client's number.
        let fields = (0..<5).map { field("field_\($0)", Int32($0)) }
        let generous = BehaviourConfigPlan.batches(
            fields: fields,
            id: 15,
            displayName: "Everything",
            requestLimit: 1024
        )
        XCTAssertEqual(generous.count, 1, "a generous budget needs no split")
    }

    // MARK: - Fixtures

    private func field(_ key: String, _ value: Int32) -> Zmk_Behaviors_ConfigField {
        .with {
            $0.key = key
            $0.value = .integer(value)
        }
    }

    /// The serialised size of the request a batch would become, measured the way
    /// the plan measures it: with a maximum `request_id`.
    private func encodedSize(
        of fields: [Zmk_Behaviors_ConfigField],
        id: UInt32,
        displayName: String?
    ) -> Int {
        let request = Zmk_Studio_Request.with {
            $0.requestID = .max
            $0.behaviors = .with {
                $0.setCustomBehavior = .with {
                    $0.id = id
                    $0.config = fields
                    if let displayName { $0.displayName = displayName }
                }
            }
        }
        return (try? request.serializedData().count) ?? .max
    }
}
