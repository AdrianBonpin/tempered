import Foundation
import Observation

/// **Applying a Profile**: the ticket's whole path, in the order the spec fixes it.
///
/// ```
/// load (the store did it) → offline structural validation → full validation against the
/// live keyboard → the existing applier's writes → the Unsaved Changes flow
/// ```
///
/// ## Why the four steps are four steps
///
/// - **Load** is the store's (`Profile`), and nothing here re-reads a payload: a profile
///   holds the same `KeymapArchive` an export would have written, decoded through the
///   archive's own version probe. It is carried, not transcribed.
/// - **Offline structural validation** (`KeymapArchiveStructure`) is what can be answered
///   without a keyboard: a document that lists a layer twice, or whose layers disagree on
///   their key count, is not worth a single read. A refusal here costs no frame at all.
/// - **Full validation** (`KeymapArchiveTransfer.prepare`) is Import's own whole-document
///   check against the keyboard in front of you — layer ids, names, behaviour ids, the combo
///   pool, the runtime-behaviour pool. Any issue refuses the document whole, with every
///   reason named, and the keyboard is untouched.
/// - **The applier** (`KeymapArchiveTransfer.apply`) is Import's own write path, item by
///   item, stopping at the first refusal. There is deliberately no second write path: a
///   Profile cannot do something Import cannot, which keeps the lock gate, the request-size
///   cap and the device's own validation true of an apply for free.
/// - **Unsaved Changes** needs no code here at all, and that is the honest answer: every
///   write is the editor's own RAM write, so the keyboard announces its Unsaved Changes
///   itself and the bar above every route takes over. Nothing in this file calls
///   `save_changes`, and a Profile therefore never reaches NVS without an explicit Save.
///
/// ## What it is not
///
/// **Not a unit of undo.** The canvas's history is binding edits (`BindingUndoStack`), and
/// an apply is a document write through a different path — consistent with Import, and the
/// report says so where a person would otherwise expect ⌘Z to reverse it. **Not a mode or an
/// active layout:** nothing here records which Profile the keyboard holds, because no Profile
/// is ever the keyboard's live state ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)).
///
/// ## A Profile from another keyboard
///
/// The payload records the keyboard it came from, and applying it to a different one is
/// allowed only if it validates cleanly — layer ids, layer names, behaviour ids and the pools
/// are all asked about the *connected* keyboard, so a Profile written elsewhere either fits it
/// exactly or is refused with named reasons. There is no third outcome, and the report says
/// which of the two happened and names both keyboards.
@MainActor
@Observable
final class ProfileApplyModel {
    /// Whether an apply is on the wire right now.
    ///
    /// Several hundred writes can be in flight for a large Profile, so the section disables
    /// its rows while this is true and says which Profile is running rather than leaving a
    /// click unaccounted for (spec: "the UI never blocks on RPC I/O").
    private(set) var isApplying = false

    /// The title of the Profile being applied, for the in-flight line.
    private(set) var applyingTitle: String?

    /// The last apply's report, or `nil` when nothing has been reported since the last one
    /// started. Cleared when a verb starts, so a stale success can never stand over a fresh
    /// refusal.
    private(set) var report: ProfileApplyReport?

    /// The confirmation on screen, or `nil`. Its presence **is** the question: an apply over
    /// unsaved changes raises it and writes nothing until the person confirms.
    private(set) var confirmation: ProfileApplyConfirmation?

    /// Whether the apply confirmation is on screen, for the view's alert binding.
    var isConfirming: Bool { confirmation != nil }

    /// Whether an apply may be started at all — no apply is running.
    var isBusy: Bool { isApplying }

    nonisolated init() {}

    // MARK: - Asking

    /// The section's one click.
    ///
    /// - Parameters:
    ///   - profile: the Profile the row names.
    ///   - summary: what **Unsaved Changes** holds, as `UnsavedChanges.summary` phrases it
    ///     ("the keymap and combos") — or `nil` when the keyboard is clean.
    /// - Returns: whether the caller may apply now. `false` means a confirmation was raised
    ///   instead, and the apply happens through `confirm(using:deviceName:)`.
    ///
    /// Applying over unsaved changes asks first, and the question names what it overwrites:
    /// those edits are in RAM and nowhere else, so a Profile applied over them would replace
    /// work a person has not saved — the spec's rule for a destructive verb.
    @discardableResult
    func requestApply(_ profile: Profile, overUnsavedChanges summary: String?) -> Bool {
        guard !isApplying else { return false }
        report = nil

        guard let summary else {
            confirmation = nil
            return true
        }
        confirmation = ProfileApplyConfirmation(profile: profile, overwritten: summary)
        return false
    }

    /// Dismisses the confirmation without writing anything — Cancel.
    func dismissConfirmation() {
        confirmation = nil
    }

    /// Clears the report, so a failure the person has read does not stand over the next
    /// click.
    func dismissReport() {
        report = nil
    }

    // MARK: - Applying

    /// Applies the Profile the confirmation named.
    ///
    /// - Returns: whether the keyboard changed, so the caller re-reads every route's
    ///   document (`EditorSession.documentStateDidChange()`).
    @discardableResult
    func confirm(using client: StudioClient, deviceName: String) async -> Bool {
        guard let profile = confirmation?.profile else { return false }
        return await apply(profile, using: client, deviceName: deviceName)
    }

    /// Applies one Profile: validate it whole, write it through Import's applier, and report
    /// exactly what happened.
    ///
    /// Never throws. Every failure that is not a refusal — a keyboard that would not answer,
    /// a link that died mid-read — becomes a report with a sentence, because a thrown error
    /// from an apply would invite a caller to say "the apply failed" while the keyboard may be
    /// holding the writes that landed.
    ///
    /// - Returns: whether the keyboard changed. `true` means every route's loaded document is
    ///   stale and must be re-read.
    @discardableResult
    func apply(_ profile: Profile, using client: StudioClient, deviceName: String) async -> Bool {
        guard !isApplying else { return false }
        isApplying = true
        applyingTitle = profile.title
        report = nil
        confirmation = nil
        defer {
            isApplying = false
            applyingTitle = nil
        }

        // 1. Structural, first: a document that is not self-consistent is refused before the
        //    keyboard is asked anything. It is the same check an imported file passed on the
        //    way into the list (ticket 14, spec Amendment 1), repeated here because an apply
        //    cannot rely on how the Profile got there.
        let structural = KeymapArchiveStructure.issues(in: profile.document)
        guard structural.isEmpty else {
            report = .refused(structural, profile: profile, deviceName: deviceName)
            return false
        }

        // 2. The whole document, against this keyboard. A refusal here costs no write, and
        //    `apply` below makes no request of its own for a refused preparation.
        let preparation: KeymapArchivePreparation
        do {
            preparation = try await KeymapArchiveTransfer.prepare(profile.document, using: client)
        } catch {
            report = .failed(
                headline: "Nothing was applied.",
                detail: Self.describe(
                    error,
                    whileDoing: "check \(ProfileApplyCopy.shortName(profile)) against this keyboard"
                )
            )
            return false
        }

        guard !preparation.isRefused else {
            report = .refused(preparation.issues, profile: profile, deviceName: deviceName)
            return false
        }

        // 3. Import's own applier: the editor's writes, one at a time, stopping at the first
        //    refusal. The keyboard raises Unsaved Changes itself; nothing here saves.
        let outcome = await KeymapArchiveTransfer.apply(preparation, using: client)
        report = .applied(outcome, profile: profile, deviceName: deviceName)
        return outcome.didChange
    }

    // MARK: - Failure copy

    /// A typed failure from the session, in the user's terms — the same sentences every
    /// other reader of the same failure uses (`StudioError.userFacing(.action(_:))`).
    private static func describe(_ error: any Error, whileDoing action: String) -> String {
        guard let error = error as? StudioError else {
            return "Tempered could not \(action). Try again."
        }
        return error.userFacing(.action(action))
    }
}

// MARK: - The confirmation

/// The question an apply over **Unsaved Changes** asks, as a value: what would be applied,
/// and what it would replace.
///
/// A value rather than view state for the same reason the rail's reset confirmation is one:
/// the confirmation that licenses a destructive verb is the control state, and a test can ask
/// what it says without driving a window.
struct ProfileApplyConfirmation: Equatable, Identifiable {
    /// The Profile that would be applied.
    let profile: Profile

    /// What **Unsaved Changes** holds, as the bar phrases it — "the keymap and combos".
    let overwritten: String

    var id: UUID { profile.id }

    /// The alert's title, naming the Profile.
    var title: String { ProfileApplyCopy.confirmationTitle(profile) }

    /// The alert's message: what lands, what is replaced, and what undo will not do.
    var detail: String { ProfileApplyCopy.confirmationDetail(profile: profile, overwritten: overwritten) }
}

// MARK: - The report

/// What applying one Profile did, in the words of the code that did it.
///
/// The headline is `KeymapArchiveOutcome`'s own sentence wherever there is one — the rule
/// `DocumentRailReport` keeps for Import, kept here for the same reason: a partially applied
/// document is the one outcome a caller must not be able to make sound cheerful.
struct ProfileApplyReport: Equatable, Sendable {
    /// How the apply ended.
    enum Verdict: Equatable, Sendable {
        /// Every item the Profile describes either matched or was written.
        case applied

        /// Some items were refused, and the keyboard holds the writes that landed.
        case inPart

        /// Nothing was written, and the lines say why.
        case refused
    }

    let verdict: Verdict

    /// One sentence — the outcome's own wherever there is one.
    let headline: String

    /// Everything the report has to name, one line each: the keyboard a mismatched Profile
    /// came from, the outcome's details, and the sentence about undo.
    let lines: [String]
}

extension ProfileApplyReport {
    /// The Profile was applied — whole or in part, in the outcome's own words.
    ///
    /// The two things added to the outcome are the two a person needs and the outcome cannot
    /// know: where a foreign Profile came from (and that it fitted), and that an apply is not
    /// one undoable step.
    static func applied(
        _ outcome: KeymapArchiveOutcome,
        profile: Profile,
        deviceName: String
    ) -> ProfileApplyReport {
        var lines: [String] = []
        if let origin = ProfileApplyCopy.originLine(profile: profile, deviceName: deviceName) {
            lines.append(origin)
            lines.append(ProfileApplyCopy.foreignFitLine)
        }
        if outcome.didChange {
            lines.append(ProfileApplyCopy.ramOnly)
        }
        lines.append(contentsOf: outcome.details)
        lines.append(ProfileApplyCopy.notUndoable)

        return ProfileApplyReport(
            verdict: outcome.isWhole ? .applied : .inPart,
            headline: outcome.headline,
            lines: lines
        )
    }

    /// The Profile was refused whole: every issue, against the item it is about, and — when
    /// it came from a different keyboard — the two names that explain the mismatch.
    ///
    /// Whole is the word that matters: the validator refuses before a single write, so there
    /// is no "it applied the parts it liked" to hedge about, and nothing here claims
    /// otherwise.
    static func refused(
        _ issues: [KeymapArchiveIssue],
        profile: Profile,
        deviceName: String
    ) -> ProfileApplyReport {
        var lines: [String] = []
        if let origin = ProfileApplyCopy.originLine(profile: profile, deviceName: deviceName) {
            lines.append(origin)
        }
        lines.append(contentsOf: issues.map(\.summary))

        return ProfileApplyReport(
            verdict: .refused,
            headline: ProfileApplyCopy.refusedHeadline(profile: profile, deviceName: deviceName),
            lines: lines
        )
    }

    /// The apply could not start or could not be checked, in the user's terms.
    static func failed(headline: String, detail: String) -> ProfileApplyReport {
        ProfileApplyReport(
            verdict: .refused,
            headline: headline,
            lines: [detail, "The keyboard was not written: the check this apply needs did not finish."]
        )
    }
}

// MARK: - The words

/// Every sentence an apply says, in one place.
///
/// The section's words live in `ProfileSectionCopy`; these are the apply path's, and they are
/// apart because four of them are promises: a Profile is validated whole, it is never the
/// keyboard's live state, it is not one undoable step, and an apply over unsaved changes says
/// what it replaces before it does. A test asserts each one, so none can drift into a
/// cheerier sentence.
enum ProfileApplyCopy {
    /// The row's verb.
    static let actionLabel = "Apply"

    /// The in-flight line, so a several-hundred-write apply is visible rather than assumed.
    static let applying = "Applying the Profile…"

    /// The confirmation's confirm button. Named for what it does: it applies **and**
    /// replaces the unsaved changes the message named.
    static let confirmLabel = "Apply and Replace"

    /// The confirmation's cancel button.
    static let cancelLabel = "Cancel"

    /// The sentence that stops a person expecting ⌘Z to reverse an apply.
    ///
    /// The same rule Import keeps, said where a Profile's one click makes it surprising: the
    /// undo history is binding edits, an apply is a document write, and the verb that puts the
    /// keyboard back is Discard Unsaved Changes.
    static let notUndoable = """
    Applying a Profile is not one undoable step: ⌘Z still walks back your binding edits only, so a \
    Profile that wrote several items has no single undo. Discard Unsaved Changes is what puts the \
    keyboard back to the settings in its NVS.
    """

    /// Where the writes landed, and what they are waiting for.
    static let ramOnly = """
    The writes are in the keyboard's RAM. Unsaved Changes is now in the bar above every route, and \
    nothing reaches the keyboard's NVS until you press Save there.
    """

    /// "this keyboard" when the session has not reported a name.
    static func connectedName(_ deviceName: String) -> String {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "this keyboard" : trimmed
    }

    /// The Profile in a sentence — its title in quotes, because a title is a person's own
    /// words and a bare one would read as part of the sentence.
    static func shortName(_ profile: Profile) -> String {
        "“\(profile.title)”"
    }

    /// A row's apply tooltip: what a click does, and what it will not do. `nil`-free like the
    /// section's own save help, and worded for the three reasons the verb can be unavailable.
    static func actionHelp(_ profile: Profile, isLocked: Bool, hasKeyboard: Bool) -> String {
        if !hasKeyboard { return "A Profile is applied through a connected keyboard's own validation." }
        if isLocked { return "Unlock the keyboard to apply a Profile: an apply writes to it." }
        return """
        Apply \(profile.title) to this keyboard. Every part of the Profile is checked against the \
        keyboard first, and any part that does not fit refuses the whole thing. The writes land in \
        the keyboard's RAM and wait for Save.
        """
    }

    /// The confirmation's title: which Profile, and the fact that something is replaced.
    static func confirmationTitle(_ profile: Profile) -> String {
        "Apply \(shortName(profile)) and replace unsaved changes?"
    }

    /// The confirmation's message: what it overwrites, that the Profile is checked whole
    /// first, and what undo will not do.
    ///
    /// Nothing here is a summary the person cannot act on: the unsaved changes are named as
    /// the bar names them, and the second paragraph is the honest consequence — those edits
    /// are only in RAM, so applying over them without saving loses them.
    static func confirmationDetail(profile: Profile, overwritten: String) -> String {
        """
        This keyboard has unsaved changes to \(overwritten). They are in its RAM and not its NVS, so \
        applying \(shortName(profile)) over them replaces work you have not saved. Save them first, \
        or Discard them deliberately, if you want them kept.

        Every part of the Profile is validated against this keyboard before anything is written, \
        and anything that does not fit refuses the whole Profile. What lands is in RAM until you \
        press Save. \(notUndoable)
        """
    }

    /// The refusal's headline.
    ///
    /// Two sentences for two situations, because a Profile from another keyboard is the case a
    /// person needs explained: it names where the Profile came from and the keyboard in front
    /// of them, and says in as many words that nothing was applied.
    static func refusedHeadline(profile: Profile, deviceName: String) -> String {
        let connected = connectedName(deviceName)
        guard let origin = originName(profile: profile, deviceName: deviceName) else {
            return "Nothing was applied: \(shortName(profile)) does not fit \(connected)."
        }
        return """
        Nothing was applied: \(shortName(profile)) was saved from \(origin) and does not fit \
        \(connected).
        """
    }

    /// The line that says which keyboard a Profile came from — and, in an applied report,
    /// that it fitted anyway.
    ///
    /// `nil` when the Profile was taken from the keyboard it is being applied to: there is
    /// nothing to explain, and a line saying "saved from this keyboard" would be noise in every
    /// ordinary apply.
    static func originLine(profile: Profile, deviceName: String) -> String? {
        guard let origin = originName(profile: profile, deviceName: deviceName) else { return nil }
        return "Saved from \(origin); the keyboard connected now is \(connectedName(deviceName))."
    }

    /// The sentence a **successful** apply of a foreign Profile adds: the difference was
    /// checked, not waved through.
    static let foreignFitLine = """
    Every part of it was checked against that keyboard, and every part fit, so it was applied. A part \
    that did not fit would have refused the whole Profile.
    """

    /// The origin's name, or `nil` when it is the keyboard on screen.
    ///
    /// A profile with no recorded name (an older file, a store written by hand) is not a
    /// mismatch: there is nothing to compare, and inventing a difference would refuse a
    /// Profile that fits.
    private static func originName(profile: Profile, deviceName: String) -> String? {
        let origin = profile.originDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let connected = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origin.isEmpty, !connected.isEmpty, origin != connected else { return nil }
        return origin
    }
}
