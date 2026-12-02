import Foundation
import Observation

/// One Physical Layout as the right rail lists it.
///
/// The `index` is the keyboard's own — it is what `keymap.set_active_physical_layout`
/// takes, and what a keymap's key positions are numbered against — so it is identity
/// here rather than the name, which two layouts could share.
struct PhysicalLayoutOption: Identifiable, Equatable, Sendable {
    /// The index the keyboard reported this layout at.
    let index: Int

    /// The layout's `display-name`, as the keyboard reports it.
    let name: String

    var id: Int { index }
}

/// What the rail's Physical Layout section can say.
///
/// Four states rather than one optional list, because "not read yet", "being read",
/// "the keyboard refused" and "here they are" are four different things to a person
/// looking at the rail, and a collapsed state would have to be wrong about one.
enum PhysicalLayoutRailState: Equatable, Sendable {
    /// Nothing has been asked yet: the session has no client, or its route has not
    /// appeared.
    case waiting

    /// `keymap.get_physical_layouts` is on the wire.
    case reading

    /// The keyboard answered: its layouts, in its own order, and which one is active.
    case ready(layouts: [PhysicalLayoutOption], activeIndex: Int)

    /// The read failed — a locked keyboard, a dead link, a timeout — in the user's
    /// terms.
    case failed(String)
}

/// What one document verb did, said the way the person who pressed it needs to read it.
///
/// A value, not a view: the rail renders it, and a test can assert it. The rule it
/// keeps is the spec's — a destructive or multi-hundred-write verb is reported by
/// **what actually happened**, so the headline of an import is `KeymapArchiveOutcome`'s
/// own sentence (or a named refusal) and never a cheerier summary written here.
struct DocumentRailReport: Equatable, Sendable {
    /// How the verb ended, for the rail's colour and icon.
    enum Verdict: Equatable, Sendable {
        /// The verb landed whole.
        case done

        /// Something landed and something did not: the keyboard holds part of the
        /// document.
        case inPart

        /// Nothing happened, and the report says why. A refusal, a read that failed, a
        /// locked keyboard.
        case refused
    }

    let verdict: Verdict

    /// One sentence — the outcome's own headline wherever there is one.
    let headline: String

    /// Everything the report has to name, one line each: every refusal with the item it
    /// is about, every outcome group the keyboard's own outcome spelled out.
    let lines: [String]
}

extension DocumentRailReport {
    /// **Export** landed: the file a person chose, and what is in it.
    static func exported(_ archive: KeymapArchive, filename: String) -> DocumentRailReport {
        DocumentRailReport(
            verdict: .done,
            headline: "Exported this keyboard's editable state to \(filename).",
            lines: [
                """
                \(noun(archive.layers.count, "layer")), \(noun(archive.combos.count, "combo slot")), \
                \(noun(archive.customBehaviours.count, "runtime behaviour")) — the whole of what \
                Tempered can write back.
                """,
                "Import reads this file back through the same validation the editor's own writes go through.",
            ]
        )
    }

    /// **Import** was refused whole, and every reason is named.
    ///
    /// Whole is the word that matters: `KeymapArchiveValidator` refuses a document
    /// before a single write, so there is no "it applied the parts it liked" to hedge
    /// about — and no line here claims otherwise.
    static func importRefused(_ issues: [KeymapArchiveIssue], filename: String) -> DocumentRailReport {
        DocumentRailReport(
            verdict: .refused,
            headline: """
            Nothing was applied: \(noun(issues.count, "part")) of \(filename) \
            \(issues.count == 1 ? "does" : "do") not fit this keyboard.
            """,
            lines: issues.map(\.summary)
        )
    }

    /// **Import** was applied — whole or in part, in the outcome's own words.
    ///
    /// The headline is `KeymapArchiveOutcome.headline` and the lines are its `details`,
    /// verbatim. That is deliberate and it is the ticket's rule: a partially applied
    /// document is the one outcome a caller must not be able to make sound cheerful.
    static func importOutcome(_ outcome: KeymapArchiveOutcome, filename: String) -> DocumentRailReport {
        DocumentRailReport(
            verdict: outcome.isWhole ? .done : .inPart,
            headline: outcome.headline,
            lines: outcome.details.isEmpty ? ["Nothing in \(filename) needed writing."] : outcome.details
        )
    }

    /// **Restore Stock Settings** landed.
    static func stockSettingsRestored(deviceName: String) -> DocumentRailReport {
        let name = deviceName.isEmpty ? "The keyboard" : deviceName
        return DocumentRailReport(
            verdict: .done,
            headline: "\(name) is back to its Stock Settings.",
            lines: [
                """
                Its editable state is the firmware's compiled-in configuration again: the devicetree \
                keymap, an empty combo pool, and the runtime-behaviour pool's own defaults.
                """,
                "If you wanted the keymap it had a moment ago, it is only in an Export you made of it.",
            ]
        )
    }

    /// A verb that could not start, or could not be read back, in the user's terms.
    static func failed(headline: String, detail: String) -> DocumentRailReport {
        DocumentRailReport(verdict: .refused, headline: headline, lines: [detail])
    }

    /// "1 layer", "0 combos" — the count with its noun, without the plural bug.
    private static func noun(_ count: Int, _ singular: String) -> String {
        "\(count) \(count == 1 ? singular : singular + "s")"
    }
}

/// **Restore Stock Settings**' copy — the rail's destructive verb, and the one place it
/// is spelled out.
///
/// The glossary's flagged ambiguity is why this lives in one place with a test on it:
/// three verbs in this app can look like "throw my edits away" and only one of them
/// restores Stock Settings. Reset is `core.reset_settings`. **Discard Unsaved Changes**
/// is `discard_changes` per subsystem, reloading what NVS already holds. **Import** is a
/// document applied over the keyboard. None of them may be described in a way that would
/// fit another.
///
/// The confirmation's rule (spec: "Reset offers Export first") is not just that its text
/// mentions Export: the sheet offers the Export itself as its first button, before the
/// destructive one. The document below says the rest — what is gone, and that neither of
/// the other two verbs would do this.
enum StockSettingsReset {
    /// The confirmation's own title.
    static let title = "Restore Stock Settings?"

    /// The destructive button. Named for what it does, never "Reset" alone: a button
    /// that says only "reset" could be read as discarding the edits the bar above is
    /// warning about.
    static let confirmLabel = "Restore Stock Settings"

    /// The button that exports first, in the sheet, first.
    static let exportFirstLabel = "Export First…"

    /// What the confirmation says: Export first, what Stock Settings are, and the two
    /// verbs this is not.
    ///
    /// - Parameter deviceName: the keyboard on screen, so the sentence names the thing
    ///   that would change rather than "your keyboard".
    static func detail(deviceName: String) -> String {
        let name = deviceName.isEmpty ? "This keyboard" : deviceName
        return """
        Export first if you want this keymap back: the keyboard's current state is not on disk unless \
        you have exported it, and restoring Stock Settings cannot be undone.

        \(name) goes back to the firmware's compiled-in configuration — the devicetree keymap, an empty \
        combo pool, and the runtime-behaviour pool's own defaults. Saved or unsaved, every edit to the \
        keymap, the combos and the runtime behaviours in its RAM is replaced.

        This is not Discard Unsaved Changes, which reloads the settings the keyboard has stored in NVS \
        and leaves everything else alone — and it is not Import, which applies a document. Only this \
        button restores Stock Settings, and it writes to the keyboard's NVS.
        """
    }
}

/// The right rail's view model: the keyboard's Physical Layouts, and the three document
/// verbs the spec puts beside them.
///
/// ## What it does and does not own
///
/// - **The Physical Layout selector** reads `keymap.get_physical_layouts` and switches
///   the active layout **through the keyboard's own operation**
///   (`keymap.set_active_physical_layout`), never by drawing a layout the keyboard did
///   not choose: a layout is firmware data, and the key positions a keymap is numbered
///   by are the keyboard's to decide.
/// - **Export and Import** are `KeymapArchiveTransfer`'s calls with a native panel in
///   front of them. Nothing about the document — its shape, its validation, its
///   application — is decided here, which is why the report can quote the archive types'
///   own sentences.
/// - **Reset** is `core.resetSettings` and nothing else. It is not Discard (the session's
///   `discard_changes` per subsystem) and not Import; `StockSettingsReset.detail` is
///   where that distinction is written down.
///
/// ## Why the reload is the caller's
///
/// Every verb that changed the keyboard returns `true`, and the caller publishes
/// `EditorSession.documentStateDidChange()` — the session's one fact for "the document on
/// screen is not the keyboard's current state". Keeping it out of this model is what lets
/// the model be driven by a scripted client in a test, and it keeps the reload seam in
/// exactly one place (the session) rather than in every model that writes.
///
/// ## Nothing here blocks
///
/// Every call is `await`ed on the client's actor, off the main thread; `isExporting`,
/// `isImporting`, `isResetting` and `isSwitchingLayout` are published so a verb in
/// flight is visible rather than assumed (spec: "the UI never blocks on RPC I/O").
@MainActor
@Observable
final class DocumentRailModel {
    /// What the Physical Layout section shows.
    private(set) var layouts: PhysicalLayoutRailState = .waiting

    /// The last document verb's report, or `nil` when nothing has been reported since
    /// the rail last showed one. Cleared by the next verb, so a stale success can never
    /// stand over a fresh failure.
    private(set) var report: DocumentRailReport?

    // One flag per verb rather than a single `isBusy`: the rail's copy says *which*
    // operation is on the wire, and a person watching a several-hundred-write import
    // needs to know it is the import.
    private(set) var isExporting = false
    private(set) var isImporting = false
    private(set) var isResetting = false
    private(set) var isSwitchingLayout = false

    /// The native panels, injected so the flow is testable.
    private let files: any KeymapArchiveFileIO

    init(files: any KeymapArchiveFileIO = ArchiveFilePanels()) {
        self.files = files
    }

    /// Whether a document verb is running. The rail disables its verbs while one is, so
    /// the keyboard is never sent two document operations at once.
    var isBusy: Bool { isExporting || isImporting || isResetting || isSwitchingLayout }

    // MARK: - Physical Layouts

    /// Reads the keyboard's Physical Layouts, the ones the selector lists.
    ///
    /// `keymap.get_physical_layouts` is a **secured** handler on real firmware, so a
    /// locked keyboard answers `UNLOCK_REQUIRED`; that refusal is shown as the section's
    /// failure rather than as an empty list, and the route's `.task(id:)` re-runs it when
    /// the keyboard unlocks.
    func readLayouts(using client: StudioClient) async {
        guard !isSwitchingLayout else { return }
        layouts = .reading
        do {
            let reported = try await client.getPhysicalLayouts()
            let options = reported.layouts.enumerated().map { index, layout in
                PhysicalLayoutOption(index: index, name: layout.name)
            }
            let active = Int(reported.activeLayoutIndex)
            layouts = .ready(
                layouts: options,
                activeIndex: options.indices.contains(active) ? active : 0
            )
        } catch {
            layouts = .failed(Self.describe(error, whileDoing: "report its Physical Layouts"))
        }
    }

    /// Switches the keyboard's active Physical Layout through its own operation.
    ///
    /// - Returns: whether the keyboard changed, so the caller re-reads every document
    ///   (the canvas is drawn against the layout the keyboard just chose).
    @discardableResult
    func selectLayout(_ index: Int, using client: StudioClient) async -> Bool {
        guard !isBusy else { return false }
        report = nil
        isSwitchingLayout = true
        defer { isSwitchingLayout = false }

        do {
            let result = try await client.setActivePhysicalLayout(index: UInt32(max(0, index)))
            switch result.result {
            case .ok?:
                return true
            case .err(let code)?:
                report = .failed(
                    headline: "The keyboard did not switch to that Physical Layout.",
                    detail: Self.describe(layoutError: code)
                )
                return false
            case nil:
                report = .failed(
                    headline: "The keyboard answered the switch with nothing.",
                    detail: "It returned neither a keymap nor a reason, so Tempered cannot say the layout changed."
                )
                return false
            }
        } catch {
            report = .failed(
                headline: "The keyboard did not switch to that Physical Layout.",
                detail: Self.describe(error, whileDoing: "switch its Physical Layout")
            )
            return false
        }
    }

    // MARK: - Export

    /// **Export**: read the whole editable state, then write it where the person says.
    ///
    /// The read happens **before** the panel is shown, so a locked keyboard that refuses
    /// `get_keymap` reports why instead of asking for a file name and then failing.
    /// Returns whether the document was written — a cancelled panel did nothing and
    /// changed nothing.
    @discardableResult
    func export(using client: StudioClient, deviceName: String) async -> Bool {
        guard !isBusy else { return false }
        report = nil
        isExporting = true
        defer { isExporting = false }

        let archive: KeymapArchive
        let data: Data
        do {
            archive = try await KeymapArchiveTransfer.export(using: client)
            data = try archive.encoded()
        } catch let error as KeymapArchiveError {
            report = .failed(headline: "Nothing was exported.", detail: error.message)
            return false
        } catch {
            report = .failed(
                headline: "Nothing was exported.",
                detail: Self.describe(error, whileDoing: "read the keyboard so it could be exported")
            )
            return false
        }

        let suggested = KeymapArchiveFilenames.suggested(
            deviceName: deviceName,
            fileExtension: KeymapArchive.fileExtension
        )
        switch await files.write(
            data,
            suggestedFilename: suggested,
            fileExtension: KeymapArchive.fileExtension
        ) {
        case .file(let filename, _):
            report = .exported(archive, filename: filename)
            return true
        case .cancelled:
            return false
        case .failed(let message):
            report = .failed(headline: "The document was not exported.", detail: message)
            return false
        }
    }

    // MARK: - Import

    /// **Import**: read a document, validate it whole, apply it if it is legal, and
    /// report exactly what happened.
    ///
    /// The two steps are `KeymapArchiveTransfer`'s and stay separate here for one
    /// reason: a refusal must cost no frame, so a document that does not fit this
    /// keyboard is refused **before** `apply` is called rather than half-applied.
    ///
    /// Nothing calls `save_changes`: an import writes the keyboard's RAM, so the
    /// keyboard raises its own **Unsaved Changes** announcement for each subsystem the
    /// document touched, and Save / Discard Unsaved Changes then mean exactly what they
    /// mean for any other edit.
    ///
    /// - Returns: whether the keyboard changed, so the caller re-reads every document.
    @discardableResult
    func importDocument(using client: StudioClient) async -> Bool {
        guard !isBusy else { return false }
        report = nil
        isImporting = true
        defer { isImporting = false }

        let chosen = await files.read(fileExtension: KeymapArchive.fileExtension)
        let filename: String
        let data: Data
        switch chosen {
        case .file(let name, let contents):
            filename = name
            data = contents
        case .cancelled:
            return false
        case .failed(let message):
            report = .failed(headline: "No document was read.", detail: message)
            return false
        }

        let archive: KeymapArchive
        do {
            archive = try KeymapArchive(decoding: data)
        } catch let error as KeymapArchiveError {
            report = .failed(headline: "Nothing was applied.", detail: error.message)
            return false
        } catch {
            report = .failed(
                headline: "Nothing was applied.",
                detail: "\(filename) could not be read as a Tempered keymap document."
            )
            return false
        }

        do {
            let preparation = try await KeymapArchiveTransfer.prepare(archive, using: client)
            guard !preparation.isRefused else {
                // Every issue, against the item it is about: the whole refusal is the
                // report, and no write happened.
                report = .importRefused(preparation.issues, filename: filename)
                return false
            }
            let outcome = await KeymapArchiveTransfer.apply(preparation, using: client)
            report = .importOutcome(outcome, filename: filename)
            return outcome.didChange
        } catch {
            report = .failed(
                headline: "Nothing was applied.",
                detail: Self.describe(error, whileDoing: "check \(filename) against this keyboard")
            )
            return false
        }
    }

    // MARK: - Restore Stock Settings

    /// **Reset** in the spec's one and only sense: `core.reset_settings`, restoring the
    /// firmware's compiled-in configuration.
    ///
    /// The strong confirmation is the rail's (`StockSettingsReset`); this is what runs
    /// once the person has said yes. It is **not** Discard Unsaved Changes (which the
    /// session owns, `discard_changes` per subsystem) and **not** Import — the glossary
    /// calls that ambiguity out, and both controls keep their own words and their own
    /// effect.
    ///
    /// - Returns: whether the keyboard changed, so the caller re-reads every document.
    ///   A reset replaced the keymap, the combo pool and the behaviour pool, so this is
    ///   `true` whenever the keyboard accepted the request.
    @discardableResult
    func restoreStockSettings(using client: StudioClient, deviceName: String) async -> Bool {
        guard !isBusy else { return false }
        report = nil
        isResetting = true
        defer { isResetting = false }

        do {
            try await client.restoreStockSettings()
            report = .stockSettingsRestored(deviceName: deviceName)
            return true
        } catch {
            report = .failed(
                headline: "Stock Settings were not restored.",
                detail: Self.describe(error, whileDoing: "restore its Stock Settings")
            )
            return false
        }
    }

    /// Clears the report — the rail's own Dismiss, so a failure the person has read does
    /// not stand over the next verb.
    func dismissReport() {
        report = nil
    }

    // MARK: - Failure copy

    /// A refusal from `keymap.set_active_physical_layout`, in the user's terms.
    ///
    /// The code stays the source of truth; this only chooses the sentence.
    private static func describe(
        layoutError code: Zmk_Keymap_SetActivePhysicalLayoutErrorCode
    ) -> String {
        switch code {
        case .setActivePhysicalLayoutErrOk:
            "The keyboard answered OK, which is not a refusal — if you are reading this, Tempered misread the reply."
        case .setActivePhysicalLayoutErrGeneric:
            "The keyboard could not switch layouts."
        case .setActivePhysicalLayoutErrInvalidLayoutIndex:
            "This keyboard has no Physical Layout at that index, so it kept the one it had."
        case .UNRECOGNIZED(let value):
            "The keyboard answered with a result Tempered does not recognise (\(value))."
        }
    }

    /// A typed failure, in the user's terms. `action` completes "…while Tempered tried to
    /// ___", so one function covers every verb.
    private static func describe(_ error: any Error, whileDoing action: String) -> String {
        guard let error = error as? StudioError else {
            return "Tempered could not \(action). Try again."
        }
        return switch error {
        case .unlockRequired:
            "The keyboard is locked, and a locked keyboard refuses this: unlock it, then try again."
        case .rpcNotFound:
            "This keyboard does not implement the operation Tempered used to \(action)."
        case .timedOut:
            "The keyboard stopped answering before Tempered could \(action)."
        case .transportClosed:
            "The link to the keyboard closed before Tempered could \(action)."
        case .requestTooLarge:
            "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read the request. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why, so Tempered could not \(action)."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect, so it could not \(action)."
        }
    }
}
