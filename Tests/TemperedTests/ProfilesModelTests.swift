import XCTest
@testable import Tempered

/// The Profiles list, as the sidebar reads it: the empty state, "Save current state as
/// Profile…", persistence across a relaunch, and the honest failed-store state.
///
/// Everything is driven through the code the app ships — the real `StudioClient` over the
/// real Synthetic Temper — because the one thing this model must not do is invent a
/// payload: a profile's document is read through `KeymapArchiveTransfer.export`, which is
/// the same read Export performs, and these tests compare the two.
///
/// The store's files are the in-memory seam, so nothing here touches the filesystem (the
/// suite's rule) and the persistence test can build a second model over the same bytes.
@MainActor
final class ProfilesModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private struct Fixture {
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let client: StudioClient
        let deviceName: String
    }

    /// A Synthetic Device after the handshake a session runs before it edits, on a pipe
    /// that counts frames.
    private func makeFixture(persona: SyntheticDevicePersona = .temper) async throws -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let client = StudioClient(transport: counting)
        let info = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return Fixture(device: device, counting: counting, client: client, deviceName: info.name)
    }

    private func makeModel(files: InMemoryProfileStoreFiles) -> ProfilesModel {
        ProfilesModel(
            store: ProfileStore.injected(files),
            now: { ProfileFixtures.created }
        )
    }

    /// The store's file, taken from the store rather than built here: the test bundle may
    /// not name a filesystem path itself (`scripts/lint.sh`).
    private func liveURL(_ model: ProfilesModel) throws -> URL {
        try XCTUnwrap(model.store.fileURL)
    }

    // MARK: - Criterion 2: the empty state explains itself

    /// A first run has no file and no error: the section says so, and it points at the
    /// action that fills it (`EditorShellView` renders `.empty`).
    func testAFirstRunIsTheEmptyState() async {
        let model = makeModel(files: InMemoryProfileStoreFiles())

        XCTAssertEqual(model.state, .loading, "nothing is claimed before the store is read")
        await model.load()

        XCTAssertEqual(model.state, .empty)
        XCTAssertTrue(model.profiles.isEmpty)
        XCTAssertNil(model.saveFailure)
    }

    // MARK: - Criterion 1: saving the current state

    /// The ticket's first criterion, exactly: the Profile's payload **equals what export
    /// would have written**, and the envelope's metadata is filled in — title defaulted,
    /// icon and colour defaulted, origin recorded.
    func testSavingTheCurrentStateRecordsAProfileWhosePayloadIsTheExport() async throws {
        let fixture = try await makeFixture()
        let model = makeModel(files: InMemoryProfileStoreFiles())
        await model.load()

        let saved = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)
        let profile = try XCTUnwrap(saved)

        let exported = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(profile.document, exported, "a profile's payload is the document export writes")
        XCTAssertEqual(try profile.document.encoded(), try exported.encoded())

        XCTAssertEqual(profile.title, fixture.deviceName, "the title defaults to the keyboard's own name")
        XCTAssertEqual(profile.icon, ProfileIcon.default)
        XCTAssertEqual(profile.color, ProfileColor.default)
        XCTAssertEqual(profile.originDeviceName, fixture.deviceName, "the origin keyboard is recorded")
        XCTAssertEqual(profile.created, ProfileFixtures.created)
        XCTAssertEqual(model.state, .ready([profile]))
        XCTAssertNil(model.saveFailure)
    }

    /// A save is a **read** of the keyboard and nothing else: the same frames Export sends,
    /// so nothing was written and no profile was applied (ADR 0003).
    func testSavingAProfileSendsOnlyTheFramesExportSends() async throws {
        let fixture = try await makeFixture()
        let model = makeModel(files: InMemoryProfileStoreFiles())
        await model.load()

        // The handshake's frames are not this test's subject: measure one export, then one
        // save, from zero.
        fixture.counting.reset()
        _ = try await KeymapArchiveTransfer.export(using: fixture.client)
        let exportFrames = fixture.counting.writeCount
        fixture.counting.reset()

        _ = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)

        XCTAssertEqual(
            fixture.counting.writeCount,
            exportFrames,
            "saving a profile is the export read: no write, no apply, no save_changes"
        )
    }

    /// A title the caller supplies is kept; a blank one falls back to the keyboard's name.
    func testTheTitleIsTheCallersWhenThereIsOne() async throws {
        let fixture = try await makeFixture()
        let model = makeModel(files: InMemoryProfileStoreFiles())
        await model.load()

        let titled = await model.saveCurrentState(
            using: fixture.client,
            deviceName: fixture.deviceName,
            title: "  Travel board  "
        )
        XCTAssertEqual(titled?.title, "Travel board")

        let blank = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName, title: "   ")
        XCTAssertEqual(blank?.title, fixture.deviceName, "an untitled profile would be a row nobody can name")
    }

    // MARK: - Criterion 3: profiles survive a relaunch

    /// The store is the source of truth, not the model: a fresh model over the same bytes —
    /// what a relaunch builds — reads the list back intact, envelope and payload.
    func testASavedProfileIsReadBackByAFreshModel() async throws {
        let fixture = try await makeFixture()
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        await model.load()
        let result = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)
        let saved = try XCTUnwrap(result)

        let relaunched = makeModel(files: files)
        await relaunched.load()

        XCTAssertEqual(relaunched.state, .ready([saved]))
        XCTAssertEqual(relaunched.profiles.first?.document, saved.document)
    }

    /// The real store, on a real temporary directory: the file the first model wrote is the
    /// file the second model reads.
    func testASavedProfileSurvivesTheRealStoreOnDisk() async throws {
        let fixture = try await makeFixture()
        let store = try ProfileStore.ephemeral()

        let model = ProfilesModel(store: store, now: { ProfileFixtures.created })
        await model.load()
        let result = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)
        let saved = try XCTUnwrap(result)

        let relaunched = ProfilesModel(store: ProfileStore(directory: try XCTUnwrap(store.directory)))
        await relaunched.load()

        XCTAssertEqual(relaunched.state, .ready([saved]))
    }

    // MARK: - Criterion 5: a corrupt store, named, and the app still works

    func testACorruptStoreIsNamedAndTheModelStillReportsIt() async throws {
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        files.seed(Data("{ this is not a store".utf8), at: try liveURL(model))

        await model.load()

        guard case .failed(let reason) = model.state else {
            return XCTFail("a corrupt store must not be presented as a list, got \(model.state)")
        }
        XCTAssertTrue(reason.contains("The Profiles store was not loaded"), reason)
        XCTAssertTrue(reason.contains("It is not a Tempered Profiles store"), reason)
        XCTAssertTrue(model.profiles.isEmpty)
    }

    /// The dangerous case: an unreadable store must never be **overwritten** by a save. The
    /// bytes that could not be read are the only copy of whatever they hold, and a save
    /// that replaced them would destroy profiles this build simply could not parse.
    func testASaveRefusesToOverwriteAStoreItCouldNotRead() async throws {
        let fixture = try await makeFixture()
        let corrupt = Data("{ this is not a store".utf8)
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        files.seed(corrupt, at: try liveURL(model))
        await model.load()

        let saved = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)

        XCTAssertNil(saved)
        XCTAssertNotNil(model.saveFailure)
        XCTAssertEqual(files.bytes(at: try liveURL(model)), corrupt, "the unreadable store is left exactly as it was")
        guard case .failed = model.state else {
            return XCTFail("the section still has to say the store could not be read, got \(model.state)")
        }
    }

    /// A save that cannot be written says so and changes nothing: the list on screen is
    /// still the list on disk.
    func testAFailedWriteLeavesTheListAsItWas() async throws {
        let fixture = try await makeFixture()
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        await model.load()
        files.failsWrites = true

        let saved = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)

        XCTAssertNil(saved)
        XCTAssertTrue(model.saveFailure?.contains("not saved") ?? false, model.saveFailure ?? "no failure")
        XCTAssertEqual(model.state, .empty, "nothing was saved, so nothing is listed")
    }

    /// A keyboard that will not answer — a locked Temper refuses every secured read — is
    /// reported as the session's failure, not as an empty profile.
    func testASessionThatCannotBeReadSavesNothingAndSaysWhy() async throws {
        let fixture = try await makeFixture(persona: .silentLockTemper)
        let files = InMemoryProfileStoreFiles()
        let model = makeModel(files: files)
        await model.load()

        let saved = await model.saveCurrentState(using: fixture.client, deviceName: fixture.deviceName)

        XCTAssertNil(saved)
        XCTAssertNotNil(model.saveFailure, "a refused read is reported, not swallowed")
        XCTAssertEqual(model.state, .empty)
        XCTAssertNil(files.bytes(at: try liveURL(model)), "nothing was written")
    }
}
