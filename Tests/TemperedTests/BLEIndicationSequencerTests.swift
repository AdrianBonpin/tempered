import XCTest
@testable import Tempered

/// Indication sequencing: exactly one inbound indication is in flight, and it is
/// confirmed before the next is expected.
///
/// This is the second half of acceptance criterion 3. On the wire the rule is
/// CoreBluetooth's — the ATT confirmation goes out when the peripheral delegate's
/// callback returns — so what has to be proven is our side of it: no value is
/// handled while another is unconfirmed, and confirmations happen in the order
/// the values arrived.
final class BLEIndicationSequencerTests: XCTestCase {
    func testAnIndicationIsDeliveredAndThenConfirmed() {
        var sequencer = IndicationSequencer()

        XCTAssertEqual(sequencer.receive([0xAB, 0x01, 0xAD]), .deliver([0xAB, 0x01, 0xAD]))
        XCTAssertTrue(sequencer.isAwaitingConfirmation, "the transport must confirm before another is expected")
        XCTAssertEqual(sequencer.deliveredCount, 1)
        XCTAssertEqual(sequencer.confirmedCount, 0)

        XCTAssertTrue(sequencer.confirm())
        XCTAssertFalse(sequencer.isAwaitingConfirmation)
        XCTAssertEqual(sequencer.confirmedCount, 1)
    }

    func testASecondIndicationBeforeTheConfirmationIsAnOutOfOrderArrival() {
        var sequencer = IndicationSequencer()
        _ = sequencer.receive([0x01])

        // The OS cannot legitimately do this; if it does, the reply order the RPC
        // client correlates against is gone, so the bytes are refused rather than
        // delivered late and out of order.
        XCTAssertEqual(
            sequencer.receive([0x02, 0x03]),
            .unconfirmedArrival(bytes: 2)
        )
        XCTAssertEqual(sequencer.deliveredCount, 1, "the refused value must not be counted as delivered")
        XCTAssertTrue(sequencer.isAwaitingConfirmation)

        // Once the first is confirmed, the next is accepted.
        XCTAssertTrue(sequencer.confirm())
        XCTAssertEqual(sequencer.receive([0x04]), .deliver([0x04]))
    }

    func testConfirmingWithNothingOutstandingChangesNothing() {
        var sequencer = IndicationSequencer()
        XCTAssertFalse(sequencer.confirm())
        XCTAssertEqual(sequencer.confirmedCount, 0)
        XCTAssertEqual(sequencer.deliveredCount, 0)
    }

    func testEachDeliveryIsConfirmedExactlyOnceAndInOrder() {
        var sequencer = IndicationSequencer()
        var delivered: [[UInt8]] = []

        for index in 0..<5 {
            guard case .deliver(let bytes) = sequencer.receive([UInt8(index)]) else {
                return XCTFail("indication \(index) was refused while nothing was outstanding")
            }
            delivered.append(bytes)
            XCTAssertEqual(sequencer.deliveredCount, index + 1)
            XCTAssertEqual(sequencer.confirmedCount, index, "confirmed only after confirming")
            XCTAssertTrue(sequencer.confirm())
            XCTAssertEqual(sequencer.confirmedCount, index + 1)
            XCTAssertFalse(sequencer.isAwaitingConfirmation)
        }

        XCTAssertEqual(delivered, (0..<5).map { [UInt8($0)] }, "values are delivered in arrival order")
        XCTAssertEqual(sequencer.deliveredCount, sequencer.confirmedCount)
    }

    func testResetForgetsAnUnconfirmedDeliveryForTheNextLink() {
        var sequencer = IndicationSequencer()
        _ = sequencer.receive([0x01])
        XCTAssertTrue(sequencer.isAwaitingConfirmation)

        sequencer.reset()

        XCTAssertFalse(
            sequencer.isAwaitingConfirmation,
            "a new link must not inherit the dead one's unconfirmed delivery"
        )
        XCTAssertEqual(sequencer.receive([0x02]), .deliver([0x02]))
        // The counts are history, not a claim about the current link.
        XCTAssertEqual(sequencer.deliveredCount, 2)
        XCTAssertEqual(sequencer.confirmedCount, 0)
    }

    func testAnEmptyIndicationIsStillADeliveryThatNeedsConfirming() {
        var sequencer = IndicationSequencer()
        XCTAssertEqual(sequencer.receive([]), .deliver([]))
        XCTAssertTrue(sequencer.isAwaitingConfirmation)
        XCTAssertTrue(sequencer.confirm())
    }
}
