import XCTest
@testable import Tempered

/// Inline Profile management, as the store and the model keep it: renaming, re-iconing,
/// re-colouring, duplicating and deleting — each one a change to the **stored** profile,
/// each one surviving a relaunch.
///
/// ## Why the store is the seam
///
/// The ticket's seam is "Profile store + document — catches metadata updates, duplication,
/// and deletion through the store; misses popover interaction, covered by the app-shell UI
/// tests". So these tests never build a view: they seed a store with fixture profiles, ask
/// the model to change one exactly as the popover's controls do, and then read the bytes
/// back — through a second model, which is what a relaunch is.
///
/// ## What a Profile is not
///
/// Nothing here sends a frame, and the model's metadata verbs take no `StudioClient` at
/// all: editing a profile is an edit of the app's own file, never a write to the keyboard
/// (ADR 0003). A profile is restorable input, so there is nothing to "activate" and no
/// active flag to set — the envelope has no such field (`ProfileCodingTests`).
@MainActor
final class ProfileManagementTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    /// A later instant than the fixtures', so a copy's `created` is visibly its own.
    private nonisolated static let later = ProfileFixtures.created.addingTimeInterval(3_600)

    private func makeModel(
        files: InMemoryProfileStoreFiles,
        now: @escaping @Sendable () -> Date = { ProfileManagementTests.later }
    ) -> ProfilesModel {
        ProfilesModel(store: ProfileStore.injected(files), now: now)
    }

    /// The store's file, taken from the store rather than built here: the test bundle may
    /// not name a filesystem path itself (`scripts/lint.sh`).
    private func liveURL(_ model: ProfilesModel) throws -> URL {
        try XCTUnwrap(model.store.fileURL)
    }

    /// Lays down a store that already holds `profiles` — the state a person's second launch
    /// starts from.
    private func seed(_ profiles: [Profile], in files: InMemoryProfileStoreFiles, at url: URL) throws {
        files.seed(try ProfileStoreFile(profiles: profiles).encoded(), at: url)
    }

    /// A model over a store that already holds `profiles`, read and ready.
    private func model(
        holding profiles: [Profile],
        files: InMemoryProfileStoreFiles = InMemoryProfileStoreFiles()
    ) async throws -> ProfilesModel {
        let model = makeModel(files: files)
        try seed(profiles, in: files, at: try liveURL(model))
        await model.load()
        XCTAssertEqual(model.state, .ready(profiles), "the fixture store reads back as it was written")
        return model
    }

    /// The profiles in the store itself, byte for byte: the test of what was *written*, not
    /// of what the model happens to show.
    private func stored(in model: ProfilesModel, files: InMemoryProfileStoreFiles) throws -> [Profile] {
        let url = try liveURL(model)
        let data = try XCTUnwrap(files.bytes(at: url), "the store has no file")
        return try ProfileStoreFile(decoding: data).profiles
    }

    // MARK: - Criterion 1: rename, icon, colour

    /// A rename is an edit of **one** profile: same id, same payload, same origin, same
    /// instant, and the same position in the list — a rename that made a new profile would
    /// be a duplicate with a different name, which is exactly what this must not be.
    func testRenamingAProfileRewritesItInPlaceAndKeepsItsEnvelope() async throws {
        let original = ProfileFixtures.pair()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: original, files: files)
        let first = original[0]

        let edited = await model.update(
            first,
            metadata: Profile.Metadata(title: "Travel board", icon: first.icon, color: first.color)
        )

        let expected = Profile(
            id: first.id,
            title: "Travel board",
            icon: first.icon,
            color: first.color,
            originDeviceName: first.originDeviceName,
            created: first.created,
            document: first.document
        )
        XCTAssertEqual(edited, expected, "a rename keeps the identity and the payload")
        XCTAssertEqual(model.state, .ready([expected, original[1]]), "in place, not appended")
        XCTAssertNil(model.saveFailure)
        XCTAssertEqual(try stored(in: model, files: files), [expected, original[1]], "the store holds the new title")
    }

    /// The title a person types is normalised the same way a captured one is: surrounding
    /// whitespace is not part of a name, and a blank one is not an edit — a row nobody can
    /// name is not a row (`Profile.defaultTitle`).
    func testRenamingTrimsWhitespaceAndIgnoresABlankTitle() async throws {
        let first = ProfileFixtures.profile(title: "Travel board")
        let model = try await self.model(holding: [first])

        let trimmed = await model.update(
            first,
            metadata: Profile.Metadata(title: "  Daily driver\n", icon: first.icon, color: first.color)
        )
        XCTAssertEqual(trimmed?.title, "Daily driver")

        let blank = await model.update(
            first,
            metadata: Profile.Metadata(title: "   ", icon: first.icon, color: first.color)
        )
        XCTAssertEqual(blank?.title, "Daily driver", "a blank title leaves the profile as it stands")
        XCTAssertEqual(model.profiles.map(\.title), ["Daily driver"])
    }

    /// The icon and the colour are metadata edits like the title: curated values from
    /// `ProfileStyle`, written through the store, and nothing else about the profile moves.
    func testChoosingAnIconAndAColourIsOneMetadataEditThatKeepsTheRest() async throws {
        let first = ProfileFixtures.profile()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: [first], files: files)

        let riched = await model.update(
            first,
            metadata: Profile.Metadata(title: first.title, icon: .flame, color: .amber)
        )

        XCTAssertEqual(riched?.icon, .flame)
        XCTAssertEqual(riched?.color, .amber)
        XCTAssertEqual(riched?.title, first.title)
        XCTAssertEqual(riched?.document, first.document, "the payload is not touched by a colour")
        XCTAssertEqual(riched?.created, first.created)
        XCTAssertEqual(riched?.originDeviceName, first.originDeviceName)
        XCTAssertEqual(try stored(in: model, files: files).first?.icon, .flame)
    }

    // MARK: - Criterion 2: duplication is independent

    /// A duplicate is a **new** profile — its own id, its own instant, "Copy" in its title —
    /// carrying the same payload, so it restores the same state. It lands at the end of the
    /// list, where a save lands, so stored order stays the order profiles were made in.
    func testDuplicatingCreatesANewProfileTitledCopy() async throws {
        let original = ProfileFixtures.pair()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: original, files: files)
        let first = original[0]

        let pendingCopy = await model.duplicate(first)
        let copy = try XCTUnwrap(pendingCopy)

        XCTAssertNotEqual(copy.id, first.id, "a copy is its own profile, edited on its own")
        XCTAssertEqual(copy.title, "RanTemper Copy")
        XCTAssertTrue(copy.title.contains("Copy"), "the title says what it is")
        XCTAssertEqual(copy.document, first.document, "a copy restores the same state")
        XCTAssertEqual(copy.icon, first.icon)
        XCTAssertEqual(copy.color, first.color)
        XCTAssertEqual(copy.originDeviceName, first.originDeviceName)
        XCTAssertEqual(copy.created, Self.later, "a copy was made now, not when the original was")
        XCTAssertEqual(
            model.state,
            .ready([first, original[1], copy]),
            "the copy lands at the end of the list, where a save lands"
        )
        XCTAssertEqual(try stored(in: model, files: files).map(\.id), [first.id, original[1].id, copy.id])
    }

    /// The criterion that matters: editing the copy never touches the original. Both are in
    /// the same store, so this is a claim about the file, not about two values in one array.
    func testEditingTheCopyNeverTouchesTheOriginal() async throws {
        let first = ProfileFixtures.profile()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: [first], files: files)

        let pendingCopy = await model.duplicate(first)
        let copy = try XCTUnwrap(pendingCopy)
        let edited = await model.update(
            copy,
            metadata: Profile.Metadata(title: "Copy, edited", icon: .moon, color: .violet)
        )
        XCTAssertEqual(edited?.id, copy.id)

        let stored = try stored(in: model, files: files)
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(stored.first, first, "the original is exactly what it was")
        XCTAssertEqual(stored.last?.title, "Copy, edited")
        XCTAssertEqual(stored.last?.icon, .moon)
        XCTAssertEqual(stored.last?.color, .violet)
        XCTAssertEqual(stored.last?.document, first.document)
    }

    /// Two copies of one profile are two profiles: each gets its own name, so a list of them
    /// is a list a person can tell apart.
    func testEachCopyOfOneProfileGetsItsOwnName() async throws {
        let first = ProfileFixtures.profile()
        let model = try await self.model(holding: [first])

        let pendingFirstCopy = await model.duplicate(first)
        let firstCopy = try XCTUnwrap(pendingFirstCopy)
        let pendingSecondCopy = await model.duplicate(first)
        let secondCopy = try XCTUnwrap(pendingSecondCopy)

        XCTAssertEqual(firstCopy.title, "RanTemper Copy")
        XCTAssertEqual(secondCopy.title, "RanTemper Copy 2")
        XCTAssertEqual(Set([first.id, firstCopy.id, secondCopy.id]).count, 3)
        XCTAssertEqual(model.profiles.map(\.title), ["RanTemper", "RanTemper Copy", "RanTemper Copy 2"])
    }

    // MARK: - Criterion 3: delete removes exactly that profile

    /// Deleting removes the profile it names and nothing else — not its neighbour, not the
    /// store, and (structurally) nothing on the keyboard: no client is involved.
    func testDeletingRemovesExactlyThatProfile() async throws {
        let original = ProfileFixtures.pair()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: original, files: files)

        let deleted = await model.delete(original[0])

        XCTAssertTrue(deleted)
        XCTAssertEqual(model.state, .ready([original[1]]))
        XCTAssertNil(model.saveFailure)
        XCTAssertEqual(try stored(in: model, files: files), [original[1]], "the file holds what is left")
    }

    /// The last profile is not special: deleting it is the empty state, the same one a first
    /// run shows, and the file says so.
    func testDeletingTheLastProfileIsTheEmptyState() async throws {
        let first = ProfileFixtures.profile()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: [first], files: files)

        let deleted = await model.delete(first)
        XCTAssertTrue(deleted)

        XCTAssertEqual(model.state, .empty)
        XCTAssertEqual(try stored(in: model, files: files), [])
    }

    // MARK: - Criterion 4: everything survives a relaunch

    /// Every verb, written through the store, then read by the model a relaunch builds: the
    /// list a person comes back to is the list they left.
    func testEveryManagementVerbSurvivesARelaunch() async throws {
        let original = ProfileFixtures.pair()
        let files = InMemoryProfileStoreFiles()
        let first = original[0]

        let before = try await self.model(holding: original, files: files)
        let pendingCopy = await before.duplicate(first)
        let copy = try XCTUnwrap(pendingCopy)
        let renamed = await before.update(
            copy,
            metadata: Profile.Metadata(title: copy.title, icon: .leaf, color: .green)
        )
        let edited = await before.update(
            first,
            metadata: Profile.Metadata(title: "Travel board", icon: .bolt, color: .sky)
        )
        let deleted = await before.delete(original[1])
        XCTAssertTrue(deleted)

        let relaunched = makeModel(files: files)
        await relaunched.load()

        let expected = [try XCTUnwrap(edited), try XCTUnwrap(renamed)]
        XCTAssertEqual(relaunched.state, .ready(expected))
        XCTAssertEqual(relaunched.profiles.map(\.title), ["Travel board", "RanTemper Copy"])
        XCTAssertEqual(relaunched.profiles.map(\.icon), [.bolt, .leaf])
        XCTAssertEqual(relaunched.profiles.map(\.color), [.sky, .green])
    }

    /// The real store on a real directory — the app's own atomic-write path, not the
    /// in-memory seam: a delete and a rename land in the file a relaunch reads.
    func testTheVerbsLandInTheRealStoreOnDisk() async throws {
        let store = try ProfileStore.ephemeral()
        let original = ProfileFixtures.pair()
        try store.save(original)

        let model = ProfilesModel(store: store, now: { Self.later })
        await model.load()
        let edited = await model.update(
            original[0],
            metadata: Profile.Metadata(title: "Travel board", icon: .heart, color: .pink)
        )
        let deleted = await model.delete(original[1])
        XCTAssertTrue(deleted)

        let relaunched = ProfilesModel(store: ProfileStore(directory: try XCTUnwrap(store.directory)))
        await relaunched.load()

        XCTAssertEqual(relaunched.state, .ready([try XCTUnwrap(edited)]))
    }

    // MARK: - A store that cannot be written, and one that cannot be read

    /// A write that fails changes nothing and says so: the list on screen is still the list
    /// on disk, and no verb reports success it did not have.
    func testAFailedWriteChangesNothingAndSaysSo() async throws {
        let original = ProfileFixtures.pair()
        let files = InMemoryProfileStoreFiles()
        let model = try await self.model(holding: original, files: files)
        files.failsWrites = true

        let edited = await model.update(
            original[0],
            metadata: Profile.Metadata(title: "Travel board", icon: .flame, color: .amber)
        )
        let copy = await model.duplicate(original[0])
        let deleted = await model.delete(original[1])

        XCTAssertNil(edited)
        XCTAssertNil(copy)
        XCTAssertFalse(deleted)
        XCTAssertTrue(model.saveFailure?.contains("not") ?? false, model.saveFailure ?? "no failure")
        XCTAssertEqual(model.state, .ready(original), "nothing was written, so nothing changed")
        XCTAssertEqual(try stored(in: model, files: files), original)
    }

    /// The dangerous case, for every verb: a store this build could not read is never
    /// overwritten. Those bytes are the only copy of whatever they hold.
    func testNoVerbOverwritesAStoreThatCouldNotBeRead() async throws {
        let corrupt = Data("{ this is not a store".utf8)
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        let url = try liveURL(model)
        files.seed(corrupt, at: url)
        await model.load()
        guard case .failed = model.state else {
            return XCTFail("a corrupt store is a named failure, got \(model.state)")
        }

        let fixture = ProfileFixtures.profile()
        let edited = await model.update(
            fixture,
            metadata: Profile.Metadata(title: "Travel board", icon: .flame, color: .amber)
        )
        let copy = await model.duplicate(fixture)
        let deleted = await model.delete(fixture)

        XCTAssertNil(edited)
        XCTAssertNil(copy)
        XCTAssertFalse(deleted)
        XCTAssertNotNil(model.saveFailure)
        XCTAssertEqual(files.bytes(at: url), corrupt, "the unreadable store is left exactly as it was")
        XCTAssertEqual(files.operations, [], "not so much as a temporary file was written")
    }

    // MARK: - Values the popover edits

    /// `Profile.Metadata` is the popover's draft: the three things it can change, and the
    /// profile's own value is the only thing that turns a draft into a profile.
    func testMetadataIsAValueTheProfileWearsWithoutLosingAnythingElse() {
        let first = ProfileFixtures.profile(title: "RanTemper", icon: .keyboard, color: .blue)
        let metadata = Profile.Metadata(title: "Travel board", icon: .leaf, color: .green)

        let worn = first.wearing(metadata)

        XCTAssertEqual(worn.metadata, metadata)
        XCTAssertEqual(worn.id, first.id)
        XCTAssertEqual(worn.created, first.created)
        XCTAssertEqual(worn.originDeviceName, first.originDeviceName)
        XCTAssertEqual(worn.document, first.document)
        XCTAssertEqual(first.metadata, Profile.Metadata(title: "RanTemper", icon: .keyboard, color: .blue))
    }

    /// The copy's name is derived, and it is derived from the list it lands in: "Copy", then
    /// "Copy 2", and so on — deterministic, so the same store twice is the same store.
    func testACopyNameIsDerivedFromTheTitlesAlreadyStored() {
        let first = ProfileFixtures.profile(title: "RanTemper")

        XCTAssertEqual(first.duplicated(existingTitles: [], created: Self.later).title, "RanTemper Copy")
        XCTAssertEqual(first.duplicated(existingTitles: ["RanTemper Copy"], created: Self.later).title, "RanTemper Copy 2")
        XCTAssertEqual(
            first.duplicated(
            existingTitles: ["RanTemper", "RanTemper Copy", "RanTemper Copy 2"],
            created: Self.later
        ).title,
            "RanTemper Copy 3"
        )
        XCTAssertEqual(first.duplicated(existingTitles: ["Other"], created: Self.later).title, "RanTemper Copy")
    }
}
