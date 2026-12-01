import SwiftProtobuf

/// Splits a behaviour-config write into as many requests as the client's frame
/// budget allows.
///
/// Why this exists rather than "one request per save": `StudioClientConfiguration`
/// caps a request at 128 bytes on purpose ("a deliberately small client-side
/// policy", spec: "small request frames", "never assume firmware buffer sizes"),
/// and a hold-tap's seven config fields encode to roughly 150 bytes on their own —
/// the field *keys* are most of it. A full form edit is a legitimate write, so the
/// client must not answer it with `requestTooLarge`; it splits instead.
///
/// The firmware matches each field by `key` and validates each request's fields
/// atomically, so a split write is a sequence of valid partial writes rather than
/// one atomic transaction. That is stated plainly here because it is the cost of
/// the split: if a later batch is refused, the earlier ones are already in the
/// slot's RAM config, and the route refreshes to show exactly that rather than
/// pretending nothing happened.
///
/// The fit test uses the *encoded* size, not an estimate: each candidate batch is
/// serialised as the request it would become, with a deliberately maximum
/// `request_id`, so the real request (whose id is smaller) can only be shorter than
/// the one measured.
enum BehaviourConfigPlan {
    /// The config batches to send for one save, in order.
    ///
    /// Always at least one batch: a rename with no field edits still travels as a
    /// `set_custom_behavior` carrying an empty config and the new name.
    static func batches(
        fields: [Zmk_Behaviors_ConfigField],
        id: UInt32,
        displayName: String?,
        requestLimit: Int
    ) -> [[Zmk_Behaviors_ConfigField]] {
        var batches: [[Zmk_Behaviors_ConfigField]] = []
        var current: [Zmk_Behaviors_ConfigField] = []

        for field in fields {
            let candidate = current + [field]
            if current.isEmpty
                || encodedSize(of: candidate, id: id, displayName: displayName) <= requestLimit
            {
                current = candidate
            } else {
                batches.append(current)
                current = [field]
            }
        }
        batches.append(current)
        return batches
    }

    /// The serialised size of the request that would carry `fields`.
    ///
    /// A single field too large for the limit on its own lands in a batch of one
    /// and is refused by the client's own policy with its typed error — which is
    /// the honest outcome: this type must not silently drop a field.
    private static func encodedSize(
        of fields: [Zmk_Behaviors_ConfigField],
        id: UInt32,
        displayName: String?
    ) -> Int {
        let request = Zmk_Studio_Request.with {
            // The largest id the client can allocate, so the measurement is an
            // upper bound for whatever id it picks.
            $0.requestID = .max
            $0.behaviors = .with {
                $0.setCustomBehavior = .with {
                    $0.id = id
                    $0.config = fields
                    if let displayName {
                        $0.displayName = displayName
                    }
                }
            }
        }
        return (try? request.serializedData().count) ?? Int.max
    }
}
