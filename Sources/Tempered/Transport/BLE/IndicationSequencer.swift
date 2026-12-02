/// Orders inbound GATT indications and accounts for their confirmations.
///
/// The keyboard answers every request as a **GATT indication**, which the ATT
/// layer will not deliver the next of until the client has confirmed the one
/// before it. CoreBluetooth does that confirmation for us — it is sent when the
/// peripheral delegate's `didUpdateValueFor` returns — which means the rule the
/// transport has to hold is about *us*: never hand a delivery off to another
/// task and return, because that lets the OS confirm and deliver the next
/// indication before the first one has been accounted for, and a reply can then
/// overtake the one it followed.
///
/// `BLETransport` therefore applies each value synchronously, in the delegate
/// callback, and calls `confirm()` before returning. This type is the bookkeeping
/// that proves it: one delivery in flight at a time, confirmations in the order
/// deliveries happened, and an arrival while one is still unconfirmed reported as
/// what it is — a link that is not behaving like an indication channel, which is
/// a failure to surface rather than data to drop silently.
///
/// It is a plain value with no CoreBluetooth in it, so the sequencing is provable
/// in tests that have no radio.
struct IndicationSequencer: Sendable, Equatable {
    /// What to do with a value the OS just delivered.
    enum Outcome: Equatable, Sendable {
        /// No delivery was outstanding: these bytes go to the client, and the
        /// caller must `confirm()` before expecting another indication.
        case deliver([UInt8])

        /// A second indication arrived before the first was confirmed. The bytes
        /// are not delivered: the ordering guarantee the RPC client depends on is
        /// already broken, so the link is reported as failed instead of being fed
        /// a reply that may belong before the one still being handled.
        case unconfirmedArrival(bytes: Int)
    }

    /// Whether a delivery has happened that has not been confirmed yet.
    private(set) var isAwaitingConfirmation = false

    /// Deliveries handed to the client, in order.
    private(set) var deliveredCount = 0

    /// Confirmations recorded, in order.
    private(set) var confirmedCount = 0

    /// Takes one indication's value.
    mutating func receive(_ bytes: [UInt8]) -> Outcome {
        guard !isAwaitingConfirmation else {
            return .unconfirmedArrival(bytes: bytes.count)
        }
        isAwaitingConfirmation = true
        deliveredCount += 1
        return .deliver(bytes)
    }

    /// Records the confirmation CoreBluetooth sent for the delivery in flight.
    ///
    /// - Returns: whether there was a delivery to confirm. Confirming nothing is
    ///   not an error — the link may have been torn down mid-callback — it just
    ///   changes nothing.
    @discardableResult
    mutating func confirm() -> Bool {
        guard isAwaitingConfirmation else { return false }
        isAwaitingConfirmation = false
        confirmedCount += 1
        return true
    }

    /// Forgets the delivery in flight, for a link that is gone: a confirmation
    /// will never arrive, and a new link must not inherit the debt.
    mutating func reset() {
        isAwaitingConfirmation = false
    }
}
