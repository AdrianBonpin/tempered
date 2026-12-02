/// Export and Import: the two calls ticket 21's right rail makes, and the only way the
/// app writes a document or reads one back.
///
/// ## The flow ticket 21 wires
///
/// ```swift
/// // Export — the save panel's bytes.
/// let archive = try await KeymapArchiveTransfer.export(using: client)
/// try archive.encoded().write(to: url)          // schema-versioned, diff-stable JSON
///
/// // Import — validate, then apply only if the whole document is legal.
/// let archive = try KeymapArchive(decoding: data)      // throws KeymapArchiveError
/// let prepared = try await KeymapArchiveTransfer.prepare(archive, using: client)
/// guard !prepared.isRefused else { show(prepared.issues); return }
/// let result = await KeymapArchiveTransfer.apply(prepared, using: client)
/// if case .applied(let outcome) = result, outcome.didChange {
///     session.documentStateDidChange()                 // every route re-reads
/// }
/// show(result.headline, result.outcome?.details ?? prepared.issues.map(\.summary))
/// ```
///
/// `prepare` is separate from `apply` on purpose: the panel should show what a document
/// would do — and refuse it whole — **before** a person commits to several hundred writes.
/// `importing(_:using:)` is the two steps in one call, for a caller that has nothing to ask.
///
/// ## Why each model does not do this itself
///
/// The document spans three routes (keymap, combos, behaviours) and the session, so it
/// cannot belong to any one of them; and the write it makes is not a route's edit but a
/// document's, applied in a deterministic order with a report. Nothing here duplicates a
/// route's validation: the combo rules are `ComboValidation`, the behaviour config rules are
/// the form's, and the batch split is `BehaviourConfigPlan`.
///
/// ## What it does to Unsaved Changes
///
/// Nothing — and that is the honest answer. Every write here is the editor's own write to
/// firmware RAM, so the keyboard raises its own **Unsaved Changes** announcement for each
/// subsystem an import touched, and `StudioClient` republishes it. Import invents no flag
/// and clears none: the indicator ticket 13 built already tells the truth about an imported
/// document, and Save / Discard Unsaved Changes mean for it exactly what they mean for any
/// other edit. What is *not* honest is the reverse — an import is not a save, and this type
/// never calls `save_changes`.
enum KeymapArchiveTransfer {
    /// The keyboard's editable state, as the document Export writes.
    ///
    /// Read through `KeymapArchiveDevice.read`, which is the same read Import validates
    /// against — so a document is, by construction, exactly the state the two halves agree
    /// on. A stock keyboard exports with empty `combos` and `custom_behaviours` arrays rather
    /// than failing: it has no such state to record, which is true and worth saying.
    ///
    /// Throws what a read throws — a locked keyboard answering `UNLOCK_REQUIRED`, a dead
    /// link, a timeout — because an export that silently produced a document of nothing is
    /// worse than one that says why it could not.
    static func export(using client: StudioClient) async throws -> KeymapArchive {
        KeymapArchive(device: try await KeymapArchiveDevice.read(using: client))
    }

    /// Reads the keyboard, validates the whole document against it, and works out what
    /// applying it would write — without writing anything.
    ///
    /// `prepared.isRefused` is the ticket's "refused whole, with the reason named": a
    /// document demanding surface this keyboard does not have (combos or runtime behaviours
    /// on a stock keyboard, a combo beyond the pool, a behaviour kind the pool does not hold,
    /// a layer id the keymap does not have, a different key count or layer name) produces
    /// issues and an empty plan, and `apply` will make no request at all.
    ///
    /// The device facts are read **once** and carried, so `apply` cannot act on a different
    /// picture of the keyboard than the one it was validated against.
    static func prepare(
        _ archive: KeymapArchive,
        using client: StudioClient
    ) async throws -> KeymapArchivePreparation {
        let device = try await KeymapArchiveDevice.read(using: client)
        let issues = KeymapArchiveValidator.issues(in: archive, against: device)
        return KeymapArchivePreparation(
            archive: archive,
            device: device,
            issues: issues,
            plan: issues.isEmpty ? KeymapArchivePlanner.plan(archive, against: device) : KeymapArchivePlan.empty
        )
    }

    /// Applies a prepared document, one write at a time, and reports every item.
    ///
    /// Never throws: a write fails into the outcome, because a thrown error from halfway
    /// through an import would be a caller's temptation to report "the import failed" when
    /// the keyboard is holding half a document. `KeymapArchiveOutcome.headline` and
    /// `.details` are the report; `.didChange` is whether the caller has anything to reload.
    static func apply(
        _ preparation: KeymapArchivePreparation,
        using client: StudioClient
    ) async -> KeymapArchiveOutcome {
        guard !preparation.isRefused else {
            // A refused preparation carries no plan, so this is an empty outcome; it is
            // reported rather than thrown so a caller cannot mistake it for a success.
            return KeymapArchiveOutcome(items: [], notes: preparation.issues.map(\.summary))
        }
        return await KeymapArchiveApplier.applying(preparation.plan, using: client)
    }

    /// Validate and apply in one call — for a caller with nothing to confirm.
    ///
    /// Returns `.refused` with the issues (and writes nothing) or `.applied` with the
    /// outcome (which may itself be whole or partial; see `KeymapArchiveOutcome`).
    static func importing(
        _ archive: KeymapArchive,
        using client: StudioClient
    ) async throws -> KeymapArchiveImportResult {
        let preparation = try await prepare(archive, using: client)
        guard !preparation.isRefused else {
            return .refused(preparation.issues)
        }
        return .applied(await apply(preparation, using: client))
    }
}

/// A document that has been checked against the connected keyboard: the facts it was
/// checked against, the refusal list, and the writes that would follow.
struct KeymapArchivePreparation: Equatable, Sendable {
    /// The document under consideration.
    let archive: KeymapArchive

    /// What the keyboard said about itself when the document was checked.
    let device: KeymapArchiveDevice

    /// Everything wrong with applying it. Empty means it may be applied.
    let issues: [KeymapArchiveIssue]

    /// The writes, in order — empty when the document is refused or already matched.
    let plan: KeymapArchivePlan

    /// Whether the document is refused, and applying it would write nothing.
    var isRefused: Bool { !issues.isEmpty }

    /// What importing would do, in one sentence — for the panel's confirmation.
    ///
    /// The two numbers a person needs before committing to several hundred writes: how many
    /// items would change, and how many the keyboard holds that the document does not
    /// describe (and which Import will therefore leave alone).
    var summary: String {
        guard !isRefused else {
            let first = issues.first.map(\.summary) ?? "the document cannot be applied."
            return """
            This document was not applied: \(issues.count) \
            \(issues.count == 1 ? "part of it does" : "parts of it do") not fit this keyboard. \
            \(first)
            """
        }
        if plan.isEmpty {
            return leftAloneClause(
                "This keyboard already matches the document, so importing it would write nothing."
            )
        }
        return leftAloneClause(
            """
            Importing would write \(plan.steps.count) \
            \(plan.steps.count == 1 ? "item" : "items") and leave \(plan.unchanged.count) \
            already matching.
            """
        )
    }

    /// A sentence with the left-alone clause appended when there is one.
    private func leftAloneClause(_ sentence: String) -> String {
        let left = plan.leftAlone.count
        guard left > 0 else { return sentence }
        return sentence
            + " It would also leave \(left) \(left == 1 ? "item" : "items") alone that the document does not describe."
    }
}

/// What Import did.
enum KeymapArchiveImportResult: Equatable, Sendable {
    /// Nothing was written: the document demands surface this keyboard does not have, or
    /// does not fit it. Refused whole, with every reason named.
    case refused([KeymapArchiveIssue])

    /// The document was applied. The outcome says what landed, what already matched, what
    /// was refused and what the pass never reached.
    case applied(KeymapArchiveOutcome)

    /// The refusal list, for a caller that shows one.
    var issues: [KeymapArchiveIssue] {
        if case .refused(let issues) = self { return issues }
        return []
    }

    /// The report, for a caller that shows one.
    var outcome: KeymapArchiveOutcome? {
        if case .applied(let outcome) = self { return outcome }
        return nil
    }

    /// The import in one sentence.
    var headline: String {
        switch self {
        case .refused(let issues):
            issues.first.map(\.summary).map { "Nothing was applied. \($0)" }
                ?? "Nothing was applied."
        case .applied(let outcome):
            outcome.headline
        }
    }
}

// MARK: - From the keyboard's own state

extension KeymapArchive {
    /// The document for a keyboard whose state has just been read.
    ///
    /// A straight transcription — the one direction that has nothing to decide, which is
    /// what makes Export trustworthy: the document is the keyboard's own answers, re-keyed.
    init(device: KeymapArchiveDevice) {
        self.init(
            device: Device(name: device.deviceName),
            physicalLayout: PhysicalLayout(name: device.layoutName),
            layers: device.layers.map { layer in
                Layer(id: layer.id, name: layer.name, bindings: layer.bindings)
            },
            combos: device.combos.slots.map(Combo.init),
            customBehaviours: device.claimedBehaviours
        )
    }
}

extension KeymapArchivePlan {
    /// The plan for a document that will not be applied: no writes, and the refusal is what
    /// the caller reports instead.
    static let empty = KeymapArchivePlan(steps: [], unchanged: [], leftAlone: [], notes: [])
}
