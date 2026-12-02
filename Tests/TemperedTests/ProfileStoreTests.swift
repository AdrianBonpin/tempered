import XCTest
@testable import Tempered

/// The app's first persistent store (v2 spec seam 1): where Profiles live, how they are
/// written, and every way a store can refuse to load.
///
/// The rules the spec and [ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)
/// make load-bearing are all here: **absence is the empty state**, not an error; a store is
/// written **atomically**; a store that cannot be read refuses **whole** and **by name**;
/// and the file lives under the app's own Application Support directory, never in a folder
/// macOS protects.
///
/// The format tests use the in-memory files seam (`ProfileStore.injected`) so the test
/// bundle never names a filesystem path itself — the harness rule — and the real
/// implementation is exercised through `ProfileStore.ephemeral()`, which is the app
/// target's own temp-directory seam.
final class ProfileStoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Criterion 4: where the store lives

    /// Application Support, under the app's own folder — not Documents, not Desktop, not
    /// Downloads, and not the checkout. Those are the folders macOS gates behind TCC, and a
    /// store there would prompt for access to the app's own data.
    func testTheAppStoreLivesUnderApplicationSupport() {
        guard let directory = ProfileStore.app().directory else {
            return XCTFail("the app's store has no directory on this machine")
        }
        let path = directory.path

        XCTAssertTrue(path.contains("/Library/Application Support/"), path)
        XCTAssertTrue(path.hasSuffix("/Tempered/Profiles"), "the app's own folder, not the shared one: \(path)")
        XCTAssertEqual(ProfileStore.fileName, "profiles.json")
        XCTAssertEqual(directory.appendingPathComponent(ProfileStore.fileName).lastPathComponent, "profiles.json")

        for protected in ["/Documents/", "/Desktop/", "/Downloads/"] {
            XCTAssertFalse(path.contains(protected), "the store must not live in a TCC-protected folder: \(path)")
        }
    }

    /// The UI-test directory is an affordance with the same inertness rule as the document
    /// one: honoured only for a launch that also asked for Demo Mode, so an ordinary launch
    /// can never be pointed at a directory.
    func testTheUITestDirectoryIsUsedOnlyForADemoLaunch() {
        let directory = "/tmp/tempered-profiles-ui-test"

        XCTAssertEqual(
            ProfileStore.app(arguments: ["--ui-test-demo", "temper", "--ui-test-profile-directory", directory]).directory?.path,
            directory
        )
        XCTAssertNotEqual(
            ProfileStore.app(arguments: ["--ui-test-profile-directory", directory]).directory?.path,
            directory,
            "without Demo Mode the argument is ignored, so a real launch cannot be redirected"
        )
        XCTAssertNotEqual(
            ProfileStore.app(arguments: ["--ui-test-demo", "temper"]).directory?.path,
            directory
        )
    }

    /// A store with nowhere to live is a *named* failure the app survives: `load` says why
    /// instead of crashing, and nothing is claimed to have been saved.
    func testAStoreWithNoLocationFailsByName() {
        let store = ProfileStore(
            location: .unavailable(.locationUnavailable("macOS did not provide an Application Support folder."))
        )

        XCTAssertNil(store.directory)
        XCTAssertThrowsError(try store.load()) { error in
            guard case ProfileStoreError.locationUnavailable = error else {
                return XCTFail("expected a named location failure, got \(error)")
            }
            XCTAssertTrue((error as? ProfileStoreError)?.message.contains("cannot be stored") ?? false)
        }
        XCTAssertThrowsError(try store.save(ProfileFixtures.pair())) { error in
            guard case ProfileStoreError.locationUnavailable = error else {
                return XCTFail("expected a named location failure, got \(error)")
            }
        }
    }

    // MARK: - Criterion 3: the round trip, and surviving a relaunch

    /// A first run: no file, no error, and the empty state is the truth.
    func testAStoreWithNoFileIsEmptyRatherThanAnError() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)

        XCTAssertEqual(try store.load(), [])
        XCTAssertTrue(files.operations.isEmpty, "reading an absent store writes nothing")
    }

    func testSavingAndReadingBackKeepsEveryProfile() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        let profiles = ProfileFixtures.pair()

        try store.save(profiles)

        XCTAssertEqual(try store.load(), profiles)
    }

    /// "Quitting and relaunching keeps the list intact" — a second store instance over the
    /// same directory, which is exactly what a relaunch builds.
    func testTheListSurvivesAFreshStoreOverTheSameDirectory() throws {
        let store = try ProfileStore.ephemeral()
        let profiles = ProfileFixtures.pair()

        try store.save(profiles)

        let relaunched = ProfileStore(directory: try XCTUnwrap(store.directory))
        XCTAssertEqual(try relaunched.load(), profiles, "a relaunch reads the same list back")
    }

    /// Saving the whole list again replaces it: a store is a file, not an append log, so a
    /// deleted profile (ticket 12) cannot come back on the next launch.
    func testSavingAgainReplacesTheListRatherThanAppendingToIt() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        let profiles = ProfileFixtures.pair()

        try store.save([profiles[0]])
        try store.save(profiles)
        try store.save([profiles[1]])

        XCTAssertEqual(try store.load(), [profiles[1]])
    }

    // MARK: - Criterion 4: the write is atomic

    /// One atomic replacement per save: the new bytes go to a sibling file, and only then is
    /// the live file swapped for it. Nothing ever writes the live file in place, so a crash
    /// mid-save leaves the previous store whole rather than half a file.
    func testSavingWritesASiblingAndThenReplacesTheLiveFile() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        let live = try XCTUnwrap(store.fileURL)
        let temporary = live.appendingPathExtension("tmp")

        try store.save(ProfileFixtures.pair())

        XCTAssertEqual(
            files.operations,
            [
                .init(kind: .write, url: temporary, source: nil),
                .init(kind: .replace, url: live, source: temporary),
            ],
            "write the sibling, then replace — never write the live file in place"
        )
        XCTAssertFalse(
            files.operations.contains { $0.kind == .write && $0.url == live },
            "the live store file is never written directly"
        )
        XCTAssertNotNil(files.bytes(at: live))
        XCTAssertNil(files.bytes(at: temporary), "the sibling does not linger after the swap")
    }

    /// A failed write is reported and leaves the previous store exactly as it was: the store
    /// never claims a save that did not happen.
    func testAFailedWriteLeavesThePreviousStoreIntact() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        let profiles = ProfileFixtures.pair()
        try store.save([profiles[0]])

        files.failsWrites = true
        XCTAssertThrowsError(try store.save(profiles)) { error in
            guard case ProfileStoreError.writeFailed = error else {
                return XCTFail("expected a named write failure, got \(error)")
            }
        }

        files.failsWrites = false
        XCTAssertEqual(try store.load(), [profiles[0]], "the previous save is still the store")
    }

    /// The real implementation, on a real directory: first write, then overwrite. A store
    /// that could not replace an existing file would only ever work on the first run.
    func testTheRealFilesWriteAndThenReplaceAnExistingStore() throws {
        let store = try ProfileStore.ephemeral()
        let profiles = ProfileFixtures.pair()

        try store.save([profiles[0]])
        try store.save(profiles)

        XCTAssertEqual(try ProfileStore(directory: try XCTUnwrap(store.directory)).load(), profiles)
    }

    // MARK: - Criterion 5: a corrupt store refuses by name

    func testAFileThatIsNotAStoreIsRefusedWithANamedReason() throws {
        for text in ["not json at all", "[]", "{\"profiles\": []}", ""] {
            let files = InMemoryProfileStoreFiles()
            let store = ProfileStore.injected(files)
            files.seed(Data(text.utf8), at: try XCTUnwrap(store.fileURL))

            XCTAssertThrowsError(try store.load(), text) { error in
                guard case ProfileStoreError.unreadableStore(let detail) = error else {
                    return XCTFail("expected an unreadable-store refusal for \(text), got \(error)")
                }
                XCTAssertTrue(
                    detail.hasPrefix("It is not a Tempered Profiles store"),
                    "the refusal says what the file is not: \(detail)"
                )
                let message = (error as? ProfileStoreError)?.message ?? ""
                XCTAssertTrue(message.contains("The Profiles store was not loaded"), message)
            }
        }
    }

    func testAnUnknownStoreVersionIsRefusedNamingTheVersion() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        files.seed(Data(#"{"schema_version": 2}"#.utf8), at: try XCTUnwrap(store.fileURL))

        XCTAssertThrowsError(try store.load()) { error in
            guard case ProfileStoreError.unsupportedSchemaVersion(let found) = error else {
                return XCTFail("expected an unsupported-version refusal, got \(error)")
            }
            XCTAssertEqual(found, 2)
            let message = (error as? ProfileStoreError)?.message ?? ""
            XCTAssertTrue(message.contains("version 2"), message)
            XCTAssertTrue(message.contains("Nothing was loaded"), message)
        }
    }

    /// A store is refused **whole**: one profile this build cannot read is not dropped from
    /// the list, because a list that quietly lost a profile is worse than one that says it
    /// could not be read.
    func testOneUnreadableProfileRefusesTheWholeStore() throws {
        let profiles = ProfileFixtures.pair()
        let good = try profiles[0].json()
        let bad = try profiles[1].json()
            .replacingOccurrences(of: "\"title\" : \"Second\"", with: "\"titel\" : \"Second\"")
        let file = "{\"profiles\": [\(good), \(bad)], \"schema_version\": 1}"

        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        files.seed(Data(file.utf8), at: try XCTUnwrap(store.fileURL))

        XCTAssertThrowsError(try store.load()) { error in
            guard case ProfileStoreError.unreadableStore(let detail) = error else {
                return XCTFail("expected the whole store to be refused, got \(error)")
            }
            XCTAssertTrue(detail.contains("title"), "the sentence names the missing field: \(detail)")
            XCTAssertTrue(detail.contains("item 2"), "and which profile it was: \(detail)")
        }
    }

    func testAnUnknownProfileVersionRefusesTheWholeStoreByName() throws {
        let profiles = ProfileFixtures.pair()
        let good = try profiles[0].json()
        // Every `schema_version` in the second profile is bumped, envelope and payload
        // alike: the envelope's refusal is the one that must be reported, and it is read
        // before the payload is looked at.
        let bad = try profiles[1].json().replacingOccurrences(
            of: "\"schema_version\" : 1",
            with: "\"schema_version\" : 2"
        )
        XCTAssertNotEqual(bad, try profiles[1].json(), "the fixture's version field must be there to replace")

        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        files.seed(
            Data("{\"profiles\": [\(good), \(bad)], \"schema_version\": 1}".utf8),
            at: try XCTUnwrap(store.fileURL)
        )

        XCTAssertThrowsError(try store.load()) { error in
            guard case ProfileStoreError.unsupportedProfileSchemaVersion(let found) = error else {
                return XCTFail("expected an unsupported-profile-version refusal, got \(error)")
            }
            XCTAssertEqual(found, 2)
        }
    }

    /// Two profiles with one id would be two rows a rename could not tell apart, so the
    /// store refuses rather than handing the list to a manager that cannot edit it.
    func testTwoProfilesSharingAnIDRefuseTheWholeStore() throws {
        let profile = try ProfileFixtures.profile().json()
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        files.seed(
            Data("{\"profiles\": [\(profile), \(profile)], \"schema_version\": 1}".utf8),
            at: try XCTUnwrap(store.fileURL)
        )

        XCTAssertThrowsError(try store.load()) { error in
            guard case ProfileStoreError.unreadableStore(let detail) = error else {
                return XCTFail("expected a named refusal, got \(error)")
            }
            XCTAssertTrue(detail.contains("id"), detail)
        }
    }

    // MARK: - The file's own format

    /// The store is one versioned container around a list — and the version is read first,
    /// not a comment in a header.
    func testTheStoreFileIsAVersionedContainerOfProfiles() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        try store.save(ProfileFixtures.pair())

        let data = try XCTUnwrap(files.bytes(at: try XCTUnwrap(store.fileURL)))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Set(object.keys), ["profiles", "schema_version"])
        XCTAssertEqual((object["schema_version"] as? NSNumber)?.intValue, ProfileStore.schemaVersion)
        XCTAssertEqual((object["profiles"] as? [Any])?.count, 2)
    }

    /// Two saves of one list are byte-identical, so a store in version control (or a diff
    /// between two machines) does not look like an edit when nothing changed.
    func testTwoSavesOfTheSameListAreByteIdentical() throws {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        let profiles = ProfileFixtures.pair()
        let live = try XCTUnwrap(store.fileURL)

        try store.save(profiles)
        let first = try XCTUnwrap(files.bytes(at: live))
        try store.save(profiles)
        let second = try XCTUnwrap(files.bytes(at: live))

        XCTAssertEqual(first, second)
        XCTAssertTrue(String(decoding: first, as: UTF8.self).hasSuffix("}\n"))
    }
}
