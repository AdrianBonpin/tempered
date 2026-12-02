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
/// Two of its verbs are about **files** rather than the keyboard: "Import…" reads a
/// settings file into the list (`ProfileFile`, validated against itself), and "Export…" writes
/// one Profile back out through the save panel. Neither consults a `StudioClient`, and neither
/// is a second way to reach the keyboard — applying an imported Profile is ticket 13's validated
/// path, unchanged. They live in this section because it exists only inside a session (spec,
/// [Amendment 1](../../../docs/superpowers/specs/2026-12-02-tempered-v2.md#amendments)).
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

    /// Where a settings file goes and where one comes from — the save and open panels, or a
    /// test's double (`ProfileFileIO`). Injected for the same reason the store's files are:
    /// a native panel is not a thing a unit test may drive.
    private let files: any ProfileFileIO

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

    /// Whether an import or an export is running. Each verb has its own flag so the section
    /// can say which one is in flight (spec: "the UI never blocks on I/O"), and the actions
    /// are disabled while one is.
    private(set) var isImporting = false
    private(set) var isExporting = false

    /// The last file verb's report, or `nil` when nothing has been reported since the last
    /// one. Cleared by the next verb, so a stale success can never stand over a fresh refusal.
    private(set) var fileReport: ProfileFileReport?

    /// The list as last read from the store. `nil` until a load succeeds, and it stays
    /// `nil` after a failed one — which is what stops a save from overwriting a store this
    /// build could not read.
    private var loaded: [Profile]? = nil

    init(
        store: ProfileStore = .app(),
        files: any ProfileFileIO = ProfileFilePanels(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.files = files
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

    // MARK: - "Import…" — a settings file becomes a Profile in the list

    /// Imports a settings file into the list.
    ///
    /// ## A file, not a keyboard
    ///
    /// Nothing here touches a `StudioClient`, and nothing asks the session anything: the
    /// questions an import can be asked are about the file
    /// ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)). The control that
    /// reaches it lives in this session's Profiles section, because that is where the list is
    /// (spec, Amendment 1) — but the import itself reads no keyboard. The file layer is the
    /// one injected seam (`ProfileFileIO`), and it is where a panel would be if a person were
    /// looking at one.
    ///
    /// ## Structural validation, and no more
    ///
    /// `ProfileFile` decodes the file (either format this app writes) and runs
    /// `KeymapArchiveStructure` over its document: the schema versions, and whether the
    /// document is one self-consistent keymap. Whether it *fits this keyboard* is not
    /// decidable here and is not claimed — that is Import's validated path, run when the
    /// Profile is applied (ticket 13), and the copy says so
    /// (`ProfileSectionCopy.importNote`).
    ///
    /// ## Refused whole, or nothing
    ///
    /// A file that is not a settings file, is at a version this build does not read, or does
    /// not describe one keymap creates nothing and is reported with every reason named. A
    /// Profile whose identity is already in the list is refused too, rather than imported as a
    /// second Profile sharing one id: the store refuses a file holding two of those, so the
    /// whole list would stop loading.
    ///
    /// - Returns: the Profile now in the list, or `nil` when nothing was imported.
    @discardableResult
    func importProfile() async -> Profile? {
        guard !isImporting, !isSaving else { return nil }

        // A click that beats the first load is a load, not a refusal.
        if case .loading = state { await load() }

        isImporting = true
        fileReport = nil
        defer { isImporting = false }

        let chosen = await files.read(fileExtension: ProfileFile.fileExtension)
        let filename: String
        let data: Data
        switch chosen {
        case .file(let name, let contents):
            filename = name
            data = contents
        case .cancelled:
            // A dismissed panel did not fail at anything, so it is not reported.
            return nil
        case .failed(let message):
            fileReport = .failed(headline: "No settings file was read.", detail: message)
            return nil
        }

        let profile: Profile
        do {
            profile = try ProfileFile.profile(from: data, created: now())
        } catch let error as ProfileFileReadError {
            fileReport = .importRefused(error, filename: filename)
            return nil
        } catch {
            fileReport = .failed(
                headline: "Nothing was imported.",
                detail: "\(filename) could not be read as a Tempered settings file."
            )
            return nil
        }

        // Never write over a store this build could not read: those bytes are the only copy of
        // whatever they hold, and an import is a write.
        guard let existing = loaded else {
            fileReport = .failed(
                headline: "Nothing was imported.",
                detail: "The Profiles store could not be read, so nothing was written over it."
            )
            return nil
        }

        // Two Profiles cannot share an identity: the store refuses such a file whole (so the
        // list would stop loading), and a rename of one of them would be ambiguous. The file is
        // refused rather than given a new identity, because a Profile's id is what its file
        // means.
        if let clash = existing.first(where: { $0.id == profile.id }) {
            fileReport = .importRefused(
                headline: "Nothing was imported: \(filename) is already in the list as \"\(clash.title)\".",
                detail: """
                A Profile's identity travels with its file, so the same Profile cannot be listed twice. Delete or rename the one that is listed, then import this file again.
                """
            )
            return nil
        }

        let updated = existing + [profile]
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { Result { try store.save(updated) } }.value
        if case .failure(let error) = result {
            saveFailure = Self.message(for: error)
            return nil
        }

        loaded = updated
        state = .ready(updated)
        fileReport = .imported(profile, filename: filename)
        return profile
    }

    // MARK: - "Export…" — one Profile as a settings file

    /// Writes one stored Profile out as a settings file, through the standard save panel.
    ///
    /// The bytes are the Profile's own (`Profile.encoded()`), so the file **is** the Profile:
    /// its title, icon, colour and origin around the same keymap document Export writes.
    /// Importing it back yields the same Profile — identity, instant and payload — which is
    /// what makes an exported Profile a backup rather than a description of one.
    ///
    /// - Returns: whether a file was written. A dismissed panel changed nothing.
    @discardableResult
    func export(_ profile: Profile) async -> Bool {
        guard !isExporting, !isSaving else { return false }
        fileReport = nil
        isExporting = true
        defer { isExporting = false }

        let data: Data
        do {
            data = try profile.encoded()
        } catch {
            fileReport = .failed(
                headline: "The Profile was not exported.",
                detail: "It could not be written as JSON: \(error.localizedDescription)"
            )
            return false
        }

        switch await files.write(
            data,
            suggestedFilename: ProfileFile.suggestedFilename(for: profile),
            fileExtension: ProfileFile.fileExtension
        ) {
        case .file(let filename, _):
            fileReport = .exported(profile, filename: filename)
            return true
        case .cancelled:
            return false
        case .failed(let message):
            fileReport = .failed(headline: "The Profile was not exported.", detail: message)
            return false
        }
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
