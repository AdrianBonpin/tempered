import Foundation

/// What applying a document actually did — item by item, in the user's words.
///
/// ## Why this is a list and not a boolean
///
/// This protocol has **no transaction**. A keymap document is applied as hundreds of
/// independent requests, and a behaviour's config is written as several more (the
/// client's frame budget is 128 bytes, and a hold-tap's seven fields do not fit in
/// one). So "apply the whole document, or none of it" is not something a client can
/// make true: a refusal halfway through leaves the keyboard holding the writes that
/// already landed.
///
/// The satisfiable reading — and the one ticket 16's merge ruling settled — is:
///
/// > **never silently partial, never claim nothing was applied.**
///
/// That is what this type is for. Every item the document talks about ends up with one
/// status: `applied`, `unchanged`, `failed` (with the keyboard's own reason), or
/// `notAttempted` (the pass stopped first). `headline` says it in one sentence and
/// `details` spells out which items landed and which did not, so no caller can present
/// a half-applied import as a clean refusal — and no user can be told the keyboard is
/// in a state it is not in.
///
/// ## The two things that were already validated
///
/// A refused document never reaches here: `KeymapArchiveValidator` either licenses the
/// whole document or refuses it whole, and a refusal costs no frame. So everything in
/// this outcome is about the *writes* — the keyboard refusing one binding's parameters,
/// a slot that filled up between the read and the write, a link that died.
struct KeymapArchiveOutcome: Equatable, Sendable {
    /// What became of one item.
    enum Status: Equatable, Sendable {
        /// Written by this import.
        case applied

        /// The keyboard already held exactly this, so nothing was written.
        case unchanged

        /// The keyboard (or the link) refused it. The reason is in `detail`.
        case failed

        /// The pass stopped at an earlier failure before reaching this item, so this
        /// item is exactly as it was.
        case notAttempted

        /// The keyboard holds it and the document does not describe it. Import never
        /// removes anything, so it stays.
        case leftAlone
    }

    /// One item and its fate.
    struct Item: Equatable, Sendable, Identifiable {
        /// The item in the user's words — "layer 2 (NAV), key 5", "combo slot 3".
        let label: String

        let status: Status

        /// The reason, for a failure — the keyboard's own code beside the sentence when
        /// it named one. Empty for the other statuses.
        let detail: String?

        var id: String { label }
    }

    /// Every item, in the order the plan reached them.
    let items: [Item]

    /// Context a person needs that is not about one item: a different device name, a
    /// config field the keyboard's form will not let a client write.
    let notes: [String]

    // MARK: - Reading the outcome

    var applied: [Item] { items.filter { $0.status == .applied } }
    var unchanged: [Item] { items.filter { $0.status == .unchanged } }
    var failed: [Item] { items.filter { $0.status == .failed } }
    var notAttempted: [Item] { items.filter { $0.status == .notAttempted } }
    var leftAlone: [Item] { items.filter { $0.status == .leftAlone } }

    /// Whether every item the document describes either matched or was written.
    ///
    /// The whole document, not the whole keyboard: items the document does not describe
    /// are `leftAlone` by design and are not a failure.
    var isWhole: Bool { failed.isEmpty }

    /// How many items this import changed.
    var changedCount: Int { applied.count }

    /// Whether there is anything to re-read. A caller reloads the editor's documents when
    /// this is `true` and does not when it is `false`; see
    /// `EditorSession.documentStateDidChange()`.
    var didChange: Bool { changedCount > 0 }

    /// The import in one sentence — the sentence a banner shows.
    ///
    /// It never says "nothing was applied" unless nothing was, and it never says "applied"
    /// when something was refused.
    var headline: String {
        guard isWhole else {
            let refused = failed.first
            let notAttempted = notAttempted.count
            return """
            The document was applied in part. \(changedCount) \
            \(changedCount == 1 ? "item was" : "items were") written, then \
            \(refused?.label ?? "an item") was refused\(notAttempted > 0 ? ", and \(notAttempted) \(notAttempted == 1 ? "item was" : "items were") not attempted" : ""). \
            The keyboard holds the writes that landed.
            """
        }
        if changedCount == 0 {
            let left = leftAlone.count
            return """
            The keyboard already matched the document: nothing needed writing\(left > 0 ? ", and \(left) \(left == 1 ? "item" : "items") the document does not describe \(left == 1 ? "was" : "were") left alone" : "").
            """
        }
        return """
        The document was applied: \(changedCount) \(changedCount == 1 ? "item" : "items") \
        written, \(unchanged.count) already matched\(leftAlone.isEmpty ? "" : ", \(leftAlone.count) left alone").
        """
    }

    /// The outcome spelled out, one line per group — what a result sheet lists.
    ///
    /// Every applied item is named, every refused item is named with its reason, and the
    /// items the pass never reached are counted rather than claimed to be untouched by
    /// accident.
    var details: [String] {
        var lines: [String] = []

        if !applied.isEmpty {
            lines.append(
                "Written: \(applied.map(\.label).joined(separator: "; "))."
            )
        }
        if let refused = failed.first {
            lines.append(
                "Refused: \(refused.label) — \(refused.detail ?? "the keyboard refused it without saying why.")"
            )
        }
        if !notAttempted.isEmpty {
            lines.append(
                """
                Not attempted (\(notAttempted.count)): the import stopped at the refusal, \
                so these items were not written: \(notAttempted.map(\.label).joined(separator: "; ")).
                """
            )
        }
        if !leftAlone.isEmpty {
            lines.append(
                """
                Left alone: \(leftAlone.map(\.label).joined(separator: "; ")) — the keyboard \
                holds these, the document does not describe them, and Import never removes.
                """
            )
        }
        lines.append(contentsOf: notes)
        return lines
    }
}
