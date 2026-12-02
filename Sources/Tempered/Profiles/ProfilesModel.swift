import Foundation
import Observation

/// The sidebar's **Profiles** list: the app's first persistent data, read once and changed
/// by one action when a profile is taken and by four when one is managed.
///
/// ## What it owns, and what it does not
///
/// It owns the *list*: reading the store, the empty state, the failed-store state, "Save
/// current state as Profile…", and — ticket 12 — the inline management verbs a person
/// reaches from a row: rename, re-icon, re-colour, duplicate, delete. It does not own the
/// store's format (`Profile`, `ProfileStore`) or the keyboard's state
/// (`KeymapArchiveTransfer`), and it never applies a profile — a Profile is restorable
/// input, and applying one is Import's validated path (ticket 13,
/// [ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)).
///
/// Every management verb writes the **whole list** through the store, atomically, exactly
/// as a save does: one file, one replacement, and a failure that leaves the previous store
/// whole. None of them takes a `StudioClient`, which is the structural version of the
/// promise the delete confirmation makes — a Profile is the app's, and removing one cannot
/// touch the keyboard.
///
/// ## Why the payload is read, not assembled
///
/// `saveCurrentState` calls `KeymapArchiveTransfer.export(using:)` — Export's own read —
/// so the profile's document is **the document Export would have written** for the same
/// state, by construction rather than by a second transcription that could drift. It also
/// means the read is the session's own: a locked keyboard or a dead link reports the
/// session's failure instead of saving an empty profile.
///
/// ## Nothing blocks, and nothing is half-true
///
/// The store's file is read and written off the main thread (`ProfileStore` is a value; the
/// model hands it to a detached task), and `isSaving` is published so the button can show
/// the save in flight. A save that fails is a sentence in `saveFailure`, never a list that
/// pretends to hold a profile it does not.
///
/// One rule is worth stating because it protects data: **a store that could not be read is
/// never overwritten.** `loaded` stays `nil` after a failed load, so a save is refused
/// rather than replacing the only copy of whatever the unreadable file holds.
@MainActor
@Observable
final class ProfilesModel {
    /// What the Profiles section can say. Four states rather than one optional list,
    /// because "not read yet", "empty", "here they are" and "the store could not be read"
    /// are four different things to a person looking at the sidebar.
    enum State: Equatable, Sendable {
        /// The store has not been read yet.
        case loading

        /// The store was read and holds no profiles — a first run. The section explains
        /// itself and points at "Save current state as Profile…".
        case empty

        /// The store was read: these are its profiles, in stored order.
        case ready([Profile])

        /// The store could not be read, and the sentence says why. The app keeps running;
        /// nothing is saved over the file.
        case failed(String)
    }

    /// The store this list is made of. Readable so a view can say where profiles live;
    /// nothing outside this type writes it.
    nonisolated let store: ProfileStore

    /// The current time, injected so a saved profile's `created` is a test's value rather
    /// than a wall clock's.
    private nonisolated let now: @Sendable () -> Date

    private(set) var state: State = .loading

    /// Whether a write is on the wire or on disk — a save taken from a keyboard, or one of
    /// the management verbs. The section disables its actions while it is true and shows
    /// the work in flight; one write at a time keeps the list on screen and the list in the
    /// file the same list.
    private(set) var isSaving = false

    /// The last save's failure, in the user's terms, or `nil` when the last save landed (or
    /// none has run). Kept apart from `state` because a failed save does not change what is
    /// stored — the list on screen is still the list on disk.
    private(set) var saveFailure: String?

    /// The list as last read from the store. `nil` until a load succeeds, and it stays
    /// `nil` after a failed one — which is what stops a save from overwriting a store this
    /// build could not read.
    private var loaded: [Profile]? = nil

    init(store: ProfileStore = .app(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    /// The profiles on screen, in stored order. Empty unless the store was read.
    var profiles: [Profile] {
        if case .ready(let profiles) = state { return profiles }
        return []
    }

    // MARK: - Reading

    /// Reads the store.
    ///
    /// Called when the editor appears. A failed read is a named state, not a thrown error:
    /// the section has to explain itself on screen, and the app has to keep running.
    func load() async {
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { Result { try store.load() } }.value

        switch result {
        case .success(let profiles):
            loaded = profiles
            state = profiles.isEmpty ? .empty : .ready(profiles)
        case .failure(let error):
            loaded = nil
            state = .failed(Self.message(for: error))
        }
    }

    // MARK: - "Save current state as Profile…"

    /// Snapshots the connected session's editable state into a new Profile.
    ///
    /// The read is `KeymapArchiveTransfer.export`'s — Export's own — so the payload equals
    /// what Export would have written for the same state. The envelope is filled in from
    /// the session: the keyboard's reported name is the origin and the default title, and
    /// the icon and colour are the design tokens' defaults until ticket 12 changes them.
    ///
    /// - Returns: the saved profile, or `nil` when nothing was saved — a store that could
    ///   not be read, a keyboard that would not answer, or a write that failed, each named
    ///   in `saveFailure`.
    @discardableResult
    func saveCurrentState(
        using client: StudioClient,
        deviceName: String,
        title: String? = nil
    ) async -> Profile? {
        guard !isSaving else { return nil }

        // A click that beats the first load is a load, not a refusal.
        if case .loading = state { await load() }

        // Never write over a store this build could not read: those bytes are the only
        // copy of whatever they hold.
        guard let existing = loaded else {
            saveFailure = """
            The profile was not saved. The Profiles store could not be read, so nothing was \
            written over it.
            """
            return nil
        }

        isSaving = true
        saveFailure = nil
        defer { isSaving = false }

        let document: KeymapArchive
        do {
            document = try await KeymapArchiveTransfer.export(using: client)
        } catch {
            saveFailure = "The profile was not saved. \(Self.describe(error, whileDoing: "read the keyboard so its state could be saved"))"
            return nil
        }

        let profile = Profile.captured(
            document: document,
            deviceName: deviceName,
            title: title,
            created: now()
        )
        let updated = existing + [profile]

        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { Result { try store.save(updated) } }.value
        if case .failure(let error) = result {
            saveFailure = Self.message(for: error)
            return nil
        }

        loaded = updated
        state = .ready(updated)
        return profile
    }

    // MARK: - Inline management (ticket 12)

    /// Renames, re-icons and re-colours one profile: a metadata edit, in place.
    ///
    /// `metadata` is the popover's draft, and it can only name a title, an icon from
    /// `ProfileIcon` and a colour from `ProfileColor` — so a rename cannot move the
    /// profile's id, its origin, its `created` instant or its payload, because those are
    /// not in the type (`Profile.Metadata`).
    ///
    /// - Returns: the stored profile after the edit — unchanged when the draft says what
    ///   was already stored, since a write that would change nothing is not a write — or
    ///   `nil` when nothing was written, with `saveFailure` saying why.
    @discardableResult
    func update(_ profile: Profile, metadata: Profile.Metadata) async -> Profile? {
        guard !isSaving, let existing = editableList() else { return nil }
        guard let index = existing.firstIndex(where: { $0.id == profile.id }) else { return nil }

        // The stored profile is the base, not the row's copy of it: a draft made from a
        // stale row still edits the profile the store holds.
        let edited = existing[index].wearing(metadata)
        guard edited != existing[index] else { return existing[index] }

        var updated = existing
        updated[index] = edited
        guard await commit(updated) else { return nil }
        return edited
    }

    /// Creates an independent copy of `profile`, titled "… Copy", at the end of the list.
    ///
    /// The copy has its own id and its own `created` instant and the same payload, so it
    /// restores the same state and editing it never touches the original
    /// (`Profile.duplicated(existingTitles:id:created:)`). It lands where a save lands — the
    /// end of the list — so the store's order stays the order profiles were made in, and two
    /// copies of one profile read "Copy", "Copy 2" down the sidebar rather than upside
    /// down.
    ///
    /// - Returns: the copy, or `nil` when nothing was written.
    @discardableResult
    func duplicate(_ profile: Profile) async -> Profile? {
        guard !isSaving, let existing = editableList() else { return nil }
        guard let index = existing.firstIndex(where: { $0.id == profile.id }) else { return nil }

        let copy = existing[index].duplicated(existingTitles: existing.map(\.title), created: now())
        var updated = existing
        updated.append(copy)

        guard await commit(updated) else { return nil }
        return copy
    }

    /// Removes one profile from the store — that profile, and nothing else.
    ///
    /// Deleting the last one is the empty state, not an error: the store file holds an empty
    /// list, which is what a first run looks like
    /// (`ProfileSectionCopy.emptyHeadline`).
    ///
    /// - Returns: whether the store was written. `false` leaves the list and the file as
    ///   they were, with `saveFailure` saying why.
    @discardableResult
    func delete(_ profile: Profile) async -> Bool {
        guard !isSaving, let existing = editableList() else { return false }
        guard let index = existing.firstIndex(where: { $0.id == profile.id }) else { return false }

        var updated = existing
        updated.remove(at: index)
        return await commit(updated)
    }

    // MARK: - Writing the list

    /// The list a verb may edit, or `nil` — with the refusal named — when there is none.
    ///
    /// A store that could not be read is never overwritten: those bytes are the only copy of
    /// whatever they hold. The save path makes the same refusal, in its own words, because a
    /// save from a keyboard is a different promise from an edit of what is stored.
    private func editableList() -> [Profile]? {
        guard let loaded else {
            saveFailure = """
            Nothing was changed. The Profiles store could not be read, so nothing was written \
            over it.
            """
            return nil
        }
        return loaded
    }

    /// Writes `updated` through the store, atomically, and makes it what is on screen.
    ///
    /// All-or-nothing: the write is off the main thread, `isSaving` marks it in flight, and
    /// a failure leaves `loaded` — so the list and the file — exactly as they were.
    private func commit(_ updated: [Profile]) async -> Bool {
        isSaving = true
        saveFailure = nil
        defer { isSaving = false }

        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { Result { try store.save(updated) } }.value

        if case .failure(let error) = result {
            saveFailure = Self.message(for: error)
            return false
        }

        loaded = updated
        state = updated.isEmpty ? .empty : .ready(updated)
        return true
    }

    // MARK: - Failure copy

    /// A store failure, in the user's terms — the store's own sentence, which already names
    /// what is wrong.
    private static func message(for error: any Error) -> String {
        guard let error = error as? ProfileStoreError else {
            return "The Profiles store could not be read. \(error.localizedDescription)"
        }
        return error.message
    }

    /// A typed failure from the session, in the user's terms. `action` completes "…while
    /// Tempered tried to ___", so one function covers every read this model makes.
    ///
    /// The sentences are `StudioError.userFacing(.action(_:))`'s, so this section and every
    /// other reader of the same failure agree.
    private static func describe(_ error: any Error, whileDoing action: String) -> String {
        guard let error = error as? StudioError else {
            return "Tempered could not \(action). Try again."
        }
        return error.userFacing(.action(action))
    }
}
