import Foundation
import Observation

/// **Unsaved Changes**: which subsystems' RAM is ahead of their NVS, as the
/// keyboard itself announces it.
///
/// ## Why this is per subsystem
///
/// "Unsaved changes" is not one flag on the wire. The keymap, the combos pool and
/// the runtime-behaviour pool each carry their own dirty bit, each has its own
/// `check_unsaved_changes` / `save_changes` / `discard_changes`, and each raises
/// its own `unsaved_changes_status_changed` — so a keyboard can perfectly well be
/// holding an unsaved keymap edit and a clean combo pool, or both at once. A
/// single boolean would have to be wrong about one of them.
///
/// So this holds a **set** of dirty subsystems, and:
///
/// - the indicator is a function of the set (`isClean`, `summary`);
/// - Save and Discard act on every dirty subsystem and never on a clean one, so
///   a keyboard is not asked to persist a pool nothing touched;
/// - each subsystem's flag moves only when that subsystem's notification arrives.
///
/// ## Why the notification, and only the notification
///
/// The spec's constraint is that the indicator is truthful, and the firmware's
/// own announcement is the only truth available: a local "I wrote something, so
/// there are changes" guess would disagree with a keyboard that refused the write
/// or that saved by another route, and polling `check_unsaved_changes` would
/// still be a guess about *when* to ask. The spec says it plainly — the indicator
/// "keys off this rather than polling `check_unsaved_changes`"
/// (`StudioNotification`).
///
/// The same rule gives Save its shape: `save_changes` returning is **not** the
/// indicator clearing. The call is issued, and the flag is cleared when (and only
/// when) the keyboard announces it. A device that answers the save and never
/// announces leaves the indicator standing — and that is correct: it has not said
/// the changes are stored.
///
/// Nothing here blocks: every call is `await`ed on the `StudioClient` actor, and
/// `isSaving` / `isDiscarding` are published so an in-flight save or discard is
/// visible rather than assumed (spec: "the UI never blocks on RPC I/O").
@MainActor
@Observable
final class UnsavedChanges {
    /// The subsystems whose RAM differs from their NVS, in `allCases` order.
    private(set) var dirty: Set<StudioSubsystem> = []

    /// Whether a save is on the wire right now.
    private(set) var isSaving = false

    /// Whether a discard is on the wire right now.
    private(set) var isDiscarding = false

    /// Why the last save or discard did not land, in the user's terms. `nil` when
    /// nothing has failed since the last attempt — including when the last
    /// attempt succeeded.
    private(set) var failure: String?

    /// Moves once each time a discard lands.
    ///
    /// The keyboard's RAM is what NVS holds again, so anything derived from the
    /// old RAM is now a description of state that no longer exists: the canvas
    /// re-reads (the session bumps its own `documentGeneration`), and the undo
    /// history is dropped (`KeymapModel.discardEdits`). A generation rather than a
    /// callback keeps this model free of every other model.
    private(set) var discardGeneration = 0

    /// The task reading the keyboard's announcements.
    private var announcements: Task<Void, Never>?

    /// Nothing is unsaved until the keyboard says otherwise.
    nonisolated init() {}

    // MARK: - What the shell reads

    /// Whether the keyboard's RAM and its NVS agree.
    var isClean: Bool { dirty.isEmpty }

    /// Whether one subsystem's RAM is ahead of its NVS, as the keyboard last said.
    func isDirty(_ subsystem: StudioSubsystem) -> Bool { dirty.contains(subsystem) }

    /// The dirty subsystems, in the order the app names them.
    var dirtySubsystems: [StudioSubsystem] { StudioSubsystem.allCases.filter(dirty.contains) }

    /// Whether a save or discard is in flight. Both controls are disabled while
    /// one is, so a keyboard is never sent two overlapping change operations.
    var isBusy: Bool { isSaving || isDiscarding }

    /// The dirty subsystems as a noun phrase — "the keymap", "the keymap and
    /// combos", "the keymap, combos and runtime behaviours". Used as the subject of
    /// every sentence about them, so no copy has to conjugate a list.
    var summary: String { StudioSubsystem.sentence(for: dirtySubsystems) }

    /// The indicator's one line, for sighted users and VoiceOver alike.
    var indicatorSummary: String {
        isClean
            ? "No unsaved changes"
            : "Unsaved changes: \(summary)"
    }

    /// The discard confirm's title, and the label of the button that does it.
    ///
    /// Constants rather than literals inside the view because the app has three verbs that
    /// can all read as "throw my edits away" — the glossary's flagged ambiguity is
    /// **Reset vs Discard vs Import** — and ticket 21's rail keeps Reset's confirmation
    /// worded differently from this one. A test asserts the difference, so the two cannot
    /// drift into each other's words.
    static let discardTitle = "Discard unsaved changes?"
    static let discardConfirmLabel = "Discard Unsaved Changes"

    /// What **Discard** drops, said before it does it.
    ///
    /// "Names what it drops" is the spec's rule for a destructive verb, and the
    /// name here is the subsystems the keyboard reported as dirty — never "your
    /// changes", which is a quantity with no content. The second sentence says
    /// where the state comes back from and what is lost for good, because a
    /// discard cannot be undone and this sheet is the last moment to say so.
    var discardWarning: String {
        guard !isClean else { return "No unsaved changes to discard." }
        return """
        This drops the unsaved changes to \(summary). The keyboard reloads the settings it has stored \
        in NVS, so those edits are gone, and the undo history that could bring them back goes with them.
        """
    }

    /// What a quit or a disconnect would lose, said before it happens.
    var endingWarning: String {
        guard !isClean else { return "No unsaved changes." }
        return """
        There are unsaved changes to \(summary). They are in the keyboard's RAM, not its NVS, so ending \
        the session now would lose them. Save them first, discard them deliberately, or cancel and keep \
        editing.
        """
    }

    // MARK: - Reading the keyboard's announcements

    /// Starts reading the session's unsolicited notifications.
    ///
    /// Called once per session. The stream ends when the session does
    /// (`StudioClient` finishes its hubs on disconnect), so the loop ending is the
    /// end of the session and needs no separate cancellation — but `reset()` also
    /// cancels, because a session can be replaced before its stream drains.
    func observe(_ notifications: AsyncStream<StudioNotification>) {
        announcements?.cancel()
        announcements = Task { [weak self] in
            for await notification in notifications {
                self?.apply(notification)
            }
        }
    }

    /// Applies one announcement. Public to the module so a test can drive it
    /// without a stream; the only caller in the app is `observe`.
    ///
    /// A notification for a subsystem that is already in that state changes
    /// nothing, which is what makes a repeated announcement free.
    func apply(_ notification: StudioNotification) {
        guard case .unsavedChangesChanged(let subsystem, let hasUnsavedChanges) = notification else {
            return
        }
        if hasUnsavedChanges {
            dirty.insert(subsystem)
        } else {
            dirty.remove(subsystem)
        }
    }

    /// Forgets everything: the session is over, or a different keyboard is being
    /// talked to. A later session's RAM is a different RAM, so nothing is carried
    /// across.
    func reset() {
        announcements?.cancel()
        announcements = nil
        dirty.removeAll()
        isSaving = false
        isDiscarding = false
        failure = nil
    }

    // MARK: - Save and discard

    /// **Save**: `save_changes` for every dirty subsystem, in order.
    ///
    /// The indicator does not move here. Each call's reply says NVS was written;
    /// the flag clears when that subsystem's `unsaved_changes_status_changed(false)`
    /// arrives, and not before. A refusal stops the walk and is reported — a
    /// `NO_SPACE` on the keymap is not a reason to go on and try the combos — and
    /// leaves the indicator exactly as the keyboard last described it.
    func save(using client: StudioClient) async {
        guard !isBusy, !isClean else { return }
        isSaving = true
        failure = nil
        defer { isSaving = false }

        for subsystem in dirtySubsystems {
            do {
                switch try await client.saveChanges(subsystem) {
                case .saved:
                    continue
                case .refused(let refusal):
                    failure = "The unsaved changes to \(subsystem.title) were not saved. \(refusal.explanation)"
                    return
                }
            } catch {
                failure = "The unsaved changes to \(subsystem.title) were not saved. \(Self.describe(error))"
                return
            }
        }
    }

    /// **Discard**: `discard_changes` for every dirty subsystem, in order.
    ///
    /// The walk is all-or-nothing in its reporting: the first failure stops it and
    /// is shown, because a half-discarded keyboard is exactly the state a user
    /// must be told about rather than reassured over. On success `discardGeneration`
    /// moves immediately — before the announcements arrive — because the undo
    /// history must not outlive the state it described for even one interaction.
    func discard(using client: StudioClient) async {
        guard !isBusy, !isClean else { return }
        isDiscarding = true
        failure = nil
        defer { isDiscarding = false }

        for subsystem in dirtySubsystems {
            do {
                try await client.discardChanges(subsystem)
            } catch {
                failure = "The unsaved changes to \(subsystem.title) were not discarded. \(Self.describe(error))"
                return
            }
        }
        discardGeneration += 1
    }

    /// A typed failure, in the user's terms.
    ///
    /// Deliberately its own copy rather than `EditorSession.describe`: that one
    /// talks about a session that could not *start*, which is the wrong sentence
    /// for a save that a live keyboard refused.
    private static func describe(_ error: any Error) -> String {
        guard let error = error as? StudioError else {
            return "The keyboard did not answer the request. Try again."
        }
        return switch error {
        case .unlockRequired:
            "The keyboard is locked, and a locked keyboard refuses every write."
        case .rpcNotFound:
            "This keyboard does not implement that operation."
        case .timedOut:
            "The keyboard stopped answering before the request finished."
        case .transportClosed:
            "The link to the keyboard closed before the request finished."
        case .requestTooLarge:
            "The request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The keyboard could not read the request. This is a bug in Tempered."
        case .generic:
            "The keyboard failed the request without saying why."
        case .unrecognisedErrorCondition:
            "The keyboard reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The keyboard answered with something Tempered did not expect."
        }
    }
}

extension StudioSubsystem {
    /// What one subsystem is called in a sentence — the noun the user edits, not
    /// the proto's namespace.
    ///
    /// "the keymap", "combos", "runtime behaviours": the combos pool and the
    /// behaviour pool are plural on the keyboard (a pool of slots, not one object),
    /// so they read as plural, and the keymap is the one thing every keyboard has.
    var title: String {
        switch self {
        case .keymap: "the keymap"
        case .combos: "combos"
        case .behaviors: "runtime behaviours"
        }
    }

    /// A list of subsystems as one noun phrase: "the keymap", "the keymap and
    /// combos", "the keymap, combos and runtime behaviours".
    ///
    /// An Oxford-less list on purpose — this is a settings panel, not prose — and
    /// generated rather than written out, so adding a subsystem cannot leave a
    /// stale phrase behind.
    static func sentence(for subsystems: [StudioSubsystem]) -> String {
        let titles = subsystems.map(\.title)
        switch titles.count {
        case 0: return "nothing"
        case 1: return titles[0]
        case 2: return "\(titles[0]) and \(titles[1])"
        default: return titles.dropLast().joined(separator: ", ") + " and " + titles[titles.count - 1]
        }
    }
}
