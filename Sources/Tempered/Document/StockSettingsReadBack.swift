import Foundation

/// What the keyboard says about itself **after** a Restore Stock Settings — the evidence
/// the rail's verdict is derived from.
///
/// ## Why the acknowledgement is not the verdict
///
/// `core.reset_settings` has no response message: its acknowledgement is
/// `zmk.meta.no_response`, which says the firmware's handler ran and nothing else — not
/// what the keyboard now holds. And an acknowledgement is exactly what a slow keyboard can
/// fail to produce inside any timeout, which is how a reset that succeeded was reported as
/// a failure (v2 spec, Problem Statement). So the reset's verdict is read from the keyboard
/// afterwards: the keymap, the Physical Layouts, the combo pool and the
/// runtime-behaviour pool are re-read, and each editable subsystem is asked whether it
/// still reports **Unsaved Changes**.
///
/// This type is a **value**, so the verdict is a pure function of it
/// (`verdict(ack:)`) and a test can build the evidence by hand. `read(using:)` is the one
/// place that touches the protocol.
///
/// ## What the read-back can and cannot prove
///
/// The protocol has no "what are your Stock Settings?" question, so the read-back cannot
/// compare the keyboard's keymap with the firmware's compiled-in one. What it can prove is
/// the reset's own contract: every editable document answers, and none of them is left
/// reporting Unsaved Changes — because a completed reset writes the Stock Settings to NVS.
/// The opposite evidence is a refusal: a document that still reports unsaved changes after
/// the keyboard said it restored them means the keyboard is not holding Stock Settings.
///
/// The honest limit is stated rather than hidden: a keyboard that acknowledges a reset and
/// quietly does nothing while it has nothing unsaved is indistinguishable from one that
/// reset. No client can tell those apart, and this one does not claim to (spec seam 5:
/// *misses real firmware timing, confirmed on hardware*).
struct StockSettingsReadBack: Equatable, Sendable {
    /// One document the read-back asked about.
    struct Document: Equatable, Sendable {
        /// What the document's read answered.
        enum Answer: Equatable, Sendable {
            /// The keyboard answered, and this is what it says, as one clause:
            /// "7 layers of 36 keys".
            case reported(String)

            /// `RPC_NOT_FOUND`: this firmware does not implement the document at all — a
            /// stock keyboard's combos, for one. Not a failure: there is nothing there for a
            /// reset to restore.
            case notImplemented(String)

            /// The read did not answer: a refusal, a timeout, a dead link.
            case failed(StudioError)
        }

        /// Which document this is.
        enum Kind: Equatable, Sendable {
            case keymap
            case physicalLayouts
            case combos
            case behaviours

            /// The document as a sentence's subject: "The keymap", "The Physical Layouts"…
            var subject: String {
                switch self {
                case .keymap: "The keymap"
                case .physicalLayouts: "The Physical Layouts"
                case .combos: "The combo pool"
                case .behaviours: "The runtime-behaviour pool"
                }
            }

            /// The document mid-sentence: "the keymap", "the combo pool"…
            var noun: String {
                switch self {
                case .keymap: "the keymap"
                case .physicalLayouts: "the Physical Layouts"
                case .combos: "the combo pool"
                case .behaviours: "the runtime-behaviour pool"
                }
            }
        }

        let kind: Kind
        let answer: Answer

        /// Whether the keyboard says this document still holds **Unsaved Changes**.
        ///
        /// Always `false` for a document that did not answer, and `false` for a document
        /// whose subsystem reports no such flag (the Physical Layouts have none).
        let reportsUnsavedChanges: Bool

        /// What the keyboard answered, one clause — empty when it did not answer.
        var summary: String {
            switch answer {
            case .reported(let summary), .notImplemented(let summary): summary
            case .failed: ""
            }
        }

        /// Whether the document did not answer.
        var hasFailure: Bool {
            if case .failed = answer { return true }
            return false
        }

        /// The read's typed failure, when it had one.
        var failure: StudioError? {
            if case .failed(let error) = answer { return error }
            return nil
        }

        /// The document as one line of a report: what it now says, or why it could not be
        /// read — always naming the document, so a reader can see what was re-read.
        var line: String {
            switch answer {
            case .reported(let summary):
                reportsUnsavedChanges
                    ? "\(kind.subject) was re-read — \(summary), and it still reports unsaved changes."
                    : "\(kind.subject) was re-read — \(summary), and nothing is unsaved."
            case .notImplemented(let note):
                "\(kind.subject) was re-read — \(note), so there is nothing there for a reset to restore."
            case .failed(let error):
                "\(kind.subject) could not be re-read. \(error.userFacing(.action("read it back")))"
            }
        }
    }

    /// Every document's evidence, in the order it was read: the keymap first, then the
    /// documents that depend on it.
    let documents: [Document]

    /// The documents that answered and still report **Unsaved Changes** — the read-back's
    /// contradiction of a reset it otherwise acknowledged.
    var contradictions: [Document] {
        documents.filter { $0.reportsUnsavedChanges }
    }

    /// The documents that did not answer.
    var failures: [Document] {
        documents.filter(\.hasFailure)
    }

    /// One line per document, for the report: what was re-read and what it said.
    var lines: [String] { documents.map(\.line) }
}

// MARK: - Reading the keyboard back

extension StockSettingsReadBack {
    /// Reads every document back — after the reset's acknowledgement, or its absence.
    ///
    /// Never throws: a document that refuses or times out is evidence like any other, and
    /// the verdict is what says whether the read-back settled the question. Stopping at the
    /// first failure would throw away the documents that did answer.
    ///
    /// The reads are the rail's own documents, not a new notion of state: `keymap.get_keymap`
    /// and `keymap.get_physical_layouts` are what the canvas loads, `combos.get_combos` is
    /// what the Combos route holds, `behaviors.get_custom_behaviors` is what the Behaviours
    /// route holds, and each subsystem's `check_unsaved_changes` is the keyboard's own word
    /// on whether its RAM is ahead of its NVS.
    static func read(using client: StudioClient) async -> StockSettingsReadBack {
        StockSettingsReadBack(documents: [
            await keymap(using: client),
            await physicalLayouts(using: client),
            await combos(using: client),
            await behaviours(using: client),
        ])
    }

    private static func keymap(using client: StudioClient) async -> Document {
        do {
            let keymap = try await client.getKeymap()
            let keys = keymap.layers.first?.bindings.count ?? 0
            let unsaved = try await client.hasUnsavedChanges(.keymap)
            return Document(
                kind: .keymap,
                answer: .reported("\(count(keymap.layers.count, "layer")) of \(count(keys, "key"))"),
                reportsUnsavedChanges: unsaved
            )
        } catch {
            return Document(kind: .keymap, answer: .failed(typed(error)), reportsUnsavedChanges: false)
        }
    }

    private static func physicalLayouts(using client: StudioClient) async -> Document {
        do {
            let layouts = try await client.getPhysicalLayouts()
            return Document(
                kind: .physicalLayouts,
                answer: .reported(
                    """
                    \(count(layouts.layouts.count, "layout")) reported, \
                    index \(layouts.activeLayoutIndex) active
                    """
                ),
                reportsUnsavedChanges: false
            )
        } catch {
            return Document(
                kind: .physicalLayouts,
                answer: .failed(typed(error)),
                reportsUnsavedChanges: false
            )
        }
    }

    private static func combos(using client: StudioClient) async -> Document {
        do {
            let pool = try await client.getCombos()
            let unsaved = try await client.hasUnsavedChanges(.combos)
            return Document(
                kind: .combos,
                answer: .reported(
                    "\(count(pool.combos.count, "combo")) of a \(pool.maxCombos)-slot pool"
                ),
                reportsUnsavedChanges: unsaved
            )
        } catch StudioError.rpcNotFound {
            // A stock keyboard has no combos subsystem. "Does not do that" is not "failed".
            return Document(
                kind: .combos,
                answer: .notImplemented("this keyboard has no combos"),
                reportsUnsavedChanges: false
            )
        } catch {
            return Document(kind: .combos, answer: .failed(typed(error)), reportsUnsavedChanges: false)
        }
    }

    private static func behaviours(using client: StudioClient) async -> Document {
        do {
            let pool = try await client.getCustomBehaviors()
            let unsaved = try await client.hasUnsavedChanges(.behaviors)
            return Document(
                kind: .behaviours,
                answer: .reported(
                    "\(count(pool.behaviors.count, "slot")) claimed of a \(pool.max)-slot pool"
                ),
                reportsUnsavedChanges: unsaved
            )
        } catch StudioError.rpcNotFound {
            return Document(
                kind: .behaviours,
                answer: .notImplemented("this keyboard has no runtime-behaviour pool"),
                reportsUnsavedChanges: false
            )
        } catch {
            return Document(
                kind: .behaviours,
                answer: .failed(typed(error)),
                reportsUnsavedChanges: false
            )
        }
    }

    /// The typed failure. `StudioClient` throws only `StudioError`, so anything else is a bug
    /// in Tempered and is reported as an unexpected answer rather than attributed to the
    /// keyboard.
    private static func typed(_ error: any Error) -> StudioError {
        (error as? StudioError) ?? .unexpectedResponse
    }

    /// "1 layer", "7 layers" — the count with its noun, without the plural bug.
    private static func count(_ count: Int, _ singular: String) -> String {
        "\(count) \(count == 1 ? singular : singular + "s")"
    }
}

// MARK: - The verdict

/// What `core.reset_settings` itself produced — the acknowledgement, or the reason there is
/// none. It is one input to the verdict, never the verdict.
enum StockSettingsResetAck: Equatable, Sendable {
    /// `zmk.meta.no_response`: the keyboard executed the request.
    case acknowledged

    /// The keyboard answered and refused. (`UNLOCK_REQUIRED`, `RPC_NOT_FOUND`, `GENERIC`…)
    case refused(StudioError)

    /// Nothing came back: the request timed out, or the link died under it. The reset may
    /// still have happened — which is exactly why the read-back decides.
    case noAnswer(StudioError)

    /// - Parameter failure: what the reset request threw, `nil` when it returned.
    init(failure error: StudioError?) {
        guard let error else {
            self = .acknowledged
            return
        }
        switch error {
        case .timedOut, .transportClosed:
            self = .noAnswer(error)
        default:
            self = .refused(error)
        }
    }

    /// Whether the keyboard confirmed it executed the reset.
    var isAcknowledged: Bool { self == .acknowledged }
}

/// How a Restore Stock Settings ended, before the rail renders it — the verdict the
/// read-back settles.
///
/// The words live here rather than in the report for one reason: the refusal's sentence
/// depends on **which** failure it was, and this is the one place that knows both the
/// acknowledgement and the read-back. `DocumentRailReport.stockSettings` renders them.
enum StockSettingsResetVerdict: Equatable, Sendable {
    /// The reset landed: the keyboard's documents read back, and nothing is unsaved.
    case restored

    /// The reset did not land, and the two sentences say what the evidence was.
    case notRestored(headline: String, detail: String)

    /// The read-back could not settle the question, so neither success nor failure is
    /// claimed: the report says what is unknown rather than picking a side.
    ///
    /// Two ways in, because they are two different things to say and only the rail knows the
    /// keyboard's name to say them with:
    ///
    /// - `.acceptedUnread` — the keyboard acknowledged the reset and the read-back then
    ///   failed. The reset stands as the keyboard acknowledged it; what it holds now is
    ///   unverified.
    /// - `.unsettled` — the keyboard never acknowledged the reset **and** the read-back failed
    ///   too, so there is no evidence either way. This used to be reported as `.notRestored`
    ///   with the headline "Stock Settings were not restored.", which called an unproven
    ///   reset a failure — exactly what the spec's user story 44 forbids ("a reset that
    ///   happened is never called a failure"). A reply that never arrived is not a failure,
    ///   and a failed read-back is not evidence that nothing happened.
    ///
    /// Both render as the rail's `.unverified`, and neither ever carries the not-restored
    /// headline.
    case acceptedUnread(detail: String)
    case unsettled(detail: String)

    /// The one headline the rail's report shows for every not-restored verdict, so the
    /// header and the sentence never disagree.
    static let notRestoredHeadline = "Stock Settings were not restored."

    /// Whether the reset's effect is unknown rather than settled either way — the rail's
    /// `.unverified`, and the one place the two ways in meet.
    var isUnverified: Bool {
        switch self {
        case .acceptedUnread, .unsettled: true
        case .restored, .notRestored: false
        }
    }

    /// Whether the keyboard's state may have moved, so the caller re-reads every route's
    /// document.
    var didChangeKeyboard: Bool {
        switch self {
        case .restored, .acceptedUnread, .unsettled: true
        case .notRestored: false
        }
    }

    /// The verdict for a reset the keyboard **refused** — the refusal's own words, and no
    /// read-back, because nothing changed and there is nothing to read.
    static func refused(_ error: StudioError) -> StockSettingsResetVerdict {
        .notRestored(
            headline: notRestoredHeadline,
            detail: error.userFacing(.action("restore its Stock Settings"))
        )
    }
}

extension StockSettingsReadBack {
    /// The verdict, from the acknowledgement (or its absence) **and** what the keyboard says
    /// afterwards.
    ///
    /// The order of the three questions is the order of their strength:
    ///
    /// 1. **Did the keyboard refuse?** Then nothing ran, nothing is read back, and the
    ///    refusal's own words are the report.
    /// 2. **Does the read-back contradict the reset?** A completed reset writes the Stock
    ///    Settings to NVS, so a document that still reports Unsaved Changes is evidence the
    ///    keyboard does not hold Stock Settings — the false success the ack alone allowed.
    /// 3. **Did every document answer?** If a document could not be read back, the ack alone
    ///    must not become a success — and its absence must not become a failure: with an
    ///    acknowledgement the report is unverified, and without one it is unverified too,
    ///    because no evidence of either outcome exists. Neither is a `notRestored` verdict,
    ///    whose headline would call an unproven reset a failure.
    ///
    /// Only a clean read-back becomes `.restored`, which is the ticket's rule: a reset that
    /// happened is never called a failure, and a reset that did not happen is never called a
    /// success.
    func verdict(ack: StockSettingsResetAck) -> StockSettingsResetVerdict {
        if case .refused(let error) = ack {
            return .refused(error)
        }

        if let contradiction = contradictions.first {
            return .notRestored(
                headline: StockSettingsResetVerdict.notRestoredHeadline,
                detail: contradictionDetail(contradiction, ack: ack)
            )
        }

        if let failure = failures.first {
            let error = failure.failure ?? .unexpectedResponse
            switch ack {
            case .acknowledged:
                return .acceptedUnread(detail: unreadDetail(failure, error: error))
            case .noAnswer:
                return .unsettled(detail: unsettledDetail(failure, error: error))
            case .refused:
                // Unreachable: a refusal returned above, before anything was read back.
                return .refused(error)
            }
        }

        return .restored
    }

    /// The read-back disagreed with the reset: a document still reports Unsaved Changes.
    private func contradictionDetail(
        _ document: Document,
        ack: StockSettingsResetAck
    ) -> String {
        let opening = ack.isAcknowledged
            ? "The keyboard accepted Restore Stock Settings, but"
            : "The keyboard never acknowledged Restore Stock Settings, and"
        return """
        \(opening) \(document.kind.noun) still reports unsaved changes. A reset writes the \
        Stock Settings to the keyboard's NVS, so nothing may be left unsaved — the keyboard \
        does not hold them.
        """
    }

    /// The reset was acknowledged and the read-back could not finish.
    private func unreadDetail(_ document: Document, error: StudioError) -> String {
        """
        The keyboard accepted Restore Stock Settings, but the read-back did not finish: \
        \(error.userFacing(.action("read \(document.kind.noun) back"))). The reset stands as \
        the keyboard acknowledged it; reconnect and read the keyboard to see what it holds now.
        """
    }

    /// No acknowledgement and no read-back: there is no evidence either way, and the report
    /// says so rather than claiming the reset failed or succeeded.
    ///
    /// The *reason* the verdict is unverified is spelled out, not just the outcome: a reply
    /// that never arrived says nothing about the reset (`no_response` is what a slow keyboard
    /// fails to produce inside any timeout), and a read-back that also failed means nothing
    /// confirmed it. "No evidence" is the honest sentence; "not restored" is not.
    private func unsettledDetail(_ document: Document, error: StudioError) -> String {
        """
        The keyboard never acknowledged Restore Stock Settings, and the read-back could not \
        settle it either: \(error.userFacing(.action("read \(document.kind.noun) back"))). There \
        is no evidence the reset happened, and none that it did not — reconnect and read the \
        keyboard to see what it holds now.
        """
    }
}
